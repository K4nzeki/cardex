import 'package:cardex/scanner/card_detector.dart';
import 'package:cardex/scanner/card_rectifier.dart';
import 'package:cardex/scanner/scanner_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('margin rectify preserves all four coloured card borders', () {
    final scene = _perspectiveCardScene();
    final gray = cv.cvtColor(scene, cv.COLOR_BGR2GRAY);
    final yBytes = CardRectifier.matToUint8List(gray);
    final detection = CardDetector.detectCard(
      yBytes,
      scene.width,
      scene.height,
      scene.width,
    );

    expect(detection, isNotNull);
    final quad = [
      for (final p in detection!.quad)
        cv.Point((p.x * scene.width).round(), (p.y * scene.height).round()),
    ];
    final withMargin = CardRectifier.rectify(
      scene,
      quad,
      margin: ScannerConfig.kFullCardMargin,
    );
    final withoutMargin = CardRectifier.rectify(scene, quad);
    try {
      expect(withMargin.width, withoutMargin.width);
      expect(withMargin.height, withoutMargin.height);

      final rows = withMargin.toList();
      bool redAt(int x, int y) {
        final pixel = rows[y][x * 3];
        return pixel < 100 && rows[y][x * 3 + 2] > 150;
      }

      final edgeBand = 18;
      expect(
        List.generate(
          withMargin.height,
          (y) => redAt(edgeBand ~/ 2, y),
        ).any((v) => v),
        isTrue,
        reason: 'left physical border must remain inside the expanded crop',
      );
      expect(
        List.generate(
          withMargin.height,
          (y) => redAt(withMargin.width - 1 - edgeBand ~/ 2, y),
        ).any((v) => v),
        isTrue,
        reason: 'right physical border must remain inside the expanded crop',
      );
      expect(
        List.generate(
          withMargin.width,
          (x) => redAt(x, edgeBand ~/ 2),
        ).any((v) => v),
        isTrue,
        reason: 'top physical border must remain inside the expanded crop',
      );
      expect(
        List.generate(
          withMargin.width,
          (x) => redAt(x, withMargin.height - 1 - edgeBand ~/ 2),
        ).any((v) => v),
        isTrue,
        reason: 'bottom physical border must remain inside the expanded crop',
      );

      for (final (x, y) in [
        (edgeBand ~/ 2, edgeBand ~/ 2),
        (withMargin.width - 1 - edgeBand ~/ 2, edgeBand ~/ 2),
        (
          withMargin.width - 1 - edgeBand ~/ 2,
          withMargin.height - 1 - edgeBand ~/ 2,
        ),
        (edgeBand ~/ 2, withMargin.height - 1 - edgeBand ~/ 2),
      ]) {
        expect(redAt(x, y), isTrue, reason: 'card border corner at ($x,$y)');
      }
    } finally {
      withMargin.dispose();
      withoutMargin.dispose();
      for (final point in quad) {
        point.dispose();
      }
      gray.dispose();
      scene.dispose();
    }
  });

  test('outward margin clamps corners at the photo boundary', () {
    final source = cv.Mat.zeros(240, 320, cv.MatType.CV_8UC3);
    final quad = [
      cv.Point(0, 0),
      cv.Point(150, 0),
      cv.Point(150, 210),
      cv.Point(0, 210),
    ];
    final warped = CardRectifier.rectify(
      source,
      quad,
      margin: ScannerConfig.kFullCardMargin,
    );
    expect(warped.width, ScannerConfig.kWarpWidth);
    expect(warped.height, (ScannerConfig.kWarpWidth * 1.397).round());
    warped.dispose();
    source.dispose();
    for (final point in quad) {
      point.dispose();
    }
  });

  test('landscape card is rotated into the portrait warp', () {
    final source = cv.Mat.zeros(300, 500, cv.MatType.CV_8UC3);
    cv.rectangle(
      source,
      cv.Rect(60, 35, 380, 230),
      cv.Scalar(30, 80, 220, 255),
      thickness: -1,
    );
    final warped = CardRectifier.rectify(source, [
      cv.Point(60, 35),
      cv.Point(440, 35),
      cv.Point(440, 265),
      cv.Point(60, 265),
    ]);
    expect(warped.width, ScannerConfig.kWarpWidth);
    expect(warped.height, greaterThan(warped.width));
    warped.dispose();
    source.dispose();
  });
}

cv.Mat _perspectiveCardScene() {
  const width = 400;
  const height = 500;
  final card = cv.Mat.zeros(352, 252, cv.MatType.CV_8UC3);
  cv.rectangle(
    card,
    cv.Rect(0, 0, 252, 352),
    cv.Scalar(20, 35, 225, 255),
    thickness: -1,
  );
  cv.rectangle(
    card,
    cv.Rect(14, 14, 224, 324),
    cv.Scalar(225, 225, 225, 255),
    thickness: -1,
  );
  final scene = cv.Mat.zeros(height, width, cv.MatType.CV_8UC3);
  final srcPoints = cv.VecPoint.fromList([
    cv.Point(0, 0),
    cv.Point(251, 0),
    cv.Point(251, 351),
    cv.Point(0, 351),
  ]);
  final dstPoints = cv.VecPoint.fromList([
    cv.Point(65, 40),
    cv.Point(335, 55),
    cv.Point(340, 455),
    cv.Point(55, 440),
  ]);
  final transform = cv.getPerspectiveTransform(srcPoints, dstPoints);
  srcPoints.dispose();
  dstPoints.dispose();
  final warped = cv.warpPerspective(card, transform, (width, height));
  transform.dispose();
  card.dispose();

  final gray = cv.cvtColor(warped, cv.COLOR_BGR2GRAY);
  final (_, mask) = cv.threshold(gray, 1, 255, cv.THRESH_BINARY);
  cv.copyTo(warped, scene, mask: mask);
  gray.dispose();
  mask.dispose();
  warped.dispose();
  return scene;
}
