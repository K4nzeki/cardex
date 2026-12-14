// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:camera/camera.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:path_provider/path_provider.dart';

import '../core/app_theme.dart';
import '../data/db/card_catalog_database.dart';
import '../data/db/card_catalog_matcher.dart';
import '../models/card_model.dart';
import '../scanner/card_candidate_resolver.dart';
import '../scanner/card_detector.dart';
import '../scanner/card_rectifier.dart';
import '../scanner/card_recognizer.dart';
import '../scanner/card_text_parser.dart';
import '../scanner/fingerprint_index.dart';
import '../scanner/preview_mapping.dart';
import '../scanner/scan_controller.dart';
import '../scanner/scanner_config.dart';
import '../scanner/scanner_worker.dart';
import '../widgets/card_face.dart';
import 'add_card_screen.dart';

/// Live card scanner (JOB 9): auto-detect → auto-crop → auto-capture
/// → offline recognition → result sheet → reuses [AddCardScreen].
class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  bool _initializing = true;
  String? _initError;
  final ScanController _scan = ScanController();
  ScannerWorker? _worker;
  FingerprintIndex? _index;
  TextRecognizer? _textRecognizer;

  CardObservation? _lastObs;
  DetectionResult? _lastDetection;
  int _frameCounter = 0;
  int _detectLogCounter = 0;
  bool _torchOn = false;
  bool _showDebug = false;
  bool _capturing = false;
  bool _flashGreen = false;
  String? _hint;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    _worker?.dispose();
    _textRecognizer?.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _controller?.stopImageStream().catchError((_) {});
    } else if (state == AppLifecycleState.resumed &&
        _controller != null &&
        _controller!.value.isInitialized) {
      _startStream();
    }
  }

  Future<void> _init() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        setState(() {
          _initError = 'No camera available on this device.';
          _initializing = false;
        });
        return;
      }
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        back,
        ResolutionPreset.high,
        imageFormatGroup: ImageFormatGroup.yuv420,
        fps: 30,
      );
      await controller.initialize();
      _textRecognizer =
          TextRecognizer(script: TextRecognitionScript.latin);
      // Load fingerprint index off the UI thread where possible.
      unawaited(_loadIndex());
      // Spawn the detection worker BEFORE starting the stream, so
      // early frames never fall back to UI-isolate detection.
      _worker = await ScannerWorker.spawn();
      print('[CardexScan] init: worker=${_worker == null ? "NULL" : "ready"}');
      if (!mounted) return;
      setState(() {
        _controller = controller;
        _initializing = false;
      });
      await _startStream();
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(() {
        _initError = e.code == 'CameraAccessDenied'
            ? 'Camera permission denied. Enable it in system '
                'settings to scan cards.'
            : 'Camera error: ${e.description ?? e.code}';
        _initializing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initError = 'Could not start the camera: $e';
        _initializing = false;
      });
    }
  }

  Future<void> _loadIndex() async {
    try {
      final db = await CardCatalogDatabase.instance.database;
      _index = await FingerprintIndex.load(db);
    } catch (_) {
      _index = null; // OCR-only recognition still works
    }
  }

  Future<void> _startStream() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized || c.value.isStreamingImages) {
      return;
    }
    await c.startImageStream(_onCameraImage);
    print('[CardexScan] stream started (${c.value.previewSize})');
  }

  void _onCameraImage(CameraImage image) {
    if (_capturing) return;
    _frameCounter++;
    if (_frameCounter % ScannerConfig.kLiveFrameStride != 0) return;
    if (image.planes.isEmpty) return;
    final plane = image.planes.first;
    final width = image.width;
    final height = image.height;
    final stride = plane.bytesPerRow;
    final y = plane.bytes;

    final worker = _worker;
    if (worker == null || worker.busy) {
      // Drop the frame. Never run detection on the UI isolate:
      // synchronous OpenCV there is what made the preview feel
      // stuck. The worker picks up the next submitted frame.
      return;
    }
    // Subsample to ~320px wide before transferring: ~12x smaller
    // payload than the full Y plane and far cheaper detection.
    final (small, sw2, sh2) = _downsampleYPlane(
      y,
      width,
      height,
      stride,
      ScannerConfig.kLiveAnalysisWidth,
    );
    final transferable = TransferableTypedData.fromList([small]);
    worker.submitFrame(
      yPlane: transferable,
      width: sw2,
      height: sh2,
      rowStride: sw2,
      onResult: _onWorkerResult,
    );
  }

  /// Stride-aware nearest-neighbor subsample of the Y plane to
  /// [targetWidth]. Returns tight bytes + new dimensions.
  static (Uint8List, int, int) _downsampleYPlane(
    Uint8List src,
    int width,
    int height,
    int stride,
    int targetWidth,
  ) {
    if (width <= targetWidth) {
      if (stride == width) return (src, width, height);
      final tight = Uint8List(width * height);
      for (var r = 0; r < height; r++) {
        tight.setRange(r * width, (r + 1) * width, src, r * stride);
      }
      return (tight, width, height);
    }
    final targetH = (height * targetWidth / width).round().clamp(1, 1 << 20);
    final out = Uint8List(targetWidth * targetH);
    // Area-averaged (box) downsample: nearest-neighbor aliasing made
    // Canny edges flicker frame-to-frame on real sensor frames.
    final boxW = width / targetWidth;
    final boxH = height / targetH;
    for (var y = 0; y < targetH; y++) {
      final sy0 = (y * boxH).floor();
      final sy1 = ((y + 1) * boxH).ceil().clamp(sy0 + 1, height);
      final dstRow = y * targetWidth;
      for (var x = 0; x < targetWidth; x++) {
        final sx0 = (x * boxW).floor();
        final sx1 = ((x + 1) * boxW).ceil().clamp(sx0 + 1, width);
        var sum = 0;
        var n = 0;
        for (var sy = sy0; sy < sy1; sy++) {
          final rowOff = sy * stride;
          for (var sx = sx0; sx < sx1; sx++) {
            sum += src[rowOff + sx];
            n++;
          }
        }
        out[dstRow + x] = n == 0 ? 0 : (sum / n).round();
      }
    }
    return (out, targetWidth, targetH);
  }

  String? _lastDiag;

  void _onWorkerResult(Map<String, Object?> msg) {
    if (!mounted) return;
    if (msg['found'] != true) {
      _lastDiag = msg['diag'] as String?;
      _applyDetection(null);
      return;
    }
    final quadRaw = (msg['quad'] as List).cast<List<dynamic>>();
    final quad = [
      for (final p in quadRaw)
        NormPoint((p[0] as num).toDouble(), (p[1] as num).toDouble()),
    ];
    final det = DetectionResult(
      quad: quad,
      gateSharpness: msg['gateSharpness'] as bool,
      gateExposure: msg['gateExposure'] as bool,
      gateGlare: msg['gateGlare'] as bool,
      gateSize: msg['gateSize'] as bool,
      gateInFrame: msg['gateInFrame'] as bool,
      gateShape: msg['gateShape'] as bool,
      sharpness: (msg['sharpness'] as num).toDouble(),
      meanLuma: (msg['meanLuma'] as num).toDouble(),
      glareFrac: (msg['glareFrac'] as num).toDouble(),
      areaFrac: (msg['areaFrac'] as num).toDouble(),
      detectMs: (msg['detectMs'] as num).toInt(),
      minMarginX: (msg['minMarginX'] as num?)?.toDouble() ?? 1.0,
      minMarginY: (msg['minMarginY'] as num?)?.toDouble() ?? 1.0,
    );
    _applyDetection(det);
  }

  void _applyDetection(DetectionResult? det) {
    if (!mounted) return;
    _lastDetection = det;
    // Throttled diagnostics (every ~1s of results) for device debugging.
    _detectLogCounter++;
    if (_detectLogCounter % 20 == 1) {
      if (det == null) {
        print('[CardexScan] frame: no quad detected (${_lastDiag ?? 'n/a'})');
      } else {
        print(
          '[CardexScan] frame: found passes=${det.passesGates} '
          'sharp=${det.sharpness.toStringAsFixed(0)} '
          'luma=${det.meanLuma.toStringAsFixed(1)} '
          'glare=${det.glareFrac.toStringAsFixed(4)} '
          'area=${det.areaFrac.toStringAsFixed(2)} '
          'marginX=${(det.minMarginX * 100).toStringAsFixed(1)}% '
          'marginY=${(det.minMarginY * 100).toStringAsFixed(1)}% '
          'gates[S=${det.gateSharpness} E=${det.gateExposure} '
          'G=${det.gateGlare} Z=${det.gateSize} '
          'F=${det.gateInFrame} T=${det.gateShape}] '
          'detectMs=${det.detectMs} state=${_scan.state.name}',
        );
      }
    }
    CardObservation? obs;
    if (det != null) {
      obs = det.toObservation(null);
      _lastObs = obs;
    }
    final prevState = _scan.state;
    final prevProgress = _scan.progress;
    final cmd = _scan.onEvent(FrameAnalyzed(obs));
    final newHint = _scan.showSteadyHint
        ? 'Hold the card steady'
        : (det == null
            ? 'Point the camera at a card'
            : det.passesGates
                ? 'Keep holding…'
                : (det.toObservation(null).firstFailingGate() ??
                    'Align the card in the frame'));
    // Rebuild only when something visible changed (hint text, state,
    // or locking progress). The quad painter still gets the freshest
    // observation via _lastObs on those rebuilds; skipping redundant
    // full-stack rebuilds keeps the preview fluid.
    if (newHint != _hint ||
        _scan.state != prevState ||
        _scan.progress != prevProgress) {
      setState(() => _hint = newHint);
    } else {
      _hint = newHint;
    }
    if (cmd == ScanCommand.capture) {
      print('[CardexScan] CAPTURE triggered (state=${_scan.state.name})');
      _captureStill(det);
    }
  }

  Future<void> _captureStill(DetectionResult? det) async {
    final c = _controller;
    if (c == null || _capturing) return;
    _capturing = true;
    try {
      // Focus once on the card center before capture (JOB 9.3).
      if (det != null) {
        final cx = det.quad.map((p) => p.x).reduce((a, b) => a + b) / 4;
        final cy = det.quad.map((p) => p.y).reduce((a, b) => a + b) / 4;
        await c.setFocusPoint(Offset(cx, cy)).catchError((_) {});
      }
      await c.stopImageStream().catchError((_) {});
      final swAll = Stopwatch()..start();
      final file = await c.takePicture();
      _scan.onEvent(const CaptureDone());
      if (!mounted) return;
      setState(() => _flashGreen = true);
      unawaited(Future<void>.delayed(const Duration(milliseconds: 350), () {
        if (mounted) setState(() => _flashGreen = false);
      }));

      final result = await _recognizeStill(file.path);
      print(
          '[CardexScan] still result: ${result == null ? "null (re-detect failed)" : "${result.confidence.name} best=${result.best?.id} alts=${result.alternatives.length} parsed=${result.parsed}"} in ${swAll.elapsedMilliseconds}ms');
      swAll.stop();
      if (!mounted) return;

      if (result == null) {
        // Still re-check failed: retry via state machine rules.
        _scan.onEvent(const StillCheckFailed());
        setState(() => _hint = 'Hold the card steady');
        await _startStream();
        return;
      }

      _scan.onEvent(RecognitionDone(lowConfidence:
          result.confidence == ScanConfidence.low));
      await _showResultSheet(result);
      // Sheet closed -> WaitingForNewCard until the card changes.
      _scan.onEvent(const ResultDismissed());
      await _startStream();
    } catch (_) {
      if (mounted) {
        _scan.onEvent(const StillCheckFailed());
        await _startStream();
      }
    } finally {
      _capturing = false;
    }
  }

  /// Still pipeline: re-detect on the full-res still → warp → OCR
  /// strips → fingerprint + resolver → [ScanResult].
  /// Returns null when re-detection fails (still-check failure).
  Future<ScanResult?> _recognizeStill(String stillPath) async {
    final timings = <String, int>{};
    final sw = Stopwatch()..start();
    final bytes = await File(stillPath).readAsBytes();
    final still = cv.imdecode(bytes, cv.IMREAD_COLOR);
    if (still.isEmpty) {
      still.dispose();
      return null;
    }
    final gray = cv.cvtColor(still, cv.COLOR_BGR2GRAY);
    final yBytes = CardRectifier.matToUint8List(gray);
    final det = CardDetector.detectCard(
        yBytes, gray.width, gray.height, gray.width);
    timings['detect'] = sw.elapsedMilliseconds;
    print(
        '[CardexScan] still re-detect: ${det == null ? "FAILED (no quad on still)" : "found passes=${det.passesGates}"} (${timings['detect']}ms, still=${gray.width}x${gray.height})');
    if (det == null) {
      gray.dispose();
      still.dispose();
      return null;
    }

    sw.reset();
    // Detected quad is normalized; convert to still pixels.
    final q = [
      for (final p in det.quad)
        cv.Point((p.x * still.width).round(), (p.y * still.height).round()),
    ];
    final rectified = CardRectifier.rectify(still, q);
    for (final p in q) {
      p.dispose();
    }
    gray.dispose();
    timings['warp'] = sw.elapsedMilliseconds;

    // OCR bottom/top strips (main isolate — ML Kit requirement).
    sw.reset();
    final parsed = await _ocrStrips(rectified);
    timings['ocr'] = sw.elapsedMilliseconds;

    sw.reset();
    final ocrFuture = CardCandidateResolver.resolve(parsed);
    final index = _index;
    if (index == null) {
      // OCR-only path.
      final ocr = await ocrFuture;
      still.dispose();
      rectified.dispose();
      if (ocr.isEmpty) return null;
      final best = ocr.first;
      final strong = ScanCombiner.ocrOnlyHigh(parsed, best);
      return ScanResult(
        confidence: strong ? ScanConfidence.high : ScanConfidence.low,
        best: strong ? best : null,
        alternatives: ocr.take(5).toList(),
        parsed: parsed,
        timingsMs: timings,
      );
    }

    final recognizer = CardRecognizer(index);
    final result = await recognizer.recognize(
      rectifiedBgr: rectified,
      parsed: parsed,
      ocrCandidatesFuture: ocrFuture,
      cardById: CardCatalogMatcher.instance.cardById,
      timingsMs: timings,
    );
    timings['total'] = sw.elapsedMilliseconds;
    still.dispose();
    rectified.dispose();
    return result;
  }

  Future<ParsedCardText> _ocrStrips(cv.Mat rectifiedBgr) async {
    if (_textRecognizer == null) {
      return const ParsedCardText();
    }
    // Bottom ~12% carries number; top ~14% carries name. Try 0°
    // first; if no collector-number pattern is found, retry 180°.
    var bottom = await _ocrStripInternal(rectifiedBgr, 0.88, 0.12);
    var top = await _ocrStripInternal(rectifiedBgr, 0.0, 0.14);
    var parsed = CardTextParser.parse(bottomText: bottom, topText: top);
    if (parsed.number == null) {
      final rotated = CardRectifier.rotate180(rectifiedBgr);
      try {
        bottom = await _ocrStripInternal(rotated, 0.88, 0.12);
        top = await _ocrStripInternal(rotated, 0.0, 0.14);
        final p2 = CardTextParser.parse(bottomText: bottom, topText: top);
        if (p2.number != null) parsed = p2;
      } finally {
        rotated.dispose();
      }
    }
    return parsed;
  }

  Future<String> _ocrStripInternal(
      cv.Mat bgr, double topFrac, double heightFrac) async {
    final recognizer = _textRecognizer;
    if (recognizer == null) return '';
    final h = bgr.height;
    final w = bgr.width;
    final y0 = (h * topFrac).floor();
    final y1 = (h * (topFrac + heightFrac)).floor().clamp(y0 + 1, h);
    final strip = cv.Mat.fromMat(
        bgr, roi: cv.Rect(0, y0, w, y1 - y0));
    final up = cv.resize(strip, (w * 2, (y1 - y0) * 2),
        interpolation: cv.INTER_LINEAR);
    strip.dispose();
    final tmp = File(
        '${(await getTemporaryDirectory()).path}/scan_ocr_${DateTime.now().microsecondsSinceEpoch}.png');
    final ok = cv.imwrite(tmp.path, up);
    up.dispose();
    if (!ok) return '';
    try {
      final recognized =
          await recognizer.processImage(InputImage.fromFilePath(tmp.path));
      return recognized.text;
    } finally {
      await tmp.delete().catchError((_) => tmp);
    }
  }

  Future<void> _showResultSheet(ScanResult result) async {
    if (!mounted) return;
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetContext) => CupertinoActionSheet(
        title: result.best != null
            ? Column(
                children: [
                  SizedBox(
                    width: 110,
                    child: AspectRatio(
                      aspectRatio: 0.68,
                      child: CardFace(
                        card: result.best!,
                        variant: CardVariant.defaultFor(result.best!),
                        foilIntensity: 0,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(result.best!.displayName),
                  Text('${result.best!.setName} · #${result.best!.number}',
                      style: AppTheme.subhead),
                  Text(_confidenceLabel(result.confidence),
                      style: AppTheme.caption),
                ],
              )
            : Text('Not sure — ${result.alternatives.length} possibilities'),
        message: result.best == null
            ? Text(result.alternatives
                .map((c) => '${c.displayName} #${c.number}')
                .join('\n'))
            : null,
        actions: [
          if (result.best != null)
            CupertinoActionSheetAction(
              isDefaultAction: result.confidence != ScanConfidence.low,
              onPressed: () {
                Navigator.of(sheetContext).pop();
                Navigator.of(context).push(CupertinoPageRoute<void>(
                  builder: (_) =>
                      AddCardScreen(initialCard: result.best),
                ));
              },
              child: const Text('Add to collection'),
            ),
          if (result.confidence == ScanConfidence.low)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(sheetContext).pop();
                _scan.onEvent(const ScanAgainRequested());
              },
              child: const Text('Scan again'),
            ),
          CupertinoActionSheetAction(
            onPressed: () => Navigator.of(sheetContext).pop(),
            child: const Text('Scan next'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(sheetContext).pop(),
          child: const Text('Close'),
        ),
      ),
    );
  }

  String _confidenceLabel(ScanConfidence c) => switch (c) {
        ScanConfidence.high => 'High confidence',
        ScanConfidence.medium => 'Check — medium confidence',
        ScanConfidence.low => 'Low confidence',
      };

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return CupertinoPageScaffold(
      backgroundColor: AppTheme.background,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: AppTheme.background,
        border: null,
        middle: GestureDetector(
          onLongPress: () => setState(() => _showDebug = !_showDebug),
          child: const Text('Scan a card', style: AppTheme.navTitle),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: _toggleTorch,
              child: Icon(
                _torchOn ? CupertinoIcons.bolt_fill : CupertinoIcons.bolt,
                size: 22,
                color: AppTheme.brandIndigo,
              ),
            ),
          ],
        ),
      ),
      child: SafeArea(
        child: _initializing
            ? const Center(child: CupertinoActivityIndicator())
            : _initError != null
                ? _permissionDeniedView()
                : c == null
                    ? const Center(child: CupertinoActivityIndicator())
                    : _previewStack(c),
      ),
    );
  }

  Widget _permissionDeniedView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(CupertinoIcons.camera, size: 56,
                color: AppTheme.textMuted),
            const SizedBox(height: 16),
            Text(_initError ?? 'Camera unavailable',
                textAlign: TextAlign.center, style: AppTheme.body),
            const SizedBox(height: 16),
            CupertinoButton(
              color: AppTheme.brandIndigo,
              borderRadius: BorderRadius.circular(12),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Back',
                  style: TextStyle(color: Color(0xFFFFFFFF))),
            ),
          ],
        ),
      ),
    );
  }

  Widget _previewStack(CameraController c) {
    return Stack(
      fit: StackFit.expand,
      children: [
        CameraPreview(c),
        if (_lastObs != null)
          CustomPaint(
            painter: _QuadPainter(
              quad: _lastObs!.quad,
              state: _scan.state,
              progress: _scan.progress,
            ),
          ),
        if (_flashGreen)
          Container(color: const Color(0x6600C853)),
        Positioned(
          left: 16,
          right: 16,
          bottom: 20,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppTheme.surface.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _hint ?? 'Point the camera at a card',
              textAlign: TextAlign.center,
              style: AppTheme.subhead,
            ),
          ),
        ),
        if (_showDebug && _lastDetection != null)
          Positioned(
            top: 12,
            left: 12,
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xCC000000),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'sharp=${_lastDetection!.sharpness.toStringAsFixed(0)}\n'
                'luma=${_lastDetection!.meanLuma.toStringAsFixed(1)}\n'
                'glare=${(_lastDetection!.glareFrac * 100).toStringAsFixed(1)}%\n'
                'area=${(_lastDetection!.areaFrac * 100).toStringAsFixed(0)}%\n'
                'detect=${_lastDetection!.detectMs}ms\n'
                'state=${_scan.state.name}',
                style: const TextStyle(
                    fontSize: 11, color: Color(0xFFFFFFFF)),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _toggleTorch() async {
    final c = _controller;
    if (c == null) return;
    final next = !_torchOn;
    await c.setFlashMode(next ? FlashMode.torch : FlashMode.off);
    if (mounted) setState(() => _torchOn = next);
  }
}

