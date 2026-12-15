// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'card_detector.dart';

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

  bool get busy => _busy;
  bool get isDead => _dead;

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
        if (!ready.isCompleted) {
          ready.completeError(StateError('worker isolate died: $msg'));
        }
      });
      final sub = responses.listen((msg) {
        if (!ready.isCompleted && msg is SendPort) {
          ready.complete(msg);
          return;
        }
        worker._watchdog?.cancel();
        worker._busy = false;
        final h = worker._handler;
        if (msg is Map<String, Object?>) {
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
    mainPort.send(inbox.sendPort);
    inbox.listen((msg) {
      if (msg == null) {
        Isolate.exit();
      }
      if (msg is! Map) return;
      final reply = msg['reply'] as SendPort;
      final y = (msg['y'] as TransferableTypedData).materialize().asUint8List();
      final w = msg['w'] as int;
      final h = msg['h'] as int;
      final stride = msg['stride'] as int;
      try {
        // Lazy import keeps isolate startup cheap and isolates the
        // FFI load to first frame.
        final result = _detectInIsolate(y, w, h, stride);
        reply.send(result);
      } catch (e) {
        reply.send({'error': e.toString()});
      }
    });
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
