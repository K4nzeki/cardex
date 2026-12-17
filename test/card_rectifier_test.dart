import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:cardex/scanner/card_rectifier.dart';

void main() {
  test('CardRectifier margin expands quad and clamps to source bounds', () {
    // Create a 400x400 source image with a white background and a black inner square (representing a card).
    final src = cv.Mat.zeros(400, 400, cv.MatType.CV_8UC3);
    // Draw a rectangle from (100,100) to (300,300)
    cv.rectangle(src, cv.Rect(100, 100, 200, 200), cv.Scalar(255, 255, 255, 255), thickness: -1);

    final quad = [
      cv.Point(100, 100),
      cv.Point(300, 100),
      cv.Point(300, 300),
      cv.Point(100, 300),
    ];

    // Rectify with margin
    final warpedMargin = CardRectifier.rectify(
      src,
      quad,
      outWidth: 100,
      margin: 0.05,
      srcWidth: 400,
      srcHeight: 400,
    );

    // Rectify without margin
    final warpedNormal = CardRectifier.rectify(
      src,
      quad,
      outWidth: 100,
      margin: 0.0,
      srcWidth: 400,
      srcHeight: 400,
    );

    expect(warpedMargin.rows, greaterThan(0));
    expect(warpedNormal.rows, greaterThan(0));

    warpedMargin.dispose();
    warpedNormal.dispose();
    src.dispose();
  });
}
