// ignore_for_file: avoid_print
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cardex/scanner/card_detector.dart';
import 'package:flutter_test/flutter_test.dart';

/// JOB 7 calibration harness.
///
/// Builds synthetic scenes (card polygon on noisy background) with
/// controlled perturbations and measures gate values:
/// - blur σ 0..4 (box-blur passes approximating Gaussian σ)
/// - brightness ±40%
/// - glare blobs (bright white ellipses on the card)
/// - edge-cut (card partially outside the frame)
///
/// Prints measured pass/fail per condition so `scanner_config.dart`
/// thresholds are set from data, not guesses.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('JOB 7 gate calibration measurements', () {
    final rows = <String>[];
    void report(String label, bool shouldPass, List<DetectionResult?> results) {
      final detected = results.whereType<DetectionResult>().length;
      final passed = results.where((r) => r?.passesGates ?? false).length;
      final n = results.length;
      final rate = passed / n;
      rows.add(
        '$label | shouldPass=$shouldPass | detected=$detected/$n '
        'gatePass=$passed/$n (${(rate * 100).toStringAsFixed(0)}%)',
      );
      // Print sample measured values for the first result.
      final r0 = results.whereType<DetectionResult>().firstOrNull;
      if (r0 != null) {
        rows.add(
          '   sample: sharp=${r0.sharpness.toStringAsFixed(1)} '
          'luma=${r0.meanLuma.toStringAsFixed(1)} '
          'glare=${r0.glareFrac.toStringAsFixed(4)} '
          'area=${r0.areaFrac.toStringAsFixed(3)} '
          'gates[S=${r0.gateSharpness} E=${r0.gateExposure} '
          'G=${r0.gateGlare} Z=${r0.gateSize} F=${r0.gateInFrame} '
          'T=${r0.gateShape}]',
        );
      }
    }

    // Clean scenes with varying seeds.
    report('clean', true, [
      for (var s = 0; s < 10; s++) _detect(_scene(seed: s)),
    ]);

    // Blur: repeated 3x3 box blur ~ sigma.
    for (final passes in [1, 2, 3, 4, 6]) {
      report('blur passes=$passes', passes <= 1, [
        for (var s = 0; s < 10; s++)
          _detect(_blurScene(seed: s, boxPasses: passes)),
      ]);
    }

    // Brightness scaling.
    for (final (label, mul) in [
      ('bright x1.4', 1.4),
      ('bright x0.6 (dark)', 0.6),
      ('bright x0.35 (very dark)', 0.35),
    ]) {
      report(label, mul >= 0.6, [
        for (var s = 0; s < 10; s++) _detect(_scaledScene(seed: s, mul: mul)),
      ]);
    }

    // Glare blobs on the card.
    for (final frac in [0.02, 0.05, 0.15]) {
      report('glare frac=$frac', frac <= 0.02, [
        for (var s = 0; s < 10; s++) _detect(_glareScene(seed: s, frac: frac)),
      ]);
    }

    // Edge-cut: card extends beyond frame edge.
    report('edge-cut (40% out)', false, [
      for (var s = 0; s < 10; s++) _detect(_edgeCutScene(seed: s)),
    ]);

    // Small/distant card (<25% area).
    report('small card 12% area', false, [
      for (var s = 0; s < 10; s++) _detect(_smallScene(seed: s)),
    ]);

    print('\n=== JOB 7 CALIBRATION ===');
    for (final r in rows) {
      print(r);
    }
    print('=== END ===');
  }, timeout: const Timeout(Duration(minutes: 5)));
}

DetectionResult? _detect((Uint8List, int, int, int) scene) {
  final (y, w, h, stride) = scene;
  return CardDetector.detectCard(y, w, h, stride);
}

const _w = 320;
const _h = 240;

({List<int> px, List<({double x, double y})> truth}) _baseScene(int seed) {
  final rng = math.Random(1000 + seed);
  final pixels = List<int>.generate(_w * _h, (_) => 70 + rng.nextInt(30));
  final truth = <({double x, double y})>[
    (x: 0.30, y: 0.10),
    (x: 0.72, y: 0.15),
    (x: 0.69, y: 0.90),
    (x: 0.26, y: 0.85),
  ];
  _fillCard(pixels, truth, rng);
  return (px: pixels, truth: truth);
}

