// ignore_for_file: avoid_print
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cardex/scanner/card_detector.dart';
import 'package:cardex/scanner/card_rectifier.dart';
import 'package:cardex/scanner/scanner_frame_transform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('synthetic card scene: quad found with corner error < 2%', () {
    final scene = _makeScene(withCard: true);
    final (yBytes, w, h, stride, truth) = scene;
    final result = CardDetector.detectCard(yBytes, w, h, stride);
    expect(result, isNotNull, reason: 'card quad must be detected');
    final r = result!;
    // Match ordered corners (detector orders TL/TR/BR/BL).
    var maxErr = 0.0;
    for (var i = 0; i < 4; i++) {
      final dx = (r.quad[i].x - truth[i].x).abs();
      final dy = (r.quad[i].y - truth[i].y).abs();
      maxErr = math.max(maxErr, math.max(dx, dy));
    }
    print(
      'corner max err (frac): $maxErr, detectMs=${r.detectMs}, '
      'passes=${r.passesGates} sharp=${r.sharpness.toStringAsFixed(1)} '
      'luma=${r.meanLuma.toStringAsFixed(1)} glare=${r.glareFrac}',
    );
    expect(maxErr, lessThan(0.02));
  });

  test('outer card quad wins over an inner printed frame', () {
    final (yBytes, w, h, stride, truth) = _makeScene(
      withCard: true,
      withInnerFrame: true,
    );
    final result = CardDetector.detectCard(yBytes, w, h, stride);

    expect(result, isNotNull);
    final detected = result!.quad;
    var maxErr = 0.0;
    for (var i = 0; i < 4; i++) {
      maxErr = math.max(
        maxErr,
        math.max(
          (detected[i].x - truth[i].x).abs(),
          (detected[i].y - truth[i].y).abs(),
        ),
      );
    }
    expect(maxErr, lessThan(0.02));
  });

  test('broken outer edge does not promote an inner printed frame to a card', () {
    final (yBytes, w, h, stride, truth) = _makeScene(
      withCard: true,
      withInnerFrame: true,
      breakTopEdge: true,
    );
    final result = CardDetector.detectCard(yBytes, w, h, stride);

    if (result != null) {
      expect(result.areaFrac, greaterThan(0.24));
      var maxErr = 0.0;
      for (var i = 0; i < 4; i++) {
        maxErr = math.max(
          maxErr,
          math.max(
            (result.quad[i].x - truth[i].x).abs(),
            (result.quad[i].y - truth[i].y).abs(),
          ),
        );
      }
      expect(maxErr, lessThan(0.10));
    }
  });

  test(
    'sideways card remains detectable after display-orientation rotation',
    () {
      final (yBytes, w, h, stride, _) = _makeScene(withCard: true);
      final rotated = ScannerFrameTransform.rotateYPlane(
        bytes: yBytes,
        width: w,
        height: h,
        rowStride: stride,
        rotationDegrees: 90,
      );
      final result = CardDetector.detectCard(
        rotated.bytes,
        rotated.width,
        rotated.height,
        rotated.width,
      );

      expect(result, isNotNull);
      expect(result!.gateShape, isTrue);
      expect(result.areaFrac, greaterThan(0.2));
    },
  );

  test('decoy rectangles are rejected (phone 16:9 + square)', () {
    for (final (name, wFrac, hFrac) in [
      ('phone 16:9', 0.85, 0.48),
      // Square in PIXELS (144x144 in a 320x240 frame): long/short = 1.0.
      ('square px', 0.45, 0.60),
    ]) {
      final scene = _makeDecoyScene(wFrac: wFrac, hFrac: hFrac);
      final (yBytes, w, h, stride) = scene;
      final result = CardDetector.detectCard(yBytes, w, h, stride);
      // Detection may find a quad structurally, but shape gate must fail.
      if (result != null) {
        expect(
          result.gateShape,
          isFalse,
          reason: '$name decoy must fail shape gate',
        );
        expect(result.passesGates, isFalse);
      }
      print(
        'decoy $name: result=${result == null ? "null" : "shapeOk=${result.gateShape}"}',
      );
    }
  });

  test('empty/noise scene yields no detection', () {
    final rng = math.Random(7);
    const w = 320, h = 240;
    final y = Uint8List.fromList(
      List.generate(w * h, (_) => 100 + rng.nextInt(60)),
    );
    final result = CardDetector.detectCard(y, w, h, w);
    expect(result, isNull);
  });

  test('rectify produces portrait 252x352-ish output', () {
    final scene = _makeScene(withCard: true);
    final (yBytes, w, h, stride, truth) = scene;
    final gray = _matFromScene(yBytes, w, h, stride);
    // BGR from gray for rectifier input parity.
    final bgr = cv.cvtColor(gray, cv.COLOR_GRAY2BGR);
    final q = [
      cv.Point((truth[0].x * w).round(), (truth[0].y * h).round()),
      cv.Point((truth[1].x * w).round(), (truth[1].y * h).round()),
      cv.Point((truth[2].x * w).round(), (truth[2].y * h).round()),
      cv.Point((truth[3].x * w).round(), (truth[3].y * h).round()),
    ];
    final warped = CardRectifier.rectify(bgr, q);
    expect(warped.width, 252);
    expect(warped.height, (252 * 1.397).round());
    warped.dispose();
    bgr.dispose();
    gray.dispose();
  });
}

