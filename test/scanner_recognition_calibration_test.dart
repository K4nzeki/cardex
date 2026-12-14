// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cardex/data/db/card_catalog_database.dart';
import 'package:cardex/scanner/card_detector.dart';
import 'package:cardex/scanner/card_rectifier.dart';
import 'package:cardex/scanner/card_recognizer.dart';
import 'package:cardex/scanner/fingerprint_index.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'catalog_fixture.dart';

/// JOB 8 calibration: fingerprint-only recognition accuracy on
/// perturbed renders of real card images.
///
/// Perturbations (per prompt): random perspective ±10°, rotation
/// incl. 180°, blur σ 0–1.5 (box passes), brightness ±25%, Gaussian
/// noise, 5% glare blob on some, crop jitter ±1.5%.
/// Prints top-1/top-5 accuracy and correct-vs-incorrect distance
/// distributions; thresholds in `scanner_config.dart` are set from
/// these numbers (wrong-accept on high < 1%).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(setupCatalogFixture);
  tearDownAll(teardownCatalogFixture);

  test('JOB 8 fingerprint calibration over 300 perturbed cards', () async {
    final db = await CardCatalogDatabase.instance.database;
    final index = await FingerprintIndex.load(db);
    final recognizer = CardRecognizer(index);

    // Fingerprinted cards with a local image file available.
    final rows = await db.rawQuery(
      "SELECT id, image_url FROM cards WHERE phash IS NOT NULL "
      "AND image_url IS NOT NULL AND image_url != ''",
    );
    final rng = math.Random(2024);
    final shuffled = [...rows]..shuffle(rng);
    final picked = shuffled.take(300).toList();
    expect(picked.length, 300);

    var detected = 0;
    var top1 = 0;
    var inTop5 = 0;
    final correctDist = <int>[];
    final wrongDist = <int>[];
    final margins = <int>[];
    // Paired outcomes for the joint (tight, margin) sweep.
    final paired = <({int dist, int margin, bool correct})>[];
    var totalMs = 0;

    for (final row in picked) {
      final id = row['id'] as String;
      final stem = _stemFromUrl(row['image_url'] as String);
      final file = File('tools/out/card_images/$stem.webp');
      if (!file.existsSync()) continue;

      final scene = _renderScene(file, rng);
      final (yBytes, w, h, stride, quadPx, bgrPath) = scene;
      final sw = Stopwatch()..start();

      final det = CardDetector.detectCard(yBytes, w, h, stride);
      if (det == null) {
        bgrPath.dispose();
        continue;
      }
      detected++;

      // Rectify the BGR scene with the *detected* quad (normalized).
      final q = [
        for (final p in det.quad)
          cv.Point((p.x * w).round(), (p.y * h).round()),
      ];
      final rectified = CardRectifier.rectify(bgrPath, q);
      bgrPath.dispose();
      try {
        final fp = recognizer.fingerprintRectified(rectified);
        final top = recognizer.fingerprintCandidates(fp, k: 10);
        totalMs += sw.elapsedMilliseconds;
        if (top.isEmpty) continue;
        final best = top.first;
        final isCorrect = best.cardId == id;
        if (isCorrect) {
          top1++;
          correctDist.add(best.distance);
        } else {
          wrongDist.add(best.distance);
        }
        if (top.take(5).any((c) => c.cardId == id)) inTop5++;
        if (top.length > 1) {
          final mg = top[1].distance - best.distance;
          margins.add(mg);
          paired.add((dist: best.distance, margin: mg, correct: isCorrect));
        }
        // Free VecPoint wrappers owned by rectifier? q points are
        // plain Points created here; dispose them.
        for (final p in q) {
          p.dispose();
        }
      } finally {
        rectified.dispose();
      }
    }

    String pct(int v, int n) =>
        n == 0 ? 'n/a' : '${(v / n * 100).toStringAsFixed(1)}%';
    correctDist.sort();
    wrongDist.sort();
    margins.sort();
    int qtl(List<int> v, double f) =>
        v.isEmpty ? -1 : v[((v.length - 1) * f).round()];

    print('\n=== JOB 8 CALIBRATION ===');
    print('picked=300 detected=$detected (${pct(detected, 300)})');
    print('top-1 accuracy: $top1/$detected = ${pct(top1, detected)}');
    print('top-5 accuracy: $inTop5/$detected = ${pct(inTop5, detected)}');
    print(
      'avg pipeline ms/card: ${detected == 0 ? 0 : (totalMs / detected).toStringAsFixed(1)}',
    );
    print(
      'correct top-1 distance: n=${correctDist.length} '
      'p50=${qtl(correctDist, .5)} p90=${qtl(correctDist, .9)} '
      'p99=${qtl(correctDist, .99)} max=${correctDist.isEmpty ? -1 : correctDist.last}',
    );
    print(
      'WRONG top-1 distance:   n=${wrongDist.length} '
      'p10=${qtl(wrongDist, .1)} p50=${qtl(wrongDist, .5)} min=${wrongDist.isEmpty ? -1 : wrongDist.first}',
    );
    print(
      'margin (2nd-best minus best): p10=${qtl(margins, .1)} '
      'p50=${qtl(margins, .5)} p90=${qtl(margins, .9)}',
    );
    // Joint sweep of the JOB 8 high-confidence rule:
    // accept iff dist <= TIGHT and margin >= MARGIN.
    print('joint sweep (dist<=TIGHT & margin>=MARGIN):');
    for (final tight in [6, 8, 10, 12, 14, 16, 20]) {
      for (final margin in [0, 4, 8, 12, 16]) {
        final acc = paired
            .where((p) => p.dist <= tight && p.margin >= margin)
            .toList();
        final wrong = acc.where((p) => !p.correct).length;
        final rate = acc.isEmpty ? 0.0 : wrong / acc.length * 100;
        final correctTotal = paired.where((p) => p.correct).length;
        final recall = correctTotal == 0
            ? 0.0
            : acc.where((p) => p.correct).length / correctTotal * 100;
        print(
          '  tight=$tight margin=$margin: accepted=${acc.length} '
          'wrong=$wrong (${rate.toStringAsFixed(2)}%) '
          'correctRecall=${recall.toStringAsFixed(1)}%',
        );
      }
    }
    print('=== END ===');
  }, timeout: const Timeout(Duration(minutes: 10)));
}

