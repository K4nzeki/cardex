// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'art_cropper.dart';
import 'art_descriptor.dart';
import 'card_detector.dart';
import 'card_rectifier.dart';
import 'scanner_config.dart';
import 'scanner_frame_transform.dart';

/// Live-detection worker (JOB 9.3): runs detection off the UI thread
/// in a long-lived isolate. The screen sends Y-plane frames via
/// [TransferableTypedData] and drops frames while busy (never queues).
///
/// The heavy OpenCV work lives in `card_detector.dart` /
/// `card_rectifier.dart`; this isolate entry just forwards frames.
/// Because `opencv_dart` uses FFI, it is available in worker isolates
/// on Android. If the native lib fails to load in the isolate, the
/// screen falls back to main-isolate detection (same code).
class ScannerWorker {
  ScannerWorker._(this._port, this._responses, this._sub, this._errSub);

  final SendPort _port;
  final ReceivePort _responses;
  final StreamSubscription<dynamic> _sub;
  final StreamSubscription<dynamic> _errSub;
  bool _busy = false;
  bool _dead = false;
  Timer? _watchdog;
  void Function(Map<String, Object?> result)? _handler;
  final Map<int, Completer<Map<String, Object?>>> _pendingRequests = {};
  int _nextRequestId = 0;

  bool get busy => _busy;
  bool get isDead => _dead;

  /// Decodes and processes one still photo in a short-lived worker
  /// isolate. Only sendable image bytes, descriptor bytes, and metrics
  /// cross the isolate boundary; native Mats remain local to the worker.
  static Future<Map<String, Object?>> processStill(
    Uint8List jpegBytes, {
    bool includeDebugStill = false,
  }) {
    final transferable = TransferableTypedData.fromList([jpegBytes]);
    return Isolate.run(() => _processStill(transferable, includeDebugStill));
  }

  /// Computes the upside-down descriptor only when the upright match
  /// is not decisive. The original, full-resolution still is never
  /// decoded again.
  static Future<List<Map<String, Uint8List>?>> processArt180(
    Uint8List matchJpeg,
  ) {
    final transferable = TransferableTypedData.fromList([matchJpeg]);
    return Isolate.run(() {
      final bytes = transferable.materialize().asUint8List();
      final art = cv.imdecode(bytes, cv.IMREAD_COLOR);
      if (art.isEmpty) {
        art.dispose();
        throw StateError('failed to decode matching warp for 180° search');
      }
      final rotated = CardRectifier.rotate180(art);
      try {
        return _descriptorsFor(rotated);
      } finally {
        rotated.dispose();
        art.dispose();
      }
    });
  }

  /// Uses the worker's cached decoded still. The full-resolution image
  /// is decoded once; this second orientation only rotates the small
  /// matching warp retained by the worker.
  Future<List<Map<String, Uint8List>?>> processArt180Cached() async {
    final response = await _request({'op': 'art180'});
    return _descriptorMaps(response['descriptors']);
  }

  /// Creates the legacy whole-card warp only if the art matcher needs
  /// its OCR/fingerprint fallback.
  Future<Uint8List> processLegacyWarpCached() async {
    final response = await _request({'op': 'legacyWarp'});
    final jpeg = response['jpeg'];
    if (jpeg is! Uint8List) {
      throw StateError('still worker returned no legacy warp');
    }
    return jpeg;
  }

  /// Lazily creates OCR strips from the cached full-resolution still.
  /// This work is requested only after the art match is ambiguous.
  Future<Map<String, Uint8List>> processOcrStrips({
    required bool upsideDown,
  }) async {
    final response = await _request({
      'op': 'ocrStrips',
      'upsideDown': upsideDown,
    });
    final strips = response['strips'];
    if (strips is! Map) {
      throw StateError('still worker returned no OCR strips');
    }
    return strips.cast<String, Uint8List>();
  }