typedef _Scene = (Uint8List y, int w, int h, int stride, List<_Pt> truth);
typedef _Pt = ({double x, double y});

cv.Mat _matFromScene(Uint8List y, int w, int h, int stride) {
  final tight = Uint8List(w * h);
  for (var r = 0; r < h; r++) {
    tight.setRange(r * w, r * w + w, y, r * stride);
  }
  final data = tight.map((b) => b).toList();
  return cv.Mat.fromList(h, w, cv.MatType.CV_8UC1, data);
}

/// Builds a 320x240 Y-plane scene: noisy dark background + a bright
/// card-shaped rectangle (portrait-ish, slight perspective) when
/// [withCard], else just background.
_Scene _makeScene({
  required bool withCard,
  bool withInnerFrame = false,
  bool breakTopEdge = false,
}) {
  const w = 320, h = 240;
  final rng = math.Random(99);
  final pixels = List<int>.generate(w * h, (_) => 70 + rng.nextInt(30));
  // 63x88mm card in a 320x240 frame: width span ~0.44, height ~0.80
  // with mild perspective -> long/short ~= 1.40 (inside 1.30-1.50).
  final truth = <_Pt>[
    (x: 0.30, y: 0.10),
    (x: 0.72, y: 0.15),
    (x: 0.69, y: 0.90),
    (x: 0.26, y: 0.85),
  ];
  if (withCard) {
    // True point-in-polygon fill (scanline edge interpolation clipped
    // the slanted corners and disagreed with the declared truth).
    final px = [for (final p in truth) (x: p.x * w, y: p.y * h)];
    bool inside(double x, double y) {
      var c = false;
      for (var i = 0, j = 3; i < 4; j = i++) {
        final xi = px[i].x, yi = px[i].y;
        final xj = px[j].x, yj = px[j].y;
        final intersect =
            ((yi > y) != (yj > y)) &&
            (x < (xj - xi) * (y - yi) / (yj - yi) + xi);
        if (intersect) c = !c;
      }
      return c;
    }

    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (!inside(x + 0.5, y + 0.5)) continue;
        final inArt =
            x > w * 0.38 && x < w * 0.56 && y > h * 0.30 && y < h * 0.55;
        pixels[y * w + x] = inArt
            ? 110 + rng.nextInt(40)
            : 200 + rng.nextInt(30);
      }
    }
    if (breakTopEdge) {
      for (var y = (h * 0.06).round(); y < (h * 0.18).round(); y++) {
        for (var x = (w * 0.40).round(); x < (w * 0.64).round(); x++) {
          pixels[y * w + x] = 218;
        }
      }
    }
    if (withInnerFrame) {
      final left = (w * 0.34).round();
      final right = (w * 0.68).round();
      final top = (h * 0.19).round();
      final bottom = (h * 0.79).round();
      for (var x = left; x <= right; x++) {
        pixels[top * w + x] = 250;
        pixels[bottom * w + x] = 250;
      }
      for (var y = top; y <= bottom; y++) {
        pixels[y * w + left] = 250;
        pixels[y * w + right] = 250;
      }
    }
  }
  return (Uint8List.fromList(pixels), w, h, w, truth);
}

(Uint8List, int, int, int) _makeDecoyScene({
  required double wFrac,
  required double hFrac,
}) {
  const w = 320, h = 240;
  final rng = math.Random(5);
  final pixels = List<int>.generate(w * h, (_) => 70 + rng.nextInt(30));
  final x0 = ((1 - wFrac) / 2 * w).round();
  final x1 = (x0 + wFrac * w).round();
  final y0 = ((1 - hFrac) / 2 * h).round();
  final y1 = (y0 + hFrac * h).round();
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      pixels[y * w + x] = 205 + rng.nextInt(25);
    }
  }
  return (Uint8List.fromList(pixels), w, h, w);
}
