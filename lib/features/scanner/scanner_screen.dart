import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart'
    show CameraImageData, CameraImageFormat, CameraImagePlane;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../data/api/tcgdex_client.dart';
import '../../data/db/card_catalog_matcher.dart';
import '../../data/db/database_helper.dart';
import '../../models/card_item.model.dart';
import 'card_recognition.dart';
import 'frame_converter.dart';
import 'ocr/ocr_codec.dart';
import 'ocr/title_reader.dart';
import 'scan_parser.dart';

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  Future<void>? _controllerSetup;
  List<CameraDescription> _cameras = [];
  int _selectedCameraIndex = 0;
  bool _isInitialized = false;
  bool _permissionDenied = false;
  String? _cameraError;
  bool _isTorchOn = false;
  bool _isBusy = false;
  bool _isBorderGreen = false;

  // Batch Session items & 3-step pipeline state
  final List<CardItem> _batchItems = [];
  final Set<String> _sessionCardUids = {};
  String? _lastScannedUid;
  DateTime _lastScanHoldTime = DateTime.fromMillisecondsSinceEpoch(0);

  CardItem? _lastRecognizedToastCard;
  Timer? _toastTimer;

  final TextRecognizer _textRecognizer = TextRecognizer(
    script: TextRecognitionScript.latin,
  );
  final TCGdexClient _tcgClient = TCGdexClient();
  final CardCatalogMatcher _catalogMatcher = const CardCatalogMatcher();
  // Neural second opinion for damaged titles (PaddleOCR + TrOCR). Null when disabled via --dart-define=NEURAL_OCR=false.
  final TitleReader? _titleReader = TitleReader.enabled ? TitleReader() : null;
  final ScanLockDetector _scanLockDetector = ScanLockDetector();

  // Once a card is counted it stays "committed" until it has been out of view for _rearmAfter,
  // so holding one card in front of the camera can't add it again and again.
  static const Duration _rearmAfter = Duration(milliseconds: 2500);
  final Set<String> _committedKeys = {};
  String? _pendingKey;
  DateTime _lastSeenCommitted = DateTime.fromMillisecondsSinceEpoch(0);
  String? _lastVisionKey;
  DateTime _lastVisionAt = DateTime.fromMillisecondsSinceEpoch(0);

  DateTime _lastScanTime = DateTime.fromMillisecondsSinceEpoch(0);
  StageLatencyMetrics? _lastLatencyMetrics;

  // In-memory lookup cache
  final Map<String, dynamic> _lookupCache = {};
  String? _lastCatalogQueryKey;
  DateTime _lastCatalogVisualAt = DateTime.fromMillisecondsSinceEpoch(0);
  CardFingerprint? _lastCatalogFingerprint;
  List<CardCatalogMatch> _liveCatalogMatches = const [];
  bool _catalogErrorLogged = false;

  // Live "what the scanner sees" chip; ValueNotifier avoids full-screen rebuilds.
  final ValueNotifier<String?> _hint = ValueNotifier(null);

  // Stage trace, one logcat line per stage. prefix `Scan:`; grep with `adb logcat | grep -i flutter`.
  static void _log(String stage, Object? detail) {
    if (kDebugMode) debugPrint('Scan:$stage $detail');
  }

  // Zoom & Tap-to-Focus camera controls
  double _minZoomLevel = 1.0;
  double _maxZoomLevel = 1.0;
  double _currentZoomLevel = 1.0;
  double _baseZoomLevel = 1.0;
  Offset? _focusPointOffset;
  Timer? _focusRingTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopStream();
    _focusRingTimer?.cancel();
    final controller = _controller;
    final setup = _controllerSetup;
    if (controller != null) {
      if (setup == null) {
        unawaited(controller.dispose());
      } else {
        unawaited(setup.then<void>((_) => controller.dispose()));
      }
    }
    _textRecognizer.close();
    _titleReader?.dispose();
    _toastTimer?.cancel();
    _hint.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_controller == null || !_controller!.value.isInitialized) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _stopStream();
    } else if (state == AppLifecycleState.resumed && mounted) {
      _startStream();
    }
  }

  Future<void> _initCamera() async {
    final status = await Permission.camera.request();
    if (!mounted) return;
    if (!status.isGranted) {
      if (mounted) {
        setState(() {
          _permissionDenied = true;
          _cameraError = null;
        });
      }
      return;
    }

    try {
      _cameras = await availableCameras();
      if (!mounted) return;
      if (_cameras.isEmpty) {
        setState(() {
          _permissionDenied = false;
          _cameraError = 'No camera is available on this device.';
        });
        return;
      }

      final backCameraIndex = _cameras.indexWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
      );
      _selectedCameraIndex = backCameraIndex >= 0 ? backCameraIndex : 0;
      await _setupCameraController(_cameras[_selectedCameraIndex]);
    } catch (error) {
      debugPrint('Camera initialization error: $error');
      if (mounted) {
        setState(() {
          _permissionDenied = false;
          _cameraError = 'Could not start the camera. Please try again.';
        });
      }
    }
  }

  Future<void> _setupCameraController(CameraDescription camera) async {
    if (!mounted) return;
    if (_controller != null) {
      await _stopStream();
      await _controller!.dispose();
    }

    final controller = CameraController(
      camera,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: Platform.isAndroid
          ? ImageFormatGroup.nv21
          : ImageFormatGroup.bgra8888,
    );
    _controller = controller;
    final setupCompleted = Completer<void>();
    final setup = setupCompleted.future;
    _controllerSetup = setup;

    try {
      await controller.initialize();
      if (!mounted || !identical(_controller, controller)) return;
      try {
        _minZoomLevel = await controller.getMinZoomLevel();
        _maxZoomLevel = await controller.getMaxZoomLevel();
        _currentZoomLevel = 1.0;
      } catch (_) {}

      try {
        await _controller!.setFocusMode(FocusMode.auto);
        await _controller!.setFocusPoint(const Offset(0.5, 0.5));
        await _controller!.setExposureMode(ExposureMode.auto);
        // Slightly negative EV keeps foil glare from blowing out; clamp to the device range.
        try {
          final minEv = await _controller!.getMinExposureOffset();
          final maxEv = await _controller!.getMaxExposureOffset();
          final ev = -0.5.clamp(minEv, maxEv).toDouble();
          if (ev != 0) await _controller!.setExposureOffset(ev);
        } catch (_) {}
      } catch (_) {}

      // Torch stays off by default; pin it explicitly so nothing fires a flash on its own.
      try {
        await _controller!.setFlashMode(
          _isTorchOn ? FlashMode.torch : FlashMode.off,
        );
      } catch (_) {}

      if (mounted) {
        setState(() {
          _isInitialized = true;
          _permissionDenied = false;
          _cameraError = null;
        });
        _startStream();
      }
    } catch (error) {
      debugPrint('Camera controller setup error: $error');
      if (mounted) {
        setState(() {
          _isInitialized = false;
          _cameraError = 'Could not start the camera. Please try again.';
        });
      }
    } finally {
      setupCompleted.complete();
      if (identical(_controllerSetup, setup)) {
        _controllerSetup = null;
      }
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2) return;
    _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
    setState(() => _isInitialized = false);
    await _setupCameraController(_cameras[_selectedCameraIndex]);
  }

  Future<void> _onTapToFocus(
    TapDownDetails details,
    BoxConstraints constraints,
  ) async {
    if (_controller == null || !_controller!.value.isInitialized) return;

    final x = details.localPosition.dx / constraints.maxWidth;
    final y = details.localPosition.dy / constraints.maxHeight;

    setState(() {
      _focusPointOffset = details.localPosition;
    });

    _focusRingTimer?.cancel();
    _focusRingTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) {
        setState(() => _focusPointOffset = null);
      }
    });

    try {
      final point = Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));
      await _controller!.setFocusPoint(point);
      await _controller!.setFocusMode(FocusMode.auto);
      await _controller!.setExposurePoint(point);
      await _controller!.setExposureMode(ExposureMode.auto);
    } catch (e) {
      debugPrint('Tap to focus error: $e');
    }
  }

  void _onScaleStart(ScaleStartDetails details) {
    _baseZoomLevel = _currentZoomLevel;
  }

  Future<void> _onScaleUpdate(ScaleUpdateDetails details) async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    final zoom = ((_baseZoomLevel * details.scale).clamp(
      _minZoomLevel,
      math.min(_maxZoomLevel, 5.0),
    )).toDouble();
    if ((zoom - _currentZoomLevel).abs() > 0.05) {
      _currentZoomLevel = zoom;
      try {
        await _controller!.setZoomLevel(zoom);
        if (mounted) setState(() {});
      } catch (e) {
        debugPrint('Zoom error: $e');
      }
    }
  }

  Widget _buildCameraView() {
    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) => _onTapToFocus(details, constraints),
          onScaleStart: _onScaleStart,
          onScaleUpdate: _onScaleUpdate,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Center(child: CameraPreview(_controller!)),
              if (_focusPointOffset != null)
                Positioned(
                  left: _focusPointOffset!.dx - 28,
                  top: _focusPointOffset!.dy - 28,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 1.4, end: 1.0),
                    duration: const Duration(milliseconds: 250),
                    builder: (context, scale, child) {
                      return Transform.scale(
                        scale: scale,
                        child: Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: const Color(0xFFEAB308),
                              width: 2.0,
                            ),
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.center_focus_weak,
                              color: Color(0xFFEAB308),
                              size: 24,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _startStream() async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    if (_controller!.value.isStreamingImages) return;

    try {
      await _controller!.startImageStream(_processCameraImage);
    } catch (error) {
      debugPrint('Camera image stream error: $error');
      if (mounted) {
        setState(() {
          _cameraError = 'Could not start card scanning. Please try again.';
        });
      }
    }
  }

  Future<void> _stopStream() async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    if (_controller!.value.isStreamingImages) {
      try {
        await _controller!.stopImageStream();
      } catch (_) {}
    }
  }

  Future<void> _toggleTorch() async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    try {
      _isTorchOn = !_isTorchOn;
      await _controller!.setFlashMode(
        _isTorchOn ? FlashMode.torch : FlashMode.off,
      );
      setState(() {});
    } catch (_) {}
  }

  Future<void> _processCameraImage(
    CameraImage image, {
    bool force = false,
  }) async {
    if (_isBusy && !force) return;

    final now = DateTime.now();
    if (_committedKeys.isNotEmpty &&
        now.difference(_lastSeenCommitted) > _rearmAfter) {
      _committedKeys.clear();
      _scanLockDetector.reset();
    }
    if (!force && now.difference(_lastScanTime).inMilliseconds < 150) {
      return;
    }
    _lastScanTime = now;
    _isBusy = true;
    _log(
      'frame',
      '${image.width}x${image.height} planes=${image.planes.length} fmt=${image.format.raw}',
    );

    final stopwatchTotal = Stopwatch()..start();
    final stopwatchSharpness = Stopwatch()..start();

    try {
      int sharpnessMs = 0;
      // Plane 0 is luma only on Android (NV21); on iOS it is interleaved BGRA, so skip the gate there.
      if (Platform.isAndroid && image.planes.isNotEmpty) {
        final yPlane = image.planes[0];
        final variance = ImageSharpnessEvaluator.computeLaplacianVariance(
          yPlane.bytes,
          image.width,
          image.height,
        );
        stopwatchSharpness.stop();
        sharpnessMs = stopwatchSharpness.elapsedMilliseconds;

        if (variance < 8.0 && !force) {
          // Foil glare flattens contrast, so this gate was silently dropping every
          // frame of a shiny card. Log it and keep the hint alive instead.
          _log('sharpness-skip', variance.toStringAsFixed(1));
          _hint.value ??= 'Scanning… hold the card steady';
          return;
        }
      } else {
        stopwatchSharpness.stop();
        sharpnessMs = stopwatchSharpness.elapsedMilliseconds;
      }

      final stopwatchOcr = Stopwatch()..start();
      final inputImage = _inputImageFromCameraImage(image);
      if (inputImage == null) {
        _isBusy = false;
        return;
      }

      _log(
        'inputImage',
        'built nv21 ${image.width}x${image.height} rot=${_controller?.description.sensorOrientation}',
      );
      final recognizedText = await _textRecognizer.processImage(inputImage);
      _log('ocr', 'blocks=${recognizedText.blocks.length}');
      // Top-to-bottom order so the card name (top strip) wins over body text.
      final ocrLines = [for (final b in recognizedText.blocks) ...b.lines]
        ..sort((a, b) => a.boundingBox.top.compareTo(b.boundingBox.top));
      final lines = ocrLines.map((l) => l.text).toList();
      _log('ocrLines', '${lines.length} chars=${lines.join(' ').length}');

      var parsed = CardTextParser.parse(lines);
      _log('parsed', 'name=${parsed.name} num=${parsed.collectorNumber}');
      // Name lost to glare but a clean number survived: recover the name from the local catalog.
      if (!parsed.isValid && parsed.collectorNumber != null) {
        try {
          final byNumber = await _catalogMatcher.search(
            localId: parsed.collectorNumber,
          );
          final sameNumber = byNumber
              .where(
                (m) =>
                    normalizeCardNumber(m.localId) ==
                    normalizeCardNumber(parsed.collectorNumber),
              )
              .toList();
          if (sameNumber.length == 1) {
            _log('catalog-by-number', 'name=${sameNumber.first.name}');
            parsed = CardTextParserResult(
              name: sameNumber.first.name,
              collectorNumber: parsed.collectorNumber,
              rawLines: parsed.rawLines,
            );
          } else {
            _log('catalog-by-number', 'candidates=${sameNumber.length}');
          }
        } catch (e) {
          _log('catalog-by-number-error', e);
        }
      }
      // ML Kit locates the title; when its text looks damaged, re-read just that strip with PaddleOCR / TrOCR.
      if (_titleReader != null &&
          lines.length >= 3 &&
          isSuspiciousName(parsed.name)) {
        final box = _titleLineBox(ocrLines, parsed);
        if (box != null) {
          final better = await _titleReader.improveName(
            image: image,
            sensorOrientation: _controller?.description.sensorOrientation ?? 0,
            titleBox: box,
          );
          if (better != null) {
            parsed = CardTextParserResult(
              name: better,
              collectorNumber: parsed.collectorNumber,
              rawLines: parsed.rawLines,
            );
          }
        }
      }
      final previousCatalogFrameAt = _lastCatalogVisualAt;
      final catalogMatches = await _updateLocalCatalog(image, parsed, now);
      final catalogFrameUpdated =
          _lastCatalogVisualAt != previousCatalogFrameAt;
      _log('catalog', 'matches=${catalogMatches.length}');
      _hint.value = _scanHint(parsed, catalogMatches);
      stopwatchOcr.stop();
      final ocrMs = stopwatchOcr.elapsedMilliseconds;

      if (_isCommitted(parsed)) {
        _lastSeenCommitted = now;
        return;
      }

      int visionMs = 0;
      CardTextParserResult finalParsed = parsed;
      var fromVision = false;
      final localVisualMatch = _confidentVisualMatch(catalogMatches);
      if (!finalParsed.isValid && localVisualMatch != null) {
        finalParsed = CardTextParserResult(
          name: localVisualMatch.name,
          collectorNumber: localVisualMatch.localId,
          rawLines: parsed.rawLines,
        );
      }

      // Only spend an API call when local text and artwork matching cannot identify the card.
      if ((!finalParsed.isValid || finalParsed.collectorNumber == null) &&
          lines.length >= 3 &&
          localVisualMatch == null) {
        final stopwatchVision = Stopwatch()..start();
        final vision = await _callVisionApiFallback(image);
        stopwatchVision.stop();
        visionMs = stopwatchVision.elapsedMilliseconds;
        if (vision != null) {
          final vKey = normalizeCardName(vision.name);
          final repeated =
              vKey != null &&
              vKey == _lastVisionKey &&
              DateTime.now().difference(_lastVisionAt) <
                  const Duration(seconds: 20);
          _lastVisionKey = vKey;
          _lastVisionAt = DateTime.now();
          if (visionReadIsTrusted(
            ocr: parsed,
            vision: vision,
            lines: lines,
            repeatedRead: repeated,
          )) {
            finalParsed = vision;
            fromVision = true;
          } else {
            debugPrint(
              'Vision read ignored (unconfirmed): ${vision.name} vs OCR ${parsed.name}',
            );
            if (!parsed.isValid) _hint.value = 'Checking ${vision.name}…';
          }
        }
      }

      if (fromVision && _isCommitted(finalParsed)) {
        _lastSeenCommitted = now;
        return;
      }

      // Don't count cached fingerprints as new frames in the 2-of-3 stability window.
      final isStableScan =
          fromVision ||
          force ||
          ((parsed.isValid || catalogFrameUpdated) &&
              _scanLockDetector.processFrame(finalParsed));
      _log('lock', 'stable=$isStableScan vision=$fromVision force=$force');

      stopwatchTotal.stop();
      if (mounted) {
        setState(() {
          _lastLatencyMetrics = StageLatencyMetrics(
            sharpnessCheckMs: sharpnessMs,
            ocrMs: ocrMs,
            visionApiMs: visionMs,
            totalMs: stopwatchTotal.elapsedMilliseconds,
          );
        });
      }

      if (isStableScan && finalParsed.isValid && finalParsed.name != null) {
        // Vision reads are single-frame; OCR reads use the fields voted over the recent frames.
        final voted = fromVision
            ? finalParsed
            : (_scanLockDetector.consensus ?? finalParsed);
        final cardName = voted.name!;
        final collectorNum = CardTextParser.sanitizeCollectorNumber(
          voted.collectorNumber,
        );
        final cardUid = ScanResult.generateUid(
          cardName,
          collectorNum,
          null,
          const [],
        );

        final scanResult = ScanResult(
          cardUid: cardUid,
          name: cardName,
          collectorNumber: collectorNum,
          cardTreatment: 'standard',
          autoCommit: cardName.isNotEmpty,
          confidence: collectorNum != null ? 0.96 : 0.82,
        );

        _pendingKey = normalizeCardName(cardName);
        _hint.value =
            'Locked: $cardName${collectorNum == null ? '' : ' · $collectorNum'}';
        _log('lookup', '$cardName $collectorNum');
        await onCardScanned(
          scanResult,
          visualFingerprint: _lastCatalogFingerprint,
        );
        // Lookup, download or the duplicate dialog may have taken a while with the card still in view.
        _lastSeenCommitted = DateTime.now();
        _log(
          'lookup-done',
          'batch=${_batchItems.fold<int>(0, (s, i) => s + i.quantity)}',
        );
      }
    } catch (e) {
      // A single bad frame (e.g. an ML Kit conversion hiccup) must not take over
      // the live hint banner; the next frame usually succeeds on its own.
      _log('error', e);
    } finally {
      _isBusy = false;
    }
  }

  // Manual capture: run one high-quality frame through the same pipeline, bypassing
  // the sharpness gate and stability window. The stream keeps running between taps.
  Future<void> _captureStill() async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    if (_isBusy) return;
    _hint.value = 'Capturing…';
    try {
      final taken = await _controller!.takePicture();
      final bytes = await taken.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return;
      final rotated = _controller!.description.sensorOrientation == 90
          ? img.copyRotate(decoded, angle: 90)
          : decoded;
      final w = rotated.width, h = rotated.height;
      final rgb = Uint8List(w * h * 3);
      final px = rotated.toUint8List();
      for (var i = 0; i < w * h; i++) {
        rgb[i * 3] = px[i * 4];
        rgb[i * 3 + 1] = px[i * 4 + 1];
        rgb[i * 3 + 2] = px[i * 4 + 2];
      }
      final cameraImage = CameraImage.fromPlatformInterface(
        CameraImageData(
          format: const CameraImageFormat(ImageFormatGroup.jpeg, raw: 256),
          planes: [
            CameraImagePlane(bytes: rgb, bytesPerRow: w * 3, bytesPerPixel: 3),
          ],
          width: w,
          height: h,
        ),
      );
      await _processCameraImage(cameraImage, force: true);
    } catch (e) {
      _log('capture-error', e);
    }
  }

  Future<List<CardCatalogMatch>> _updateLocalCatalog(
    CameraImage image,
    CardTextParserResult parsed,
    DateTime now,
  ) async {
    final number = CardTextParser.sanitizeCollectorNumber(
      parsed.collectorNumber,
    );
    final queryKey =
        '${normalizeCardName(parsed.name) ?? ''}|${normalizeCardNumber(number) ?? ''}';
    final refresh =
        queryKey != _lastCatalogQueryKey ||
        now.difference(_lastCatalogVisualAt).inMilliseconds >= 350;
    if (!refresh) return _liveCatalogMatches;
    _lastCatalogQueryKey = queryKey;
    _lastCatalogVisualAt = now;

    try {
      _lastCatalogFingerprint = await fingerprintCameraFrame({
        'width': image.width,
        'height': image.height,
        'rotation': _controller?.description.sensorOrientation ?? 0,
        'format': Platform.isAndroid ? 'nv21' : 'bgra',
        'planes': [
          for (final plane in image.planes)
            <String, Object?>{
              'bytes': plane.bytes,
              'bytesPerRow': plane.bytesPerRow,
            },
        ],
      });
      _liveCatalogMatches = await _catalogMatcher.search(
        name: parsed.isValid ? parsed.name : null,
        localId: number,
        visual: _lastCatalogFingerprint,
      );
    } catch (error) {
      if (!_catalogErrorLogged) {
        debugPrint('Local card catalog unavailable: $error');
        _catalogErrorLogged = true;
      }
      _liveCatalogMatches = const [];
      _lastCatalogFingerprint = null;
    }
    return _liveCatalogMatches;
  }

  String? _scanHint(
    CardTextParserResult parsed,
    List<CardCatalogMatch> matches,
  ) {
    if (!parsed.isValid && parsed.collectorNumber == null) {
      return 'Scanning… hold the card steady';
    }
    if (!parsed.isValid) {
      return 'Number ${parsed.collectorNumber} read — name hidden by glare, tilt the card';
    }
    if (parsed.collectorNumber == null) {
      return '${parsed.name} — number unreadable, tilt the card if there is glare';
    }
    final detected = parsed.isValid
        ? '${parsed.name}${parsed.collectorNumber == null ? '' : ' · ${parsed.collectorNumber}'}'
        : null;
    if (matches.isEmpty) return detected;
    final candidates = matches
        .take(3)
        .map(
          (match) =>
              '${match.name} · ${match.setName} · ${(match.confidence * 100).round()}%',
        )
        .join('  |  ');
    final remaining = matches.length > 3 ? '  +${matches.length - 3}' : '';
    if (detected == null) return 'Visual: $candidates$remaining';
    return '$detected\n$candidates$remaining';
  }

  CardCatalogMatch? _confidentVisualMatch(List<CardCatalogMatch> matches) {
    if (matches.isEmpty || matches.first.visualSimilarity < 0.72) return null;
    if (matches.length > 1 &&
        matches.first.visualSimilarity - matches[1].visualSimilarity < 0.07) {
      return null;
    }
    return matches.first;
  }

  /// Bounding box (upright image coordinates) of the line(s) ML Kit read the card name from.
  Rect? _titleLineBox(List<TextLine> lines, CardTextParserResult parsed) {
    final name = parsed.name;
    if (name != null) {
      final nameNorm = normalizeCardName(name);
      final matchingBoxes = <Rect>[];
      for (final l in lines) {
        final cleaned = CardTextParser.cleanName(l.text);
        if (cleaned != null && nameNorm != null) {
          final cNorm = normalizeCardName(cleaned);
          if (cNorm != null &&
              cNorm.isNotEmpty &&
              (nameNorm.contains(cNorm) || cNorm.contains(nameNorm))) {
            matchingBoxes.add(l.boundingBox);
          }
        }
      }
      if (matchingBoxes.isNotEmpty) {
        double left = matchingBoxes.first.left;
        double top = matchingBoxes.first.top;
        double right = matchingBoxes.first.right;
        double bottom = matchingBoxes.first.bottom;
        for (final b in matchingBoxes.skip(1)) {
          left = math.min(left, b.left);
          top = math.min(top, b.top);
          right = math.max(right, b.right);
          bottom = math.max(bottom, b.bottom);
        }
        if (RegExp(r'\sV$', caseSensitive: false).hasMatch(name)) {
          // Include room for MAX/STAR when ML Kit stopped after the V.
          right += (bottom - top) * 2.5;
        }
        return Rect.fromLTRB(left, top, right, bottom);
      }
    }
    // No usable name: take the topmost reasonably wide line that is not obvious card boilerplate.
    for (final l in lines) {
      final t = l.text.toLowerCase().replaceAll('é', 'e');
      final boiler =
          t.contains('basic') ||
          t.contains('stage') ||
          CardTextParser.noiseKeywords.any(t.contains);
      if (!boiler && l.text.trim().length >= 3 && l.boundingBox.width > 60) {
        return l.boundingBox;
      }
    }
    return null;
  }

  // The API key lives ONLY on the proxy (see worker/). The app knows just the proxy URL and a
  // low-value app token, so extracting them from the APK never exposes the real key.
  // Build with: flutter run --dart-define=VISION_PROXY_URL=https://... --dart-define=VISION_APP_TOKEN=...
  static const _visionUrl = String.fromEnvironment('VISION_PROXY_URL');
  static const _visionToken = String.fromEnvironment('VISION_APP_TOKEN');
  DateTime _lastVisionCall = DateTime.fromMillisecondsSinceEpoch(0);

  // Sends a downscaled full-color frame: NV21 -> RGB on Android, BGRA -> RGB on iOS.
  Future<CardTextParserResult?> _callVisionApiFallback(
    CameraImage image,
  ) async {
    if (_visionUrl.isEmpty || _visionToken.isEmpty || _controller == null) {
      return null;
    }
    final now = DateTime.now();
    if (now.difference(_lastVisionCall).inSeconds < 4) return null;
    _lastVisionCall = now;

    try {
      final w = image.width, h = image.height;
      final Uint8List rgb;
      if (Platform.isAndroid) {
        final plane0 = image.planes.first;
        final converted = FrameConverter.nv21PlanesToRgb(
          y: plane0.bytes,
          yStride: plane0.bytesPerRow,
          vu: image.planes.length > 1 ? image.planes[1].bytes : null,
          vuStride: image.planes.length > 1
              ? image.planes[1].bytesPerRow
              : null,
          width: w,
          height: h,
        );
        if (converted == null) return null;
        rgb = converted;
      } else {
        rgb = FrameConverter.bgraToRgb(
          bytes: image.planes.first.bytes,
          stride: image.planes.first.bytesPerRow,
          width: w,
          height: h,
        );
      }
      var frame = img.Image.fromBytes(
        width: w,
        height: h,
        bytes: rgb.buffer,
        numChannels: 3,
      );
      final rotation = _controller!.description.sensorOrientation;
      if (rotation != 0) frame = img.copyRotate(frame, angle: rotation);

      // Downscale: smaller upload, lower cost, and the proxy rejects oversized bodies.
      if (frame.width > 1280) frame = img.copyResize(frame, width: 1280);

      final res = await http
          .post(
            Uri.parse(_visionUrl),
            headers: {
              'x-app-token': _visionToken,
              'content-type': 'application/json',
            },
            body: jsonEncode({
              'image': base64Encode(img.encodeJpg(frame, quality: 75)),
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return null;

      var text = (jsonDecode(res.body)['content'][0]['text'] as String);
      text = text.substring(text.indexOf('{'), text.lastIndexOf('}') + 1);
      final m = jsonDecode(text) as Map<String, dynamic>;

      if (((m['confidenceScore'] as num?) ?? 0) < 0.5) return null;
      final name = m['name']?.toString().trim();
      if (name == null || name.isEmpty) return null;

      var number = m['number']?.toString();
      final total = m['setTotal']?.toString();
      if (number != null &&
          total != null &&
          RegExp(r'^\d+$').hasMatch(number)) {
        number = '$number/$total';
      }
      return CardTextParserResult(
        name: name,
        collectorNumber: CardTextParser.sanitizeCollectorNumber(number),
      );
    } catch (e) {
      debugPrint('Vision fallback error: $e');
      return null;
    }
  }

  bool _isCommitted(CardTextParserResult r) {
    if (!r.isValid) return false;
    final key = normalizeCardName(r.name);
    return key != null && _committedKeys.contains(key);
  }

  void _markCommitted(String resolvedName) {
    final pending = _pendingKey;
    final resolved = normalizeCardName(resolvedName);
    _committedKeys.addAll([?pending, ?resolved]);
    _lastSeenCommitted = DateTime.now();
    _scanLockDetector.reset();
  }

  Future<bool> _confirmDuplicateScan(CardItem existing) async {
    if (!mounted) return false;
    final add = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF17171A),
        title: const Text(
          'Already scanned',
          style: TextStyle(color: Colors.white),
        ),
        content: Text(
          '${existing.name} (#${existing.collectorNumber}) is already in this batch '
          '(x${existing.quantity}). Add another copy?',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Skip'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Add copy'),
          ),
        ],
      ),
    );
    return add ?? false;
  }

  Future<void> onCardScanned(
    ScanResult result, {
    CardFingerprint? visualFingerprint,
  }) async {
    final now = DateTime.now();

    // 1. Frame-hold cooldown: ignore camera holding still on the same card for 2.5s
    if (result.cardUid == _lastScannedUid &&
        now.difference(_lastScanHoldTime).inMilliseconds < 2500) {
      return;
    }
    _lastScannedUid = result.cardUid;
    _lastScanHoldTime = now;

    HapticFeedback.lightImpact();
    if (mounted) {
      setState(() => _isBorderGreen = true);
    }
    await Future.delayed(const Duration(milliseconds: 150));
    if (mounted) {
      setState(() => _isBorderGreen = false);
    }

    final isGoldOrFullArt =
        result.cardTreatment == 'gold_secret_rare' ||
        result.cardTreatment == 'full_art' ||
        result.cardTreatment == 'alt_art' ||
        result.cardTreatment == 'rainbow_rare';

    await _executeCardSearchAndSave(
      result.name,
      result.collectorNumber,
      hp: result.hp,
      attacks: result.attacks,
      isGoldOrFullArt: isGoldOrFullArt,
      visualFingerprint: visualFingerprint,
    );
  }

  Future<void> _executeCardSearchAndSave(
    String cardName,
    String? collectorNo, {
    int? hp,
    List<String>? attacks,
    bool isGoldOrFullArt = false,
    CardFingerprint? visualFingerprint,
  }) async {
    final query = cardName.trim();
    if (query.isEmpty) return;

    final normScanNum = normalizeCardNumber(collectorNo);
    final cacheKey = '${query.toLowerCase()}|${normScanNum ?? ''}|${hp ?? ''}';

    List<CardCatalogMatch> catalogMatches = const [];
    try {
      catalogMatches = await _catalogMatcher.search(
        name: query,
        localId: collectorNo,
        visual: visualFingerprint,
      );
    } catch (error) {
      if (!_catalogErrorLogged) {
        debugPrint('Local card catalog lookup failed: $error');
        _catalogErrorLogged = true;
      }
    }

    var hit = catalogMatches.isEmpty
        ? _lookupCache[cacheKey] as _SearchHit?
        : null;
    if (hit == null && catalogMatches.isEmpty) {
      hit = await _searchWithFallbacks(query, normScanNum);
      if (hit.results.isNotEmpty) _lookupCache[cacheKey] = hit;
    }
    hit ??= _SearchHit([for (final match in catalogMatches) match.card], query);
    final results = hit.results;
    final matchName = hit.name;

    if (results.isEmpty) {
      _hint.value = 'No match: $query';
      return;
    }

    final candidates = results
        .whereType<Map<String, dynamic>>()
        .map((c) => CardCandidate.fromMap(c))
        .toList();

    // 1. Check if we already have the exact same card in the batch or local DB
    final existingMatch = _findExistingSameCard(
      candidates,
      cardName: query,
      normalizedNumber: normScanNum,
      hp: hp,
      isGoldOrFullArt: isGoldOrFullArt,
    );
    if (existingMatch != null) {
      await _handleBatchAutoUpload(
        existingMatch.rawData,
        isGoldOrFullArt: isGoldOrFullArt,
      );
      return;
    }

    // 2. Only accept a candidate supported by the scanned card details.
    CardCandidate? chosen;
    if (catalogMatches.isNotEmpty) {
      final best = catalogMatches.first;
      final next = catalogMatches.length > 1 ? catalogMatches[1] : null;
      final numberMatches =
          normScanNum != null &&
          normalizeCardNumber(best.localId) != null &&
          cardNumbersMatch(normalizeCardNumber(best.localId)!, normScanNum);
      final textIsUnique =
          best.confidence >= 0.8 &&
          namesMatch(best.name, query) &&
          numberMatches &&
          (next == null || best.confidence - next.confidence >= 0.08);
      final visualIsUnique =
          visualFingerprint != null &&
          best.visualSimilarity >= 0.72 &&
          (next == null ||
              best.visualSimilarity - next.visualSimilarity >= 0.07);
      if (textIsUnique || visualIsUnique) {
        chosen = CardCandidate.fromMap(best.card);
      }
    }
    chosen ??= findBestCardMatch(
      candidates,
      scannedName: matchName,
      scannedNumber: collectorNo,
      scannedHp: hp,
      scannedAbilitiesOrAttacks: attacks ?? const [],
    );

    // Strict match was ambiguous (same name+number in several sets). Never guess without a
    // number; break ties by the printed set total (009/163 -> set with 163 cards).
    if (chosen == null) {
      final sameName = candidates
          .where((c) => namesMatch(c.name, matchName))
          .toList();
      // Broad (partial-name) hits must match the name; otherwise any card with that number would win.
      final byNum = (sameName.isNotEmpty || hit.broad ? sameName : candidates)
          .where(
            (c) =>
                normScanNum != null &&
                normalizeCardNumber(c.localId) == normScanNum,
          )
          .toList();
      if (byNum.isEmpty) {
        // Name is right but number unreadable/unmatched: let the user pick instead of discarding.
        if (sameName.isEmpty || sameName.length > 6) {
          _hint.value =
              'No match: $query ${collectorNo ?? '(number not read)'}';
          return;
        }
        // TCGdex list results only carry id/number/name/image, so attacks and HP are empty.
        // Fetch full details and narrow by what was read off the card (e.g. "Max Discharge",
        // 180 HP) before bothering the user; a single survivor is chosen automatically.
        var options = sameName;
        final details = await Future.wait(
          sameName.map((c) => _tcgClient.getCardDetail(c.id)),
        );
        if (details.every((d) => d != null)) {
          options = narrowByDetails(
            [for (final d in details) CardCandidate.fromMap(d!)],
            scannedHp: hp,
            scannedMoves: attacks ?? const [],
          );
        }
        chosen = options.length == 1
            ? options.first
            : await _pickCandidate(options);
        if (chosen == null) {
          _lastScanHoldTime = DateTime.now().add(const Duration(seconds: 8));
          _hint.value =
              'No match: $query ${collectorNo ?? '(number not read)'}';
          return;
        }
      } else {
        chosen = byNum.first;
        final total = int.tryParse(
          RegExp(r'/\D*0*(\d+)').firstMatch(collectorNo ?? '')?.group(1) ?? '',
        );
        if (total != null && byNum.length > 1) {
          for (final c in byNum) {
            final d = await _tcgClient.getCardDetail(c.id);
            if (d?['set']?['cardCount']?['official'] == total) {
              chosen = c;
              break;
            }
          }
        }
      }
    }

    await _handleBatchAutoUpload(
      chosen!.rawData,
      isGoldOrFullArt: isGoldOrFullArt,
    );
  }

  /// Tries number+name, name spellings, then name fragments (prefix/suffix) so one OCR typo still finds the card.
  Future<_SearchHit> _searchWithFallbacks(String query, String? num) async {
    if (num != null && RegExp(r'^\d+$').hasMatch(num)) {
      for (final id in {num, num.padLeft(3, '0')}) {
        final r = await _tcgClient.searchCards(query, localId: id);
        if (r.isNotEmpty) return _SearchHit(r, query);
      }
    }
    for (final v in nameVariants(query)) {
      final r = await _tcgClient.searchCards(v);
      if (r.isNotEmpty) return _SearchHit(r, v);
    }
    final word = (query.split(
      RegExp(r'\s+'),
    )..sort((a, b) => b.length.compareTo(a.length))).first;
    if (word.length >= 5) {
      for (final frag in [
        word.substring(0, 4),
        word.substring(word.length - 4),
      ]) {
        final r = await _tcgClient.searchCards(frag);
        if (r.isNotEmpty) return _SearchHit(r, query, broad: true);
      }
    }
    return _SearchHit(const [], query);
  }

  Future<CardCandidate?> _pickCandidate(List<CardCandidate> options) async {
    if (!mounted) return null;
    return showModalBottomSheet<CardCandidate>(
      context: context,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          for (final c in options)
            ListTile(
              leading: Image.network(
                _resolveRemoteImageUrl(c.rawData['image']) ?? '',
                width: 40,
                errorBuilder: (_, _, _) => const Icon(Icons.style),
              ),
              title: Text(c.name),
              subtitle: Text('#${c.localId ?? ''} · ${c.id}'),
              onTap: () => Navigator.pop(ctx, c),
            ),
        ],
      ),
    );
  }

  CardCandidate? _findExistingSameCard(
    List<CardCandidate> candidates, {
    required String cardName,
    required String? normalizedNumber,
    required int? hp,
    required bool isGoldOrFullArt,
  }) {
    final targetName = cardName.toLowerCase().trim();

    // Check current batch items first
    for (final item in _batchItems) {
      final sameName = item.name.toLowerCase().trim() == targetName;
      final itemNum = normalizeCardNumber(item.collectorNumber);
      final sameNum =
          normalizedNumber != null &&
          normalizedNumber.isNotEmpty &&
          itemNum == normalizedNumber;

      if (sameName && sameNum) {
        for (final c in candidates) {
          final sameCandidateName = c.name.toLowerCase().trim() == targetName;
          if (c.id == item.cardId ||
              (sameCandidateName &&
                  normalizeCardNumber(c.localId) == itemNum)) {
            return c;
          }
        }
      }
    }

    // If no collector number was read, match same name + HP if previously scanned
    if ((normalizedNumber == null || normalizedNumber.isEmpty) && hp != null) {
      for (final c in candidates) {
        if (c.name.toLowerCase().trim() == targetName && c.hp == hp) {
          final alreadyInBatch = _batchItems.any((b) => b.cardId == c.id);
          if (alreadyInBatch) return c;
        }
      }
    }

    return null;
  }

  String? _resolveRemoteImageUrl(dynamic rawImage) {
    if (rawImage == null) return null;
    final url = rawImage.toString().trim();
    if (url.isEmpty) return null;
    if (url.endsWith('.png') ||
        url.endsWith('.jpg') ||
        url.endsWith('.jpeg') ||
        url.endsWith('.webp')) {
      return url;
    }
    return '$url/high.webp';
  }

  Future<void> _handleBatchAutoUpload(
    Map<String, dynamic> cardData, {
    bool isGoldOrFullArt = false,
  }) async {
    final name = (cardData['name'] ?? 'Unknown').toString().trim();
    final localId = (cardData['localId'] ?? '').toString().trim();
    final normId = normalizeCardNumber(localId) ?? localId.toLowerCase();
    final key = '${name.toLowerCase()}_$normId';

    if (_sessionCardUids.contains(key)) {
      await _processSelectedCard(cardData, isGoldOrFullArt: isGoldOrFullArt);
      return;
    }

    _sessionCardUids.add(key);
    await _processSelectedCard(cardData, isGoldOrFullArt: isGoldOrFullArt);
  }

  Future<void> _processSelectedCard(
    Map<String, dynamic> cardData, {
    bool isGoldOrFullArt = false,
  }) async {
    final cardId = (cardData['id'] ?? 'unknown').toString();
    final variantLabel = isGoldOrFullArt ? 'Special / Foil' : 'Normal';

    _markCommitted((cardData['name'] ?? '').toString());
    final dupIndex = _batchItems.indexWhere(
      (item) => item.cardId == cardId && item.variant == variantLabel,
    );
    if (dupIndex >= 0) {
      final addAnother = await _confirmDuplicateScan(_batchItems[dupIndex]);
      _lastSeenCommitted = DateTime.now();
      if (!addAnother) return;
    }

    final cardDetail = cardData['catalogLocal'] == true
        ? cardData
        : await _tcgClient.getCardDetail(cardId) ?? cardData;

    final rawImageUrl = cardDetail['image'] ?? cardData['image'];
    final remoteUrl = _resolveRemoteImageUrl(rawImageUrl);
    final resolvedName = (cardDetail['name'] ?? cardData['name'] ?? 'Unknown')
        .toString()
        .trim();
    final resolvedLocalId = (cardDetail['localId'] ?? cardData['localId'] ?? '')
        .toString()
        .trim();
    final setName =
        (cardDetail['set']?['name'] ??
                cardDetail['set']?['name'] ??
                cardDetail['setName'] ??
                'Special Set')
            .toString();
    final firstDex = (cardDetail['dexId'] as List?)?.firstOrNull as int?;
    final price =
        _extractPrice(cardDetail, variantLabel) ??
        _extractPrice(cardData, variantLabel);

    final normId =
        normalizeCardNumber(resolvedLocalId) ?? resolvedLocalId.toLowerCase();
    _sessionCardUids.add('${resolvedName.toLowerCase()}_$normId');

    String savedImagePath = remoteUrl ?? '';
    if (remoteUrl != null) {
      try {
        final downloaded = await _downloadOfficialImage(cardId, remoteUrl);
        if (downloaded != null && downloaded.isNotEmpty) {
          final file = File(downloaded);
          if (file.existsSync() && file.lengthSync() > 0) {
            savedImagePath = downloaded;
          }
        }
      } catch (_) {}
    }

    late final CardItem cardToSave;
    setState(() {
      final existingIndex = _batchItems.indexWhere(
        (item) => item.cardId == cardId && item.variant == variantLabel,
      );
      if (existingIndex >= 0) {
        final existing = _batchItems[existingIndex];
        _batchItems[existingIndex] = existing.copyWith(
          quantity: existing.quantity + 1,
        );
        cardToSave = _batchItems[existingIndex];
      } else {
        cardToSave = CardItem(
          cardId: cardId,
          name: resolvedName,
          setName: setName,
          collectorNumber: resolvedLocalId,
          dexId: firstDex,
          variant: variantLabel,
          localImagePath: savedImagePath,
          priceUsd: price,
          quantity: 1,
          scannedAt: DateTime.now().millisecondsSinceEpoch,
          expansionId: (cardDetail['set']?['id'] ?? '').toString(),
        );
        _batchItems.insert(0, cardToSave);
      }
      _lastRecognizedToastCard = cardToSave;
    });

    await DatabaseHelper.instance.insertOrUpdateCard(cardToSave);
    _showToastBanner();
  }

  void _showToastBanner() {
    _toastTimer?.cancel();
    setState(() {});
    _toastTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _lastRecognizedToastCard = null);
      }
    });
  }

  double? _extractPrice(Map<String, dynamic> cardData, String variant) {
    try {
      final tcgplayer = cardData['tcgplayer'];
      if (tcgplayer != null && tcgplayer['prices'] != null) {
        final prices = tcgplayer['prices'] as Map<String, dynamic>;
        for (final pMap in prices.values) {
          if (pMap is Map<String, dynamic>) {
            final lowPrice =
                pMap['low'] ?? pMap['market'] ?? pMap['mid'] ?? pMap['high'];
            if (lowPrice != null) return (lowPrice as num).toDouble();
          }
        }
      }
      final cardmarket = cardData['cardmarket'];
      if (cardmarket != null && cardmarket['prices'] != null) {
        final prices = cardmarket['prices'] as Map<String, dynamic>;
        final lowPrice =
            prices['lowPrice'] ??
            prices['averageSellPrice'] ??
            prices['trendPrice'] ??
            prices['average1'];
        if (lowPrice != null) return (lowPrice as num).toDouble();
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _downloadOfficialImage(String cardId, String imageUrl) async {
    try {
      final resolvedUrl = _resolveRemoteImageUrl(imageUrl) ?? imageUrl;
      final response = await http
          .get(Uri.parse(resolvedUrl))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        final docDir = await getApplicationDocumentsDirectory();
        final file = File('${docDir.path}/cards/$cardId.webp');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(response.bodyBytes);
        return file.path;
      }
    } catch (_) {}
    return null;
  }

  void _openBatchSessionModal() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF17171A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: Color(0xFF2A2A30), width: 2.0),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            final totalCount = _batchItems.fold<int>(
              0,
              (sum, item) => sum + item.quantity,
            );
            final totalValue = _batchItems.fold<double>(
              0.0,
              (sum, item) => sum + ((item.priceUsd ?? 0.0) * item.quantity),
            );

            return Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.8,
              ),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Current Batch Session',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: () => Navigator.pop(modalCtx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10201A),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: const Color(0xFF7CFFB2),
                        width: 1.5,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        Text(
                          'Cards: $totalCount',
                          style: const TextStyle(
                            color: Color(0xFF7CFFB2),
                            fontWeight: FontWeight.bold,
                            fontFamily: 'monospace',
                          ),
                        ),
                        Container(
                          width: 1,
                          height: 20,
                          color: const Color(0xFF7CFFB2).withValues(alpha: 0.5),
                        ),
                        Text(
                          'Est. Value: \$${totalValue.toStringAsFixed(2)}',
                          style: const TextStyle(
                            color: Color(0xFF7CFFB2),
                            fontWeight: FontWeight.bold,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  Expanded(
                    child: _batchItems.isEmpty
                        ? const Center(
                            child: Text(
                              'No cards scanned in this session yet.\nSlide cards underneath the camera!',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 14,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          )
                        : ListView.builder(
                            itemCount: _batchItems.length,
                            itemBuilder: (context, index) {
                              final item = _batchItems[index];
                              return Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0E0E10),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFF2A2A30),
                                    width: 1.5,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(6),
                                      child: SizedBox(
                                        width: 44,
                                        height: 60,
                                        child:
                                            item.localImagePath.startsWith(
                                                  '/',
                                                ) &&
                                                File(item.localImagePath)
                                                    .existsSync()
                                            ? Image.file(
                                                File(item.localImagePath),
                                                fit: BoxFit.cover,
                                              )
                                            : item.localImagePath.startsWith(
                                                'http',
                                              )
                                            ? Image.network(
                                                item.localImagePath,
                                                fit: BoxFit.cover,
                                                errorBuilder: (c, e, s) =>
                                                    const Icon(
                                                      Icons.style,
                                                      color: Colors.white54,
                                                    ),
                                              )
                                            : const Icon(
                                                Icons.style,
                                                color: Colors.white54,
                                              ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.name,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            'No. ${item.collectorNumber ?? '---'} • ${item.variant}',
                                            style: const TextStyle(
                                              color: Colors.white70,
                                              fontSize: 12,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            '\$${item.priceUsd?.toStringAsFixed(2) ?? '0.00'} each',
                                            style: const TextStyle(
                                              color: Color(0xFF7CFFB2),
                                              fontSize: 12,
                                              fontFamily: 'monospace',
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Row(
                                      children: [
                                        IconButton(
                                          icon: const Icon(
                                            Icons.remove_circle_outline,
                                            color: Colors.white54,
                                            size: 20,
                                          ),
                                          onPressed: () async {
                                            if (item.quantity > 1) {
                                              final newQty = item.quantity - 1;
                                              await DatabaseHelper.instance
                                                  .updateQuantity(
                                                    item.id!,
                                                    newQty,
                                                  );
                                              setModalState(() {
                                                _batchItems[index] = item
                                                    .copyWith(quantity: newQty);
                                              });
                                              setState(() {});
                                            } else if (item.id != null) {
                                              await DatabaseHelper.instance
                                                  .deleteCard(item.id!);
                                              setModalState(() {
                                                _batchItems.removeAt(index);
                                              });
                                              setState(() {});
                                            }
                                          },
                                        ),
                                        Text(
                                          '${item.quantity}',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.bold,
                                            fontFamily: 'monospace',
                                          ),
                                        ),
                                        IconButton(
                                          icon: const Icon(
                                            Icons.add_circle_outline,
                                            color: Color(0xFF7CFFB2),
                                            size: 20,
                                          ),
                                          onPressed: () async {
                                            final newQty = item.quantity + 1;
                                            if (item.id != null) {
                                              await DatabaseHelper.instance
                                                  .updateQuantity(
                                                    item.id!,
                                                    newQty,
                                                  );
                                              setModalState(() {
                                                _batchItems[index] = item
                                                    .copyWith(quantity: newQty);
                                              });
                                              setState(() {});
                                            }
                                          },
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  InputImage? _inputImageFromCameraImage(CameraImage image) {
    final controller = _controller;
    if (controller == null || image.planes.isEmpty) return null;
    final camera = controller.description;

    // The app is locked to portrait (see main.dart), so the device term is 0
    // and ML Kit rotation is the sensor orientation. CameraX streams are
    // already display-rotated, so do NOT compensate again here — that is
    // what scrambled OCR before.
    final rotation = InputImageRotationValue.fromRawValue(
      camera.sensorOrientation,
    );
    if (rotation == null) {
      debugPrint(
        'Unsupported sensor orientation ${camera.sensorOrientation} — skipping frame',
      );
      return null;
    }

    final size = Size(image.width.toDouble(), image.height.toDouble());

    if (!Platform.isAndroid) {
      // iOS: one BGRA8888 plane, reported faithfully.
      final format = InputImageFormatValue.fromRawValue(image.format.raw);
      if (format == null) {
        debugPrint(
          'Unsupported CameraImage format raw=${image.format.raw} — skipping frame',
        );
        return null;
      }
      return InputImage.fromBytes(
        bytes: image.planes.first.bytes,
        metadata: InputImageMetadata(
          size: size,
          rotation: rotation,
          format: format,
          bytesPerRow: image.planes.first.bytesPerRow,
        ),
      );
    }

    // Android: CameraX normally hands back ONE packed NV21 plane (raw 17,
    // bytesPerRow == width). Some devices/canary paths still deliver the raw
    // 3-plane YUV_420_888 stream — repack that to NV21 instead of dropping
    // every frame (the old code concatenated the planes and mislabeled the
    // buffer yuv_420_888, which ML Kit rejected).
    if (image.planes.length == 1) {
      return InputImage.fromBytes(
        bytes: image.planes.first.bytes,
        metadata: InputImageMetadata(
          size: size,
          rotation: rotation,
          format: InputImageFormat.nv21,
          bytesPerRow: image.planes.first.bytesPerRow,
        ),
      );
    }
    if (image.planes.length == 3) {
      final packed = FrameConverter.yuv420ToNv21(
        y: image.planes[0].bytes,
        yStride: image.planes[0].bytesPerRow,
        u: image.planes[1].bytes,
        uStride: image.planes[1].bytesPerRow,
        uPixelStride: image.planes[1].bytesPerPixel ?? 1,
        v: image.planes[2].bytes,
        vStride: image.planes[2].bytesPerRow,
        vPixelStride: image.planes[2].bytesPerPixel ?? 1,
        width: image.width,
        height: image.height,
      );
      if (packed == null) {
        debugPrint('YUV_420_888 frame too short to repack — skipping frame');
        return null;
      }
      return InputImage.fromBytes(
        bytes: packed,
        metadata: InputImageMetadata(
          size: size,
          rotation: rotation,
          format: InputImageFormat.nv21,
          bytesPerRow: image.width,
        ),
      );
    }
    debugPrint(
      'Android frame has ${image.planes.length} planes (expected 1 NV21 or 3 YUV) — skipping frame',
    );
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (_permissionDenied) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.camera_alt_outlined,
                  color: Colors.white54,
                  size: 64,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Camera Permission Required',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Cardex needs camera access to scan and identify Pokémon cards.',
                  style: TextStyle(color: Colors.white54, fontSize: 14),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFEAB308),
                    foregroundColor: Colors.black,
                  ),
                  onPressed: _initCamera,
                  child: const Text('Grant Permission'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_cameraError != null) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.camera_alt_outlined,
                  color: Colors.white54,
                  size: 64,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Camera Unavailable',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  _cameraError!,
                  style: const TextStyle(color: Colors.white54, fontSize: 14),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFEAB308),
                    foregroundColor: Colors.black,
                  ),
                  onPressed: _initCamera,
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (!_isInitialized || _controller == null) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: CircularProgressIndicator(color: Color(0xFFEAB308)),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Full-frame Camera Preview with Tap-to-Focus & Pinch-to-Zoom
          _buildCameraView(),

          if (_currentZoomLevel > 1.01)
            Positioned(
              bottom: 120,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${_currentZoomLevel.toStringAsFixed(1)}x',
                    style: const TextStyle(
                      color: Color(0xFFEAB308),
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
            ),

          // Green flash border on successful scan lock
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              border: Border.all(
                color: _isBorderGreen
                    ? const Color(0xFF7CFFB2)
                    : Colors.transparent,
                width: 4.0,
              ),
            ),
          ),

          // Top Bar Controls
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white24, width: 1.5),
                    ),
                    child: IconButton(
                      icon: Icon(
                        _isTorchOn ? Icons.flash_on : Icons.flash_off,
                        color: _isTorchOn
                            ? const Color(0xFFEAB308)
                            : Colors.white,
                        size: 20,
                      ),
                      onPressed: _toggleTorch,
                    ),
                  ),
                  if (_lastLatencyMetrics != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Text(
                        '⚡ ${_lastLatencyMetrics!.totalMs}ms (${_lastLatencyMetrics!.sharpnessCheckMs}s|${_lastLatencyMetrics!.ocrMs}o)',
                        style: const TextStyle(
                          color: Color(0xFF7CFFB2),
                          fontSize: 10,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white24, width: 1.5),
                    ),
                    child: IconButton(
                      icon: const Icon(
                        Icons.flip_camera_ios,
                        color: Colors.white,
                        size: 20,
                      ),
                      onPressed: _switchCamera,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Live detected name/number, or "No match"
          Positioned(
            top: 80,
            left: 0,
            right: 0,
            child: Center(
              child: ValueListenableBuilder<String?>(
                valueListenable: _hint,
                builder: (_, v, unused) => v == null
                    ? const SizedBox.shrink()
                    : Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 340),
                          child: Text(
                            v,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ),

          // Toast Banner for Last Recognized Card
          if (_lastRecognizedToastCard != null)
            Positioned(
              top: 90,
              left: 20,
              right: 20,
              child: AnimatedOpacity(
                opacity: _lastRecognizedToastCard != null ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 300),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10201A),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: const Color(0xFF7CFFB2),
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.5),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 40,
                          height: 55,
                          child:
                              _lastRecognizedToastCard!.localImagePath
                                      .startsWith('/') &&
                                  File(_lastRecognizedToastCard!.localImagePath)
                                      .existsSync()
                              ? Image.file(
                                  File(
                                    _lastRecognizedToastCard!.localImagePath,
                                  ),
                                  fit: BoxFit.cover,
                                )
                              : Image.network(
                                  _lastRecognizedToastCard!.localImagePath,
                                  fit: BoxFit.cover,
                                  errorBuilder: (c, e, s) => const Icon(
                                    Icons.style,
                                    color: Colors.white54,
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '✓ Scanned & Added!',
                              style: TextStyle(
                                color: Color(0xFF7CFFB2),
                                fontWeight: FontWeight.bold,
                                fontSize: 11,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _lastRecognizedToastCard!.name,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '\$${_lastRecognizedToastCard!.priceUsd?.toStringAsFixed(2) ?? '0.00'} • Qty: ${_lastRecognizedToastCard!.quantity}',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Live scan state: visible while frames are being evaluated, so a stall is obvious.
          Positioned(
            bottom: 118,
            left: 0,
            right: 0,
            child: Center(
              child: ValueListenableBuilder<String?>(
                valueListenable: _hint,
                builder: (_, v, _) =>
                    v != null &&
                        v.startsWith('Scanning') &&
                        _lastRecognizedToastCard == null
                    ? const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFFEAB308),
                            ),
                          ),
                          SizedBox(width: 8),
                          Text(
                            'Scanning…',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),

          // Manual capture fallback: same pipeline, single frame, no stability wait.
          Positioned(
            bottom: 112,
            right: 20,
            child: GestureDetector(
              onTap: _captureStill,
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFFEAB308),
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: const Icon(
                  Icons.camera_alt,
                  color: Colors.black,
                  size: 26,
                ),
              ),
            ),
          ),

          // Bottom Batch Session Bar
          Positioned(
            bottom: 30,
            left: 20,
            right: 20,
            child: GestureDetector(
              onTap: _openBatchSessionModal,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF1C1C1E).withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: const Color(0xFFEAB308),
                    width: 1.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.6),
                      blurRadius: 12,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: const Color(0xFFEAB308),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Center(
                            child: Text(
                              '${_batchItems.fold<int>(0, (sum, i) => sum + i.quantity)}',
                              style: const TextStyle(
                                color: Colors.black,
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Batch Session',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                            Text(
                              'Tap to review scanned cards',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const Icon(Icons.chevron_right, color: Color(0xFFEAB308)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SearchHit {
  final List<dynamic> results;
  final String name;
  final bool broad;
  const _SearchHit(this.results, this.name, {this.broad = false});
}