  /// Fallback for environments where the long-lived scanner worker
  /// could not start. It uses the already-produced display warp.
  static Future<Map<String, Uint8List>> prepareOcrStrips(
    Uint8List displayJpeg, {
    required bool upsideDown,
  }) {
    final transferable = TransferableTypedData.fromList([displayJpeg]);
    return Isolate.run(() {
      final bytes = transferable.materialize().asUint8List();
      final display = cv.imdecode(bytes, cv.IMREAD_COLOR);
      if (display.isEmpty) {
        display.dispose();
        throw StateError('failed to decode display warp for OCR');
      }
      cv.Mat? rotated;
      try {
        final image = upsideDown
            ? (rotated = CardRectifier.rotate180(display))
            : display;
        return _encodeOcrStrips(image);
      } finally {
        rotated?.dispose();
        display.dispose();
      }
    });
  }

  Future<void> releaseStill() async {
    if (_dead) return;
    await _request({'op': 'releaseStill'});
  }

  Future<Map<String, Object?>> processStillPhoto(
    Uint8List jpegBytes, {
    bool includeDebugStill = false,
    bool includeDescriptors = true,
  }) {
    final transferable = TransferableTypedData.fromList([jpegBytes]);
    return _request({
      'op': 'still',
      'jpeg': transferable,
      'includeDebugStill': includeDebugStill,
      'includeDescriptors': includeDescriptors,
    });
  }

  Future<Map<String, Object?>> _request(Map<String, Object?> message) {
    if (_dead) {
      return Future.error(StateError('scanner worker isolate is unavailable'));
    }
    final requestId = _nextRequestId++;
    final completer = Completer<Map<String, Object?>>();
    _pendingRequests[requestId] = completer;
    _busy = true;
    _port.send({
      ...message,
      'requestId': requestId,
      'reply': _responses.sendPort,
    });
    _watchdog?.cancel();
    _watchdog = Timer(
      Duration(seconds: ScannerConfig.kStillWorkerTimeoutSeconds),
      () {
        final pending = _pendingRequests.remove(requestId);
        if (pending != null && !pending.isCompleted) {
          pending.completeError(
            TimeoutException('scanner still worker timed out'),
          );
        }
        _busy = _pendingRequests.isNotEmpty;
      },
    );
    return completer.future;
  }

  static List<Map<String, Uint8List>?> _descriptorMaps(Object? raw) {
    if (raw is! List) {
      throw StateError('still worker returned no descriptors');
    }
    return [
      for (final entry in raw)
        if (entry == null)
          null
        else if (entry is Map)
          entry.cast<String, Uint8List>()
        else
          throw StateError('still worker returned an invalid descriptor'),
    ];
  }