void _fillCard(
  List<int> pixels,
  List<({double x, double y})> truth,
  math.Random rng,
) {
  final px = [for (final p in truth) (x: p.x * _w, y: p.y * _h)];
  bool inside(double x, double y) {
    var c = false;
    for (var i = 0, j = 3; i < 4; j = i++) {
      final xi = px[i].x, yi = px[i].y;
      final xj = px[j].x, yj = px[j].y;
      final intersect =
          ((yi > y) != (yj > y)) && (x < (xj - xi) * (y - yi) / (yj - yi) + xi);
      if (intersect) c = !c;
    }
    return c;
  }

  for (var y = 0; y < _h; y++) {
    for (var x = 0; x < _w; x++) {
      if (!inside(x + 0.5, y + 0.5)) continue;
      final inArt =
          x > _w * 0.38 && x < _w * 0.56 && y > _h * 0.30 && y < _h * 0.55;
      pixels[y * _w + x] = inArt
          ? 110 + rng.nextInt(40)
          : 200 + rng.nextInt(30);
    }
  }
}

(Uint8List, int, int, int) _pack(List<int> px) =>
    (Uint8List.fromList(px), _w, _h, _w);

(Uint8List, int, int, int) _scene({required int seed}) =>
    _pack(_baseScene(seed).px);

List<int> _boxBlur(List<int> px, int passes) {
  var cur = px;
  for (var p = 0; p < passes; p++) {
    final next = List<int>.from(cur);
    for (var y = 1; y < _h - 1; y++) {
      for (var x = 1; x < _w - 1; x++) {
        var s = 0;
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            s += cur[(y + dy) * _w + (x + dx)];
          }
        }
        next[y * _w + x] = s ~/ 9;
      }
    }
    cur = next;
  }
  return cur;
}

(Uint8List, int, int, int) _blurScene({
  required int seed,
  required int boxPasses,
}) {
  final base = _baseScene(seed).px;
  return _pack(_boxBlur(base, boxPasses));
}

(Uint8List, int, int, int) _scaledScene({
  required int seed,
  required double mul,
}) {
  final base = _baseScene(seed).px;
  return _pack([for (final v in base) (v * mul).round().clamp(0, 255)]);
}

(Uint8List, int, int, int) _glareScene({
  required int seed,
  required double frac,
}) {
  final s = _baseScene(seed);
  final px = List<int>.from(s.px);
  // White ellipse glare blob centered on the card covering ~frac of
  // the card area (card area ~36% of frame).
  final cardArea = 0.36 * _w * _h;
  final glareArea = frac * cardArea;
  final rx = math.sqrt(glareArea / math.pi * 1.4);
  final ry = rx / 1.4;
  final cx = _w * 0.49;
  final cy = _h * 0.50;
  for (var y = 0; y < _h; y++) {
    for (var x = 0; x < _w; x++) {
      final dx = (x - cx) / rx;
      final dy = (y - cy) / ry;
      if (dx * dx + dy * dy <= 1) {
        px[y * _w + x] = 255;
      }
    }
  }
  return _pack(px);
}

(Uint8List, int, int, int) _edgeCutScene({required int seed}) {
  final rng = math.Random(2000 + seed);
  final pixels = List<int>.generate(_w * _h, (_) => 70 + rng.nextInt(30));
  // Card shifted left so ~40% hangs outside the left edge.
  final truth = <({double x, double y})>[
    (x: -0.18, y: 0.10),
    (x: 0.30, y: 0.15),
    (x: 0.27, y: 0.90),
    (x: -0.22, y: 0.85),
  ];
  _fillCard(pixels, truth, rng);
  return _pack(pixels);
}

(Uint8List, int, int, int) _smallScene({required int seed}) {
  final rng = math.Random(3000 + seed);
  final pixels = List<int>.generate(_w * _h, (_) => 70 + rng.nextInt(30));
  // Small card ~12% of frame area (below the 25% size gate).
  final truth = <({double x, double y})>[
    (x: 0.40, y: 0.28),
    (x: 0.60, y: 0.31),
    (x: 0.59, y: 0.63),
    (x: 0.39, y: 0.60),
  ];
  _fillCard(pixels, truth, rng);
  return _pack(pixels);
}
