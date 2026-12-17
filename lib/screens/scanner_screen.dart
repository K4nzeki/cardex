// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:camera/camera.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:path_provider/path_provider.dart';

import '../core/app_theme.dart';
import '../data/db/card_catalog_database.dart';
import '../data/db/card_catalog_matcher.dart';
import '../models/card_model.dart';
import '../scanner/art_index.dart';
import '../scanner/art_matcher.dart';
import '../scanner/art_cropper.dart';
import '../scanner/art_descriptor.dart';
import '../scanner/card_candidate_resolver.dart';
import '../scanner/card_detector.dart';
import '../scanner/card_rectifier.dart';
import '../scanner/card_recognizer.dart';
import '../scanner/card_text_parser.dart';
import '../scanner/fingerprint.dart';
import '../scanner/fingerprint_index.dart';
import '../scanner/scan_controller.dart';
import '../scanner/scanner_config.dart';
import '../scanner/scanner_frame_transform.dart';
import '../scanner/scan_diagnostics.dart';
import '../scanner/scan_save_guard.dart';
import '../scanner/scanner_worker.dart';
import '../database/database_service.dart';
import 'add_card_screen.dart';
import 'scanner_widgets.dart';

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
  CameraDescription? _controllerDescription;
  bool _initializing = true;
  String? _initError;
  bool _indexLoading = true;
  String? _indexLoadError;
  final ScanController _scan = ScanController();
  ScannerWorker? _worker;
  FingerprintIndex? _index;
  ArtIndex? _artIndex;
  TextRecognizer? _textRecognizer;
  bool _ocrUnavailable = false;

  final ScanSaveGuard _saveGuard = ScanSaveGuard();
  String? _toastText;
  bool _toastIsError = false;
  Timer? _toastTimer;

  List<NormPoint>? _smoothedQuad;
  int _analysisW = 0;
  int _analysisH = 0;

  DetectionResult? _lastDetection;
  int _frameCounter = 0;
  int _detectLogCounter = 0;
  String _lastFrameLogInfo = 'frame orientation unavailable';
  int _missCounter = 0;
  bool _torchOn = false;
  bool _showDebug = false;
  bool _capturing = false;
  bool _flashGreen = false;
  String? _hint;
  String? _captureFailureHint;
  ArtRecognitionResult? _activeArtResult;
  bool _showMatchPanel = false;
  CardModel? _selectedCard;
  bool _confirmingMatch = false;
  Uint8List? _capturedRectifiedBytes;
  Future<void> Function()? _pendingDiagnostics;
  int _lastMatchElapsedMs = 0;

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
    _toastTimer?.cancel();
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
      _controllerDescription = back;
      final controller = CameraController(
        back,
        ResolutionPreset.medium,
        imageFormatGroup: ImageFormatGroup.yuv420,
        fps: 30,
      );
      await controller.initialize();
      _textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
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
      _artIndex = await ArtIndex.load();
    } catch (error) {
      print('[CardexScan] scanner indexes failed to load: $error');
      _artIndex = null;
      _indexLoadError = error.toString();
    } finally {
      _indexLoading = false;
      if (mounted) setState(() {});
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
    if (image.width <= 0 || image.height <= 0 || image.planes.isEmpty) {
      debugPrint(
        '[CardexScan] dropping invalid camera frame '
        'size=${image.width}x${image.height} planes=${image.planes.length}',
      );
      return;
    }
    final plane = image.planes.first;
    final width = image.width;
    final height = image.height;
    final stride = plane.bytesPerRow;
    final y = plane.bytes;
    final requiredBytes = (height - 1) * stride + width;
    if (stride < width || y.length < requiredBytes) {
      debugPrint(
        '[CardexScan] dropping truncated camera Y plane '
        'size=${width}x$height stride=$stride bytes=${y.length}',
      );
      return;
    }
    final description = _controllerDescription;
    final rotationDegrees = description == null
        ? 0
        : ScannerFrameTransform.rotationDegrees(
            sensorOrientation: description.sensorOrientation,
            deviceOrientation: _controller?.value.deviceOrientation ??
                DeviceOrientation.portraitUp,
            lensDirection: description.lensDirection,
          );

    final worker = _worker;
    if (worker == null || worker.busy) {
      // Drop the frame. Never run detection on the UI isolate:
      // synchronous OpenCV there is what made the preview feel
      // stuck. The worker picks up the next submitted frame.
      return;
    }
    // Rotation and stride removal happen in the worker, keeping the
    // full-frame pixel loops off the UI isolate.
    final transferable = TransferableTypedData.fromList([y]);
    worker.submitFrame(
      yPlane: transferable,
      width: width,
      height: height,
      rowStride: stride,
      rotationDegrees: rotationDegrees,
      onResult: _onWorkerResult,
    );
  }

  String? _lastDiag;

  void _onWorkerResult(Map<String, Object?> msg) {
    if (!mounted) return;
    final sensorOrientation = _controllerDescription?.sensorOrientation;
    _lastFrameLogInfo =
        'source=${msg['sourceW']}x${msg['sourceH']} '
        'sensor=$sensorOrientation rotation=${msg['rotation']} '
        'analysis=${msg['w']}x${msg['h']}';
    if (msg['found'] != true) {
      _lastDiag = msg['diag'] as String?;
      _missCounter++;
      // Keep the smoothed overlay visible through brief detector
      // misses (card still in view, quad flickers); only clear it
      // after a sustained no-card run so the crop "sticks" to
      // the card instead of jumping between raw detections.
      if (_missCounter >= ScannerConfig.kAbsentFramesToRearm) {
        _smoothedQuad = null;
        _saveGuard.cardLeftFrame();
      }
      _applyDetection(null);
      return;
    }
    _analysisW = (msg['w'] as num).toInt();
    _analysisH = (msg['h'] as num).toInt();
    _missCounter = 0;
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

  /// Moving average against the previous smoothed quad so the
  /// overlay glides with the card instead of jittering per frame.
  void _smoothQuad(DetectionResult det) {
    final quad = det.quad;
    if (quad.length != 4) return;
    final prev = _smoothedQuad;
    if (prev == null || prev.length != 4) {
      _smoothedQuad = List.of(quad);
      return;
    }
    _smoothedQuad = [
      for (var i = 0; i < 4; i++)
        NormPoint((prev[i].x + quad[i].x) / 2, (prev[i].y + quad[i].y) / 2),
    ];
  }

  void _applyDetection(DetectionResult? det) {
    if (!mounted) return;
    _lastDetection = det;
    // Throttled diagnostics (every ~1s of results) for device debugging.
    _detectLogCounter++;
    if (_detectLogCounter % 20 == 1) {
      if (det == null) {
        print(
          '[CardexScan] frame: $_lastFrameLogInfo no quad detected '
          '(${_lastDiag ?? 'n/a'})',
        );
      } else {
        final quad = det.quad
            .map((point) =>
                '(${point.x.toStringAsFixed(3)},${point.y.toStringAsFixed(3)})')
            .join(' ');
        print(
          '[CardexScan] frame: $_lastFrameLogInfo '
          'quad=$quad found passes=${det.passesGates} '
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
      _smoothQuad(det);
      // Carry the smoothed quad in the observation so the painter
      // draws a stable, card-tracking overlay.
      obs = CardObservation(
        quad: List.of(_smoothedQuad ?? det.quad),
        passesGates: det.passesGates,
        gateSharpness: det.gateSharpness,
        gateExposure: det.gateExposure,
        gateGlare: det.gateGlare,
        gateSize: det.gateSize,
        gateInFrame: det.gateInFrame,
        gateShape: det.gateShape,
        previewFingerprint: null,
      );
    }
    final cmd = _indexLoading || _indexLoadError != null
        ? ScanCommand.none
        : _scan.onEvent(FrameAnalyzed(obs));
    final newHint = _captureFailureHint ??
        (_scan.showSteadyHint
        ? 'Hold the card steady'
        : (det == null
              ? 'Point the camera at a card'
              : det.passesGates
              ? 'Keep holding…'
              : (det.toObservation(null).firstFailingGate() ??
                    'Align the card in the frame')));
    // The quad painter needs a frame on EVERY detection — the card
    // moves continuously. The previous "rebuild only on hint/state/
    // progress change" rule froze the overlay at the first quad
    // forever (the "crop doesn't follow the card" bug). setState
    // here is cheap: it repaints the preview texture + painter,
    // not the whole screen tree.
    setState(() => _hint = newHint);
    if (cmd == ScanCommand.capture) {
      print('[CardexScan] CAPTURE triggered (state=${_scan.state.name})');
      _captureStill(det);
    }
  }

  Future<void> _captureStill(DetectionResult? det) async {
    final c = _controller;
    if (c == null || _capturing || _indexLoading || _indexLoadError != null) {
      return;
    }
    var stage = 'camera focus';
    _captureFailureHint = null;
    _capturing = true;
    try {
      // Focus once on the card center before capture (JOB 9.3).
      if (det != null) {
        final cx = det.quad.map((p) => p.x).reduce((a, b) => a + b) / 4;
        final cy = det.quad.map((p) => p.y).reduce((a, b) => a + b) / 4;
        try {
          await c.setFocusPoint(Offset(cx, cy));
        } on CameraException catch (error) {
          debugPrint(
            '[CardexScan] focus point unavailable; continuing: '
            '${error.code}: ${error.description}',
          );
        }
      }
      stage = 'stopping camera stream';
      if (c.value.isStreamingImages) {
        await c.stopImageStream();
      }
      stage = 'taking picture';
      final file = await c.takePicture();
      final toResult = Stopwatch()..start();
      _scan.onEvent(const CaptureDone());
      if (!mounted) return;
      setState(() => _flashGreen = true);
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 350), () {
          if (mounted) setState(() => _flashGreen = false);
        }),
      );

      stage = 'recognizing still image';
      final artResult = await _recognizeStill(file.path);
      final result = artResult?.result;
      print(
        '[CardexScan] still result: ${result == null ? "null (re-detect failed)" : "${result.confidence.name} best=${result.best?.id} alts=${result.alternatives.length} parsed=${result.parsed}"}',
      );
      if (!mounted) return;

      if (result == null) {
        // Still re-check failed: retry via state machine rules.
        _scan.onEvent(const StillCheckFailed());
        setState(
          () => _hint = _captureFailureHint ?? 'Could not recognize this capture',
        );
        stage = 'restarting camera stream';
        await _startStream();
        return;
      }

      _scan.onEvent(
        RecognitionDone(lowConfidence: result.confidence == ScanConfidence.low),
      );
      if (result.confidence == ScanConfidence.high &&
          result.best != null &&
          _saveGuard.wasSaved(result.best!.id)) {
        await _scanAgain();
        return;
      }
      setState(() {
        _activeArtResult = artResult;
        _selectedCard = result.confidence == ScanConfidence.high
            ? result.best
            : null;
        _showMatchPanel = true;
        _confirmingMatch = false;
      });
      if (result.confidence == ScanConfidence.high && result.best != null) {
        unawaited(_confirmMatch(autoSaveConfidence: result.confidence));
      }
      final timings = result.timingsMs;
      print(
        '[CardexScan] timings: '
        'decode=${timings['decode'] ?? 0}ms '
        'detect=${timings['detect'] ?? 0}ms '
        'warp=${timings['warp'] ?? 0}ms '
        'match=${_lastMatchElapsedMs}ms '
        'descriptor=${timings['descriptor'] ?? 0}ms '
        'search=${(timings['art0'] ?? 0) + (timings['art180'] ?? 0)}ms '
        'db=${timings['db'] ?? 0}ms '
        'ocr=${timings['ocr'] ?? 0}ms '
        'total=${timings['total'] ?? toResult.elapsedMilliseconds}ms '
        'toResult=${toResult.elapsedMilliseconds}ms',
      );
      final diagnostics = _pendingDiagnostics;
      _pendingDiagnostics = null;
      if (diagnostics != null) unawaited(diagnostics());
    } catch (error, stackTrace) {
      final errorDetails = error is PlatformException
          ? 'code=${error.code} message=${error.message} details=${error.details}'
          : error.toString();
      print('[CardexScan] still pipeline failed during $stage: $errorDetails');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        _scan.onEvent(const StillCheckFailed());
        _captureFailureHint = 'Scan failed during $stage: $errorDetails';
        setState(() => _hint = _captureFailureHint);
        stage = 'restarting camera stream';
        await _startStream();
      }
    } finally {
      _capturing = false;
      final worker = _worker;
      if (worker != null && !worker.isDead) {
        unawaited(
          worker.releaseStill().catchError((error) {
            print('[CardexScan] could not release cached still: $error');
          }),
        );
      }
    }
  }

  /// Still pipeline: isolate decode/detection/warp/descriptors, then
  /// main-isolate search and platform-channel OCR only when needed.
  /// Returns null when re-detection fails (still-check failure).
  Future<ArtRecognitionResult?> _recognizeStill(String stillPath) async {
    final bytes = await File(stillPath).readAsBytes();
    final worker = _worker;
    final processed = worker == null || worker.isDead
        ? await ScannerWorker.processStill(
            bytes,
            includeDebugStill: kDebugMode && _showDebug,
          )
        : await worker.processStillPhoto(
            bytes,
            includeDebugStill: kDebugMode && _showDebug,
          );
    final stageTimings = _workerTimings(processed['timings']);
    if (processed['detected'] != true) {
      final reason =
          processed['reason']?.toString() ??
          CardDetector.lastDiagnostics?.toString() ??
          'no card outline';
      _captureFailureHint =
          'Full card outline not found. Center the card and try again.';
      print(
        '[CardexScan] still re-detect failed: $reason',
      );
      return null;
    }
    final detectionData = (processed['detection'] as Map)
        .cast<String, Object?>();
    final det = _detectionFromWorker(detectionData);
    print(
      '[CardexScan] still re-detect: found passes=${det.passesGates} '
      '(${stageTimings['detect'] ?? 0}ms)',
    );
    if (!ArtMatcher.acceptsStill(det)) {
      _captureFailureHint = det.toObservation(null).firstFailingGate();
      print('[CardexScan] still re-detect rejected by quality gates');
      return null;
    }

    final index = _index;
    if (index == null) {
      return null;
    }

    final matchJpeg = processed['matchJpeg'] as Uint8List;
    final displayJpeg = processed['displayJpeg'] as Uint8List;
    _capturedRectifiedBytes = Uint8List.fromList(displayJpeg);
    final artRectified = cv.imdecode(matchJpeg, cv.IMREAD_COLOR);
    if (artRectified.isEmpty) {
      artRectified.dispose();
      throw StateError('worker returned an invalid matching warp');
    }
    final descriptors0 = _descriptorsFromWorker(processed['descriptors0']);
    final recognizer = CardRecognizer(index);
    final matchStopwatch = Stopwatch()..start();
    try {
      final artResult = await recognizer.recognizeArtwork(
        rectifiedBgr: artRectified,
        artIndex: _artIndex ?? ArtIndex.empty(),
        cardsByIds: CardCatalogMatcher.instance.cardsByIds,
        ocr: (orientation) => _ocrStrips(displayJpeg, orientation: orientation),
        resolveOcr: CardCandidateResolver.resolve,
        descriptors0: descriptors0,
        descriptors180: () async {
          final currentWorker = _worker;
          final rawDescriptors = currentWorker != null && !currentWorker.isDead
              ? await currentWorker.processArt180Cached()
              : await ScannerWorker.processArt180(matchJpeg);
          return _descriptorsFromWorker(rawDescriptors);
        },
        timingsMs: stageTimings,
      );
      _lastMatchElapsedMs =
          matchStopwatch.elapsedMilliseconds -
          (artResult.result.timingsMs['ocr'] ?? 0);
      if (kDebugMode &&
          _showDebug &&
          processed['debugStillJpeg'] is Uint8List) {
        _pendingDiagnostics = () => _writeStillDiagnostics(
          debugStillJpeg: processed['debugStillJpeg'] as Uint8List,
          matchJpeg: matchJpeg,
          detection: det,
          artResult: artResult,
          timings: {...stageTimings, 'match': _lastMatchElapsedMs},
          index: index,
        );
      }
      return artResult;
    } finally {
      artRectified.dispose();
    }
  }

  Map<String, int> _workerTimings(Object? raw) {
    if (raw is! Map) return <String, int>{};
    return {
      for (final entry in raw.entries)
        if (entry.key is String && entry.value is num)
          entry.key as String: (entry.value as num).toInt(),
    };
  }

  DetectionResult _detectionFromWorker(Map<String, Object?> data) {
    final quad = (data['quad'] as List)
        .map((point) => point as List)
        .map(
          (point) => NormPoint(
            (point[0] as num).toDouble(),
            (point[1] as num).toDouble(),
          ),
        )
        .toList(growable: false);
    return DetectionResult(
      quad: quad,
      gateSharpness: data['gateSharpness'] as bool,
      gateExposure: data['gateExposure'] as bool,
      gateGlare: data['gateGlare'] as bool,
      gateSize: data['gateSize'] as bool,
      gateInFrame: data['gateInFrame'] as bool,
      gateShape: data['gateShape'] as bool,
      sharpness: (data['sharpness'] as num).toDouble(),
      meanLuma: (data['meanLuma'] as num).toDouble(),
      glareFrac: (data['glareFrac'] as num).toDouble(),
      areaFrac: (data['areaFrac'] as num).toDouble(),
      detectMs: (data['detectMs'] as num).toInt(),
      minMarginX: (data['minMarginX'] as num).toDouble(),
      minMarginY: (data['minMarginY'] as num).toDouble(),
    );
  }

  List<ArtDescriptor?> _descriptorsFromWorker(Object? raw) {
    if (raw is! List) {
      throw StateError('still worker returned no art descriptors');
    }
    return [
      for (final entry in raw)
        if (entry == null)
          null
        else if (entry is Map)
          ArtDescriptor(
            phash: entry['phash'] as Uint8List,
            dhash: entry['dhash'] as Uint8List,
            color: entry['color'] as Uint8List,
          )
        else
          throw StateError('still worker returned an invalid descriptor'),
    ];
  }

  Future<void> _writeStillDiagnostics({
    required Uint8List debugStillJpeg,
    required Uint8List matchJpeg,
    required DetectionResult detection,
    required ArtRecognitionResult artResult,
    required Map<String, int> timings,
    required FingerprintIndex index,
  }) async {
    final still = cv.imdecode(debugStillJpeg, cv.IMREAD_COLOR);
    final rectified = cv.imdecode(matchJpeg, cv.IMREAD_COLOR);
    if (still.isEmpty || rectified.isEmpty) {
      still.dispose();
      rectified.dispose();
      print('[CardexScan] debug diagnostics skipped: invalid worker preview');
      return;
    }
    final layout = artResult.candidates.isEmpty
        ? ArtLayout.standard
        : artResult.candidates.first.layout;
    final oriented = artResult.orientation == 180
        ? CardRectifier.rotate180(rectified)
        : null;
    final crop = ArtCropper.cropArt(oriented ?? rectified, layout);
    final normalized = ArtDescriptor.normalizeGray(crop);
    final rotated = CardRectifier.rotate180(rectified);
    final rotatedCrop = ArtCropper.cropArt(rotated, layout);
    final normalized180 = ArtDescriptor.normalizeGray(rotatedCrop);
    final descriptor = ArtDescriptor.fromCrop(crop);
    final oldFingerprint = CardRecognizer(index)
        .fingerprintRectified(rectified);
    try {
      final candidateCards = await CardCatalogMatcher.instance.cardsByIds(
        artResult.candidates.take(10).map((candidate) => candidate.cardId),
      );
      final oldDistances = <String, int>{};
      for (final candidate in artResult.candidates.take(10)) {
        final candidateIndex = index.ids.indexOf(candidate.cardId);
        if (candidateIndex >= 0) {
          oldDistances[candidate.cardId] = Fingerprint.hamming(
            oldFingerprint,
            index.fingerprintAt(candidateIndex),
          );
        }
      }
      await ScanDiagnostics.write(
        still: still,
        detection: detection,
        decision: artResult.decision.name,
        timings: timings,
        candidates: artResult.candidates,
        candidateCards: candidateCards,
        result: artResult.result,
        parsed: artResult.parsed,
        ocrRan: artResult.ocrRan,
        layout: layout,
        orientation: artResult.orientation,
        similarity0: artResult.similarity0,
        similarity180: artResult.similarity180,
        descriptor: descriptor,
        oldFingerprint: oldFingerprint,
        oldFingerprintDistances: oldDistances,
        rectified: rectified,
        artCrop: normalized,
        artCrop180: normalized180,
      );
    } finally {
      normalized.dispose();
      crop.dispose();
      oriented?.dispose();
      normalized180.dispose();
      rotatedCrop.dispose();
      rotated.dispose();
      rectified.dispose();
      still.dispose();
    }
  }

  void _showToast(
    String message, {
    bool isError = false,
    Duration duration = const Duration(milliseconds: 1500),
  }) {
    _toastTimer?.cancel();
    setState(() {
      _toastText = message;
      _toastIsError = isError;
    });
    _toastTimer = Timer(duration, () {
      if (mounted) {
        setState(() {
          _toastText = null;
        });
      }
    });
  }

  Future<void> _confirmMatch({ScanConfidence? autoSaveConfidence}) async {
    final card = _selectedCard;
    if (card == null || _confirmingMatch) return;
    final stopwatch = Stopwatch()..start();
    setState(() => _confirmingMatch = true);
    Future<void> save() => DatabaseService.instance.addCopies(
      card.id,
      CardVariant.normal,
      1,
    );
    final outcome = autoSaveConfidence != null
        ? await _saveGuard.autoSave(
            confidence: autoSaveConfidence,
            cardId: card.id,
            save: save,
          )
        : await _saveGuard.runForCard(card.id, save);
    debugPrint(
      '[CollectionTiming] confirmMatch outcome=${outcome.name} '
      'total=${stopwatch.elapsedMilliseconds}ms',
    );
    if (!mounted) return;
    if (outcome == ScanSaveOutcome.ignored) {
      setState(() => _confirmingMatch = false);
    } else if (outcome == ScanSaveOutcome.requiresConfirmation) {
      setState(() => _confirmingMatch = false);
    } else if (outcome == ScanSaveOutcome.alreadySaved) {
      await _scanAgain();
    } else if (outcome == ScanSaveOutcome.failed) {
      setState(() => _confirmingMatch = false);
      _showToast(
        "Couldn't save — try Confirm match again",
        isError: true,
        duration: const Duration(seconds: 3),
      );
    } else if (outcome == ScanSaveOutcome.saved) {
      _showToast(
        'Saved · ${card.displayName}',
        isError: false,
        duration: const Duration(milliseconds: 1500),
      );
      await _scanAgain();
    }
  }

  Future<void> _scanAgain() async {
    if (!mounted) return;
    _captureFailureHint = null;
    setState(() {
      _hint = 'Point the camera at a card';
      _showMatchPanel = false;
      _activeArtResult = null;
      _selectedCard = null;
      _confirmingMatch = false;
      _capturedRectifiedBytes = null;
      _pendingDiagnostics = null;
    });
    _scan.onEvent(const ScanAgainRequested());
    await _startStream();
  }

  Future<void> _searchManually() async {
    await _dismissResult();
    if (!mounted) return;
    await Navigator.of(context).push(
      CupertinoPageRoute<void>(builder: (_) => const AddCardScreen()),
    );
  }

  Future<void> _dismissResult() async {
    if (mounted) {
      setState(() {
        _showMatchPanel = false;
        _activeArtResult = null;
        _selectedCard = null;
        _confirmingMatch = false;
        _capturedRectifiedBytes = null;
        _pendingDiagnostics = null;
      });
    }
    _scan.onEvent(const ResultDismissed());
    await _startStream();
  }

  Future<ParsedCardText> _ocrStrips(
    Uint8List displayJpeg, {
    required int orientation,
  }) async {
    if (_textRecognizer == null) {
      return const ParsedCardText();
    }
    // Bottom ~12% carries number; top ~14% carries name. Start with the
    // art match's orientation, then retry the opposite side if OCR is partial.
    final worker = _worker;
    Future<Map<String, Uint8List>> getStrips(bool upsideDown) {
      if (worker != null && !worker.isDead) {
        return worker.processOcrStrips(upsideDown: upsideDown);
      }
      return ScannerWorker.prepareOcrStrips(
        displayJpeg,
        upsideDown: upsideDown,
      );
    }

    var strips = await getStrips(orientation == 180);
    var bottom = await _recognizeOcrStrip(strips['bottom']!);
    var top = await _recognizeOcrStrip(strips['top']!);
    var parsed = CardTextParser.parse(bottomText: bottom, topText: top);
    if (parsed.number == null || parsed.nameGuess == null) {
      strips = await getStrips(orientation != 180);
      bottom = await _recognizeOcrStrip(strips['bottom']!);
      top = await _recognizeOcrStrip(strips['top']!);
      final p2 = CardTextParser.parse(bottomText: bottom, topText: top);
      if (_ocrEvidence(p2) > _ocrEvidence(parsed)) parsed = p2;
    }
    return parsed;
  }

  int _ocrEvidence(ParsedCardText parsed) =>
      (parsed.number == null ? 0 : 1) +
      (parsed.printedTotal == null ? 0 : 1) +
      (parsed.nameGuess == null ? 0 : 1);

  Future<String> _recognizeOcrStrip(Uint8List encodedStrip) async {
    if (_ocrUnavailable) return '';
    final recognizer = _textRecognizer;
    if (recognizer == null) return '';
    if (encodedStrip.isEmpty) {
      throw StateError('OCR worker returned an empty image strip');
    }
    File? tmp;
    try {
      final directory = await getTemporaryDirectory();
      tmp = File(
        '${directory.path}/scan_ocr_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await tmp.writeAsBytes(encodedStrip, flush: true);
      final recognized = await recognizer.processImage(
        InputImage.fromFilePath(tmp.path),
      );
      return recognized.text;
    } on PlatformException catch (error, stackTrace) {
      _ocrUnavailable = true;
      debugPrint(
        '[CardexScan] OCR platform channel failed; continuing without OCR: '
        'code=${error.code} message=${error.message} details=${error.details}',
      );
      debugPrintStack(stackTrace: stackTrace);
      return '';
    } finally {
      final temporaryFile = tmp;
      if (temporaryFile != null) {
        try {
          await temporaryFile.delete();
        } on FileSystemException catch (error) {
          debugPrint(
            '[CardexScan] failed to remove temporary OCR image: $error',
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return CupertinoPageScaffold(
      backgroundColor: AppTheme.background,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: AppTheme.background,
        border: null,
        automaticallyImplyLeading: false,
        leading: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(),
          child: const Icon(CupertinoIcons.xmark, size: 19),
        ),
        middle: GestureDetector(
          onLongPress: () => setState(() => _showDebug = !_showDebug),
          child: const Text(
            'Card scanner',
            style: AppTheme.navTitle,
          ),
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
            CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: _showInfoDialog,
              child: const Icon(
                CupertinoIcons.info,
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
            const Icon(
              CupertinoIcons.camera,
              size: 56,
              color: AppTheme.textMuted,
            ),
            const SizedBox(height: 16),
            Text(
              _initError ?? 'Camera unavailable',
              textAlign: TextAlign.center,
              style: AppTheme.body,
            ),
            const SizedBox(height: 16),
            CupertinoButton(
              color: AppTheme.brandIndigo,
              borderRadius: BorderRadius.circular(12),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text(
                'Back',
                style: TextStyle(color: Color(0xFFFFFFFF)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _previewStack(CameraController c) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // CameraPreview letterboxes (contain) inside its aspect box;
        // map the overlay into that same rect so brackets hug the card.
        final previewRect = _previewDisplayRect(c, constraints.biggest);
        final size = previewRect.size;
        final mappedQuad = _smoothedQuad == null
            ? null
            : ScannerViewfinderGeometry.mappedQuad(
                normalizedQuad: [
                  for (final point in _smoothedQuad!) Offset(point.x, point.y),
                ],
                analysisW: _analysisW,
                analysisH: _analysisH,
                size: size,
                sensorOrientation:
                    _controllerDescription?.sensorOrientation ?? 0,
              );
        final disableAnimations = MediaQuery.of(context).disableAnimations;
        final activeResult = _activeArtResult;
        final resultCard = activeResult?.result.best;
        final candidates = activeResult == null
            ? const <CardModel>[]
            : <CardModel>[
                if (activeResult.result.best != null)
                  activeResult.result.best!,
                ...activeResult.result.alternatives,
              ].take(5).toList();

        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fromRect(
              rect: previewRect,
              child: CameraPreview(c),
            ),
            Positioned.fromRect(
              rect: previewRect,
              child: CustomPaint(
                painter: ScannerViewfinderPainter(
                  quad: mappedQuad,
                  state: _scan.state,
                  progress: _scan.progress,
                ),
              ),
            ),
            Positioned(
              top: 12,
              left: 16,
              right: 16,
              child: Center(
                child: ScannerStatusBadge(
                  text: _statusText,
                  state: _scan.state,
                ),
              ),
            ),
            if (_flashGreen) Container(color: const Color(0x6600C853)),
            if (_toastText != null)
              Positioned(
                top: 56,
                left: 16,
                right: 16,
                child: IgnorePointer(
                  child: Center(
                    child: ScannerToast(
                      text: _toastText!,
                      isError: _toastIsError,
                    ),
                  ),
                ),
              ),
            // Bottom Capture Block
            Positioned(
              left: 20,
              right: 20,
              bottom: MediaQuery.of(context).padding.bottom + 20,
              child: AnimatedOpacity(
                opacity: activeResult != null ? 0 : 1,
                duration: const Duration(milliseconds: 250),
                child: Column(
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: CupertinoButton(
                        color: const Color(0xFF0A84FF),
                        borderRadius: BorderRadius.circular(16),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        onPressed:
                            (_scan.state == ScanState.searching ||
                                    _scan.state == ScanState.locking) &&
                                !_capturing &&
                                !_initializing &&
                                !_indexLoading &&
                                _indexLoadError == null
                            ? () => unawaited(_captureStill(_lastDetection))
                            : null,
                        child: const Text(
                          'Capture card',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // Debug Overlay
            if (_showDebug && _lastDetection != null)
              Positioned(
                top: 112,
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
                      fontSize: 11,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            // Result Panel
            if (activeResult != null)
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: !_showMatchPanel,
                  child: AnimatedSlide(
                    offset: _showMatchPanel ? Offset.zero : const Offset(0, 1),
                    duration: disableAnimations
                        ? Duration.zero
                        : const Duration(milliseconds: 250),
                    curve: Curves.easeOutCubic,
                    child: AnimatedOpacity(
                      opacity: _showMatchPanel ? 1 : 0,
                      duration: disableAnimations
                          ? Duration.zero
                          : const Duration(milliseconds: 250),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: ScannerMatchPanel(
                          card: activeResult.result.confidence ==
                                  ScanConfidence.high
                              ? resultCard
                              : null,
                          candidates: candidates,
                          selectedCard: _selectedCard,
                          confidence: activeResult.result.confidence,
                          saving: _confirmingMatch,
                          onConfirm: () => unawaited(_confirmMatch()),
                          onScanAgain: () => unawaited(_scanAgain()),
                          onSearchManually: () =>
                              unawaited(_searchManually()),
                          onCancel: () => unawaited(_dismissResult()),
                          onSelect: (candidate) =>
                              setState(() => _selectedCard = candidate),
                          capturedPhoto: _capturedRectifiedBytes == null
                              ? null
                              : Image.memory(
                                  _capturedRectifiedBytes!,
                                  fit: BoxFit.contain,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, error, stackTrace) =>
                                      const SizedBox.shrink(),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  /// Rect where [CameraPreview] actually draws the video (aspect box,
  /// contain/letterboxed inside [available]). The overlay painter is
  /// placed in this rect so normalized points align with the image.
  Rect _previewDisplayRect(CameraController c, Size available) {
    final aspect = c.value.aspectRatio;
    final landscape =
        c.value.deviceOrientation == DeviceOrientation.landscapeLeft ||
        c.value.deviceOrientation == DeviceOrientation.landscapeRight;
    final displayAspect = landscape ? aspect : 1 / aspect;
    if (displayAspect <= 0 || !displayAspect.isFinite) {
      return Offset.zero & available;
    }
    final boxAspect = available.width / available.height;
    final Size rectSize;
    if (displayAspect > boxAspect) {
      rectSize = Size(available.width, available.width / displayAspect);
    } else {
      rectSize = Size(available.height * displayAspect, available.height);
    }
    return Rect.fromCenter(
      center: Offset(available.width / 2, available.height / 2),
      width: rectSize.width,
      height: rectSize.height,
    );
  }

  String get _statusText => _indexLoading
      ? 'Loading scanner database…'
      : _indexLoadError != null
      ? 'Scanner data unavailable — restart the app'
      : switch (_scan.state) {
    ScanState.searching => _hint ?? 'Point the camera at a card',
    ScanState.locking => 'Hold steady…',
    ScanState.capturing || ScanState.recognizing => 'Identifying card…',
    ScanState.showingResult =>
      _activeArtResult?.result.best == null
          ? 'Not sure — review candidates'
          : 'Confirm your match',
    ScanState.waitingForNewCard => 'Remove the card to scan the next',
  };

  void _showInfoDialog() {
    showCupertinoDialog<void>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: const Text('Visual Art Match'),
        content: const Text(
          'Scans match the card illustration against the on-device database.\n'
          'Works offline.\n'
          'Hold the card flat and steady.',
        ),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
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