  static Map<String, Object?> _processStill(
    TransferableTypedData transferable,
    bool includeDebugStill, {
    bool includeDescriptors = true,
    void Function(cv.Mat still, List<cv.Point> quad, cv.Mat art)? onPrepared,
  }) {
    final timings = <String, int>{};
    final total = Stopwatch()..start();
    var stage = Stopwatch()..start();
    final encoded = transferable.materialize().asUint8List();
    final still = cv.imdecode(encoded, cv.IMREAD_COLOR);
    timings['decode'] = stage.elapsedMilliseconds;
    if (still.isEmpty) {
      still.dispose();
      timings['total'] = total.elapsedMilliseconds;
      return {
        'detected': false,
        'reason': 'still image decode failed',
        'timings': timings,
      };
    }

    cv.Mat? gray;
    cv.Mat? analysis;
    cv.Mat? art;
    cv.Mat? display;
    List<cv.Point>? quad;
    var preserveSource = false;
    try {
      stage = Stopwatch()..start();
      gray = cv.cvtColor(still, cv.COLOR_BGR2GRAY);
      final analysisWidth = still.width < ScannerConfig.kLiveAnalysisWidth
          ? still.width
          : ScannerConfig.kLiveAnalysisWidth;
      final analysisHeight = (still.height * analysisWidth / still.width)
          .round()
          .clamp(1, 1 << 20);
      analysis = cv.resize(gray, (
        analysisWidth,
        analysisHeight,
      ), interpolation: cv.INTER_AREA);
      final yBytes = CardRectifier.matToUint8List(analysis);
      final detection = CardDetector.detectCard(
        yBytes,
        analysis.width,
        analysis.height,
        analysis.width,
      );
      timings['detect'] = stage.elapsedMilliseconds;
      if (detection == null) {
        return {
          'detected': false,
          'reason':
              CardDetector.lastDiagnostics?.toString() ?? 'no card outline',
          'timings': timings,
        };
      }

      final detectionData = <String, Object?>{
        'quad': [
          for (final p in detection.quad) [p.x, p.y],
        ],
        'gateSharpness': detection.gateSharpness,
        'gateExposure': detection.gateExposure,
        'gateGlare': detection.gateGlare,
        'gateSize': detection.gateSize,
        'gateInFrame': detection.gateInFrame,
        'gateShape': detection.gateShape,
        'sharpness': detection.sharpness,
        'meanLuma': detection.meanLuma,
        'glareFrac': detection.glareFrac,
        'areaFrac': detection.areaFrac,
        'detectMs': detection.detectMs,
        'minMarginX': detection.minMarginX,
        'minMarginY': detection.minMarginY,
        'passesGates': detection.passesGates,
      };
      if (!detection.passesGates) {
        return {
          'detected': true,
          'detection': detectionData,
          'timings': timings,
        };
      }

      stage = Stopwatch()..start();
      quad = [
        for (final p in detection.quad)
          cv.Point((p.x * still.width).round(), (p.y * still.height).round()),
      ];
      final pair = CardRectifier.rectifyPair(
        still,
        quad,
        padding: ScannerConfig.kFullCardMargin,
      );
      art = pair.$1;
      display = pair.$2;
      timings['warp'] = stage.elapsedMilliseconds;

      stage = Stopwatch()..start();
      final descriptors0 = includeDescriptors ? _descriptorsFor(art) : null;
      timings['descriptor'] = stage.elapsedMilliseconds;
      if (onPrepared != null) {
        onPrepared(still, quad, art);
        preserveSource = true;
      }

      final (artEncoded, artJpeg) = cv.imencode('.jpg', art);
      final (displayEncoded, displayJpeg) = cv.imencode('.jpg', display);
      if (!artEncoded || !displayEncoded) {
        throw StateError('failed to encode still rectification');
      }
      final result = <String, Object?>{
        'detected': true,
        'detection': detectionData,
        'matchJpeg': Uint8List.fromList(artJpeg),
        'displayJpeg': Uint8List.fromList(displayJpeg),
        'timings': timings,
      };
      if (descriptors0 != null) result['descriptors0'] = descriptors0;
      if (includeDebugStill) {
        final debugWidth = still.width > ScannerConfig.kDebugStillPreviewWidth
            ? ScannerConfig.kDebugStillPreviewWidth
            : still.width;
        final debugHeight = (still.height * debugWidth / still.width)
            .round()
            .clamp(1, 1 << 20);
        final debugStill = cv.resize(still, (
          debugWidth,
          debugHeight,
        ), interpolation: cv.INTER_AREA);
        try {
          final (encodedSuccessfully, debugJpeg) = cv.imencode(
            '.jpg',
            debugStill,
          );
          if (!encodedSuccessfully) {
            throw StateError('failed to encode debug preview');
          }
          result['debugStillJpeg'] = Uint8List.fromList(debugJpeg);
        } finally {
          debugStill.dispose();
        }
      }
      return result;
    } finally {
      timings['total'] = total.elapsedMilliseconds;
      for (final point in quad ?? const <cv.Point>[]) {
        if (!preserveSource) point.dispose();
      }
      display?.dispose();
      if (!preserveSource) art?.dispose();
      analysis?.dispose();
      gray?.dispose();
      if (!preserveSource) still.dispose();
    }
  }

  static List<Map<String, Uint8List>?> _descriptorsFor(cv.Mat rectified) {
    return [
      for (final layout in ArtLayout.values)
        _descriptorMapOrNull(rectified, layout),
    ];
  }