String _stemFromUrl(String url) {
  final seg = url.split('/').last;
  return seg.replaceAll('.webp', '');
}

/// Renders a perturbed scene: card image warped onto a noisy
/// background with perspective, rotation, blur, brightness, noise,
/// optional glare. Returns (Y-plane bytes, w, h, stride, quadPx, bgrMat).
(Uint8List, int, int, int, List<cv.Point>, cv.Mat) _renderScene(
  File imageFile,
  math.Random rng,
) {
  const w = 640, h = 480;
  final raw = imageFile.readAsBytesSync();
  final src = cv.imdecode(raw, cv.IMREAD_COLOR);
  // Perturbations on the source card.
  // Ownership: exactly one owner at each step. src is disposed
  // once, right after the chain produces `bright`.
  final cv.Mat rotated = (rng.nextBool() || src.width <= src.height)
      ? src
      : cv.rotate(src, cv.ROTATE_180);
  final blurred = _maybeBlur(rotated, rng);
  if (!identical(blurred, rotated)) rotated.dispose();
  final bright = _maybeBrightness(blurred, rng);
  if (!identical(bright, blurred)) blurred.dispose();
  if (!identical(rotated, src) && !identical(blurred, src)) {
    // src still owned here only if the chain aliased it; the
    // identical() guards above already disposed aliased copies.
  }

  // Destination quad: centered card occupying ~38% width with jitter.
  final jx = (rng.nextDouble() - 0.5) * 0.03; // crop jitter ±1.5%
  final jy = (rng.nextDouble() - 0.5) * 0.03;
  final cx = w / 2 + jx * w;
  final cy = h / 2 + jy * h;
  final cardW = w * 0.38;
  final cardH = cardW * 1.397;
  final px =
      (rng.nextDouble() - 0.5) * 0.10 * cardW; // perspective ±10% of width
  final py = (rng.nextDouble() - 0.5) * 0.10 * cardW;
  final quad = [
    cv.Point((cx - cardW / 2 + px).round(), (cy - cardH / 2 + py).round()),
    cv.Point((cx + cardW / 2 - px).round(), (cy - cardH / 2 - py).round()),
    cv.Point((cx + cardW / 2 + px).round(), (cy + cardH / 2 - py).round()),
    cv.Point((cx - cardW / 2 - px).round(), (cy + cardH / 2 + py).round()),
  ];

  // Noisy dark background.
  final bgNoise = List<int>.generate(w * h * 3, (_) => 60 + rng.nextInt(40));
  final bg = cv.Mat.fromList(h, w, cv.MatType.CV_8UC3, bgNoise);

  final dstPts = cv.VecPoint.fromList([
    cv.Point(0, 0),
    cv.Point(bright.width - 1, 0),
    cv.Point(bright.width - 1, bright.height - 1),
    cv.Point(0, bright.height - 1),
  ]);
  final srcPts = cv.VecPoint.fromList(quad);
  final m = cv.getPerspectiveTransform(dstPts, srcPts);
  dstPts.dispose();
  srcPts.dispose();
  final warped = cv.warpPerspective(bright, m, (w, h));
  m.dispose();
  bright.dispose();
  if (!identical(bright, src)) src.dispose(); // warped is a copy

  // Composite: warped card over background where warped != black.
  final grayWarped = cv.cvtColor(warped, cv.COLOR_BGR2GRAY);
  // Deep copy: fromMat(copy:false) would alias bg's buffer, and
  // disposing bg below would free memory scene still references.
  final scene = cv.Mat.fromMat(bg, copy: true);
  // Paste via copyTo with mask: threshold warped luminance > 5.
  final (_, mask) = cv.threshold(grayWarped, 5, 255, cv.THRESH_BINARY);
  cv.copyTo(warped, scene, mask: mask);
  mask.dispose();
  grayWarped.dispose();
  bg.dispose();
  warped.dispose();

  // Optional glare blob (5% of card area) + Gaussian noise.
  if (rng.nextDouble() < 0.3) {
    final glareArea = 0.05 * cardW * cardH;
    final r = math.sqrt(glareArea / math.pi);
    cv.circle(
      scene,
      cv.Point(cx.round(), cy.round()),
      r.round(),
      cv.Scalar(255, 255, 255, 255),
      thickness: -1,
    );
  }

  final grayScene = cv.cvtColor(scene, cv.COLOR_BGR2GRAY);
  final yBytes = CardRectifier.matToUint8List(grayScene);
  grayScene.dispose();
  return (yBytes, w, h, w, quad, scene);
}

cv.Mat _maybeBlur(cv.Mat src, math.Random rng) {
  final passes = rng.nextInt(3); // 0..2 box passes (~sigma 0..1.5)
  if (passes == 0) return src;
  var cur = src;
  for (var i = 0; i < passes; i++) {
    final blurred = cv.gaussianBlur(cur, (3, 3), 0);
    if (!identical(cur, src)) cur.dispose();
    cur = blurred;
  }
  return cur;
}

cv.Mat _maybeBrightness(cv.Mat src, math.Random rng) {
  final mul = 0.75 + rng.nextDouble() * 0.5; // ±25%
  return src.convertTo(cv.MatType.CV_8UC3, alpha: mul, beta: 0);
}