/// Draws the detected quad over the preview. [quad] is normalized
/// 0..1 in analysis space; mapped here with cover-fit math matching
/// [PreviewMapping] (CameraPreview uses cover).
class _QuadPainter extends CustomPainter {
  final List<NormPoint> quad;
  final ScanState state;
  final double progress;

  const _QuadPainter({
    required this.quad,
    required this.state,
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (quad.length != 4) return;
    final pts = [
      for (final p in quad)
        PreviewMapping.previewPointFit(
          normX: p.x,
          normY: p.y,
          analysisW: ScannerConfig.kLiveAnalysisWidth,
          analysisH: ScannerConfig.kLiveAnalysisWidth,
          boxW: size.width,
          boxH: size.height,
          cover: true,
        ),
    ];
    final path = Path()
      ..moveTo(pts[0].x, pts[0].y)
      ..lineTo(pts[1].x, pts[1].y)
      ..lineTo(pts[2].x, pts[2].y)
      ..lineTo(pts[3].x, pts[3].y)
      ..close();
    final color = switch (state) {
      ScanState.locking => const Color(0xFFFFC107),
      ScanState.capturing ||
      ScanState.recognizing ||
      ScanState.showingResult =>
        const Color(0xFF00C853),
      _ => const Color(0xFFFFFFFF),
    };
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = state == ScanState.locking ? 3.0 : 2.0
        ..color = color,
    );
    if (state == ScanState.locking) {
      // Progress ring at quad centroid (arc fraction = progress).
      final cx = pts.fold<double>(0, (s, p) => s + p.x) / 4;
      final cy = pts.fold<double>(0, (s, p) => s + p.y) / 4;
      canvas.drawArc(
        Rect.fromCircle(center: Offset(cx, cy), radius: 22),
        -1.5708,
        6.2832 * progress.clamp(0.0, 1.0),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = const Color(0xFFFFC107),
      );
    }
  }

  @override
  bool shouldRepaint(_QuadPainter old) =>
      old.quad != quad || old.state != state || old.progress != progress;
}