  static Map<String, Uint8List>? _descriptorMapOrNull(
    cv.Mat rectified,
    ArtLayout layout,
  ) {
    try {
      return _descriptorMap(rectified, layout);
    } on ArtDescriptorUnavailable {
      return null;
    }
  }

  static Map<String, Uint8List> _descriptorMap(
    cv.Mat rectified,
    ArtLayout layout,
  ) {
    final crop = ArtCropper.cropArt(rectified, layout);
    try {
      final descriptor = ArtDescriptor.fromCrop(crop);
      return {
        'phash': descriptor.phash,
        'dhash': descriptor.dhash,
        'color': descriptor.color,
      };
    } finally {
      crop.dispose();
    }
  }

  /// Single subscription for the worker's lifetime; results are
  /// dispatched to the currently registered [submitFrame] handler.
  /// The error port is listened to so a dead isolate (e.g. OpenCV
  /// FFI load failure) is logged instead of wedging `_busy` forever.
  static Future<ScannerWorker?> spawn() async {
    final responses = ReceivePort();
    final errors = ReceivePort();
    try {
      print('[CardexScan] worker: spawning isolate...');
      await Isolate.spawn(_entry, [
        responses.sendPort,
      ], onError: errors.sendPort);
      // NOTE: awaiting `responses.first` subscribes to the port's
      // stream, making a later `.listen()` throw "Stream has already
      // been listened to" (the original bug: worker always NULL).
      // Use a Completer fed by the one permanent subscription.
      late ScannerWorker worker;
      final ready = Completer<SendPort>();
      final errSub = errors.listen((msg) {
        print('[CardexScan] worker ERROR (isolate died?): $msg');
        worker._dead = true;
        worker._busy = false;
        worker._watchdog?.cancel();
        for (final completer in worker._pendingRequests.values) {
          if (!completer.isCompleted) {
            completer.completeError(
              StateError('scanner worker isolate died: $msg'),
            );
          }
        }
        worker._pendingRequests.clear();
        if (!ready.isCompleted) {
          ready.completeError(StateError('worker isolate died: $msg'));
        }
      });
      final sub = responses.listen((msg) {
        if (!ready.isCompleted && msg is SendPort) {
          ready.complete(msg);
          return;
        }
        if (msg is Map<String, Object?>) {
          final requestId = msg['requestId'];
          if (requestId is int) {
            worker._watchdog?.cancel();
            final completer = worker._pendingRequests.remove(requestId);
            worker._busy = worker._pendingRequests.isNotEmpty;
            if (completer != null && !completer.isCompleted) {
              if (msg['error'] != null) {
                completer.completeError(StateError(msg['error'].toString()));
              } else {
                completer.complete(msg);
              }
            }
            return;
          }
          if (worker._pendingRequests.isEmpty) {
            worker._watchdog?.cancel();
            worker._busy = false;
          } else {
            worker._busy = true;
          }
          final h = worker._handler;
          if (msg['error'] != null) {
            print('[CardexScan] worker frame error: ${msg['error']}');
          }
          h?.call(msg);
        }
      }, onDone: () => worker._busy = false);
      final port = await ready.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () =>
            throw TimeoutException('worker isolate did not respond'),
      );
      print('[CardexScan] worker: isolate ready');
      worker = ScannerWorker._(port, responses, sub, errSub);
      return worker;
    } catch (e) {
      print('[CardexScan] worker spawn FAILED: $e');
      responses.close();
      errors.close();
      return null;
    }
  }

  /// Fire-and-forget frame submission. Returns false (frame dropped)
  /// when the worker is busy. [onResult] fires on the main isolate
  /// with the observation payload map (quad pixels + gate values).
  bool submitFrame({
    required TransferableTypedData yPlane,
    required int width,
    required int height,
    required int rowStride,
    required int rotationDegrees,
    required void Function(Map<String, Object?> result) onResult,
  }) {
    if (_busy || _dead) return false;
    _busy = true;
    _handler = onResult;
    _port.send({
      'y': yPlane,
      'w': width,
      'h': height,
      'stride': rowStride,
      'rotation': rotationDegrees,
      'reply': _responses.sendPort,
    });
    // Watchdog: if no reply in 2s the worker is wedged/dead; clear
    // busy so later frames are attempted (and logged) instead of
    // dropping silently forever.
    _watchdog?.cancel();
    _watchdog = Timer(const Duration(seconds: 2), () {
      if (_busy) {
        print(
          '[CardexScan] worker WATCHDOG: no result in 2s, clearing busy (dead=$_dead)',
        );
        _busy = false;
      }
    });
    return true;
  }

  void dispose() {
    _handler = null;
    _watchdog?.cancel();
    _dead = true;
    for (final completer in _pendingRequests.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('scanner worker was disposed'));
      }
    }
    _pendingRequests.clear();
    _sub.cancel();
    _errSub.cancel();
    _responses.close();
    // Isolate exits when its receive port closes; the entry port is
    // the only listener, so sending null requests shutdown.
    try {
      _port.send(null);
    } catch (_) {}
  }

  static void _entry(List<Object?> args) {
    final mainPort = args.first as SendPort;
    final inbox = ReceivePort();
    cv.Mat? cachedStill;
    cv.Mat? cachedArt;
    List<cv.Point>? cachedQuad;

    void releaseCachedStill() {
      cachedStill?.dispose();
      cachedStill = null;
      cachedArt?.dispose();
      cachedArt = null;
      for (final point in cachedQuad ?? const <cv.Point>[]) {
        point.dispose();
      }
      cachedQuad = null;
    }

    mainPort.send(inbox.sendPort);
    inbox.listen((msg) {
      if (msg == null) {
        releaseCachedStill();
        Isolate.exit();
      }
      if (msg is! Map) return;
      final reply = msg['reply'] as SendPort;
      final operation = msg['op'];
      if (operation != null) {
        final requestId = msg['requestId'];
        try {
          switch (operation) {
            case 'still':
              releaseCachedStill();
              final result = _processStill(
                msg['jpeg'] as TransferableTypedData,
                msg['includeDebugStill'] as bool? ?? false,
                includeDescriptors: msg['includeDescriptors'] as bool? ?? true,
                onPrepared: (still, quad, art) {
                  cachedStill = still;
                  cachedQuad = quad;
                  cachedArt = art;
                },
              );
              reply.send({...result, 'requestId': requestId});
            case 'art180':
              final art = cachedArt;
              if (art == null) {
                throw StateError('no decoded still is available');
              }
              final rotated = CardRectifier.rotate180(art);
              try {
                reply.send({
                  'requestId': requestId,
                  'descriptors': _descriptorsFor(rotated),
                });
              } finally {
                rotated.dispose();
              }
            case 'legacyWarp':
              final still = cachedStill;
              final quad = cachedQuad;
              if (still == null || quad == null) {
                throw StateError('no decoded still is available for fallback');
              }
              final legacy = CardRectifier.rectify(still, quad);
              try {
                final (encodedSuccessfully, jpeg) = cv.imencode('.jpg', legacy);
                if (!encodedSuccessfully) {
                  throw StateError('failed to encode legacy warp');
                }
                reply.send({
                  'requestId': requestId,
                  'jpeg': Uint8List.fromList(jpeg),
                });
              } finally {
                legacy.dispose();
              }
            case 'ocrStrips':
              final still = cachedStill;
              final quad = cachedQuad;
              if (still == null || quad == null) {
                throw StateError('no decoded still is available for OCR');
              }
              final rectified = CardRectifier.rectify(
                still,
                quad,
                outWidth: ScannerConfig.kOcrWarpWidth,
                margin: ScannerConfig.kFullCardMargin,
              );
              cv.Mat? oriented;
              try {
                final image = msg['upsideDown'] == true
                    ? (oriented = CardRectifier.rotate180(rectified))
                    : rectified;
                reply.send({
                  'requestId': requestId,
                  'strips': _encodeOcrStrips(image),
                });
              } finally {
                oriented?.dispose();
                rectified.dispose();
              }
            case 'releaseStill':
              releaseCachedStill();
              reply.send({'requestId': requestId});
            default:
              throw StateError('unknown scanner worker operation: $operation');
          }
        } catch (error) {
          reply.send({'requestId': requestId, 'error': error.toString()});
        }
        return;
      }
      final y = (msg['y'] as TransferableTypedData).materialize().asUint8List();
      final w = msg['w'] as int;
      final h = msg['h'] as int;
      final stride = msg['stride'] as int;
      final rotation = msg['rotation'] as int? ?? 0;
      try {
        // Lazy import keeps isolate startup cheap and isolates the
        // FFI load to first frame.
        final frame = ScannerFrameTransform.rotateYPlane(
          bytes: y,
          width: w,
          height: h,
          rowStride: stride,
          rotationDegrees: rotation,
        );
        final result = _detectInIsolate(
          frame.bytes,
          frame.width,
          frame.height,
          frame.width,
        );
        reply.send({
          ...result,
          'sourceW': w,
          'sourceH': h,
          'rotation': rotation,
        });
      } catch (e) {
        reply.send({'error': e.toString()});
      }
    });
  }

  static Map<String, Uint8List> _encodeOcrStrips(cv.Mat rectified) {
    Uint8List encodeStrip(double topFraction, double heightFraction) {
      final y0 = (rectified.height * topFraction).floor();
      final y1 = (rectified.height * (topFraction + heightFraction))
          .floor()
          .clamp(y0 + 1, rectified.height);
      final strip = cv.Mat.fromMat(
        rectified,
        roi: cv.Rect(0, y0, rectified.width, y1 - y0),
      );
      final scaledWidth = rectified.width * ScannerConfig.kOcrStripUpscale;
      final targetWidth = scaledWidth > ScannerConfig.kOcrStripMinWidth
          ? scaledWidth
          : ScannerConfig.kOcrStripMinWidth;
      final scaledHeight = (y1 - y0) * ScannerConfig.kOcrStripUpscale;
      final targetHeight = scaledHeight > ScannerConfig.kOcrStripMinHeight
          ? scaledHeight
          : ScannerConfig.kOcrStripMinHeight;
      final upscaled = cv.resize(strip, (
        targetWidth,
        targetHeight,
      ), interpolation: cv.INTER_LINEAR);
      strip.dispose();
      try {
        final (encodedSuccessfully, encoded) = cv.imencode('.jpg', upscaled);
        if (!encodedSuccessfully) {
          throw StateError('failed to encode OCR strip');
        }
        return Uint8List.fromList(encoded);
      } finally {
        upscaled.dispose();
      }
    }

    return {
      'bottom': encodeStrip(
        ScannerConfig.kOcrNumberStripTop,
        ScannerConfig.kOcrNumberStripHeight,
      ),
      'top': encodeStrip(
        ScannerConfig.kOcrNameStripTop,
        ScannerConfig.kOcrNameStripHeight,
      ),
    };
  }

  static Map<String, Object?> _detectInIsolate(
    Uint8List y,
    int w,
    int h,
    int stride,
  ) {
    final r = CardDetector.detectCard(y, w, h, stride);
    if (r == null) {
      return {
        'found': false,
        'diag': CardDetector.lastDiagnostics?.toString() ?? 'n/a',
        'w': w,
        'h': h,
      };
    }
    return {
      'found': true,
      'w': w,
      'h': h,
      'quad': [
        for (final p in r.quad) [p.x, p.y],
      ],
      'passes': r.passesGates,
      'gateSharpness': r.gateSharpness,
      'gateExposure': r.gateExposure,
      'gateGlare': r.gateGlare,
      'gateSize': r.gateSize,
      'gateInFrame': r.gateInFrame,
      'gateShape': r.gateShape,
      'sharpness': r.sharpness,
      'meanLuma': r.meanLuma,
      'glareFrac': r.glareFrac,
      'areaFrac': r.areaFrac,
      'detectMs': r.detectMs,
      'minMarginX': r.minMarginX,
      'minMarginY': r.minMarginY,
    };
  }
}
