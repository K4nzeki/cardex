import 'package:cardex/scanner/preview_mapping.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PreviewMapping', () {
    test('cover: center maps to center', () {
      final p = PreviewMapping.previewPointFit(
        normX: 0.5,
        normY: 0.5,
        analysisW: 320,
        analysisH: 240,
        boxW: 400,
        boxH: 800,
        cover: true,
      );
      expect(p.x, closeTo(200, 1e-9));
      expect(p.y, closeTo(400, 1e-9));
    });

    test('cover: corners overflow equally (cropped symmetrically)', () {
      // Analysis 320x240 into 400x800 portrait box, cover:
      // scale = max(400/320, 800/240) = 3.333; scaled = 1066x800.
      final tl = PreviewMapping.previewPointFit(
        normX: 0,
        normY: 0,
        analysisW: 320,
        analysisH: 240,
        boxW: 400,
        boxH: 800,
        cover: true,
      );
      final br = PreviewMapping.previewPointFit(
        normX: 1,
        normY: 1,
        analysisW: 320,
        analysisH: 240,
        boxW: 400,
        boxH: 800,
        cover: true,
      );
      expect(tl.x, closeTo(-333.33, 0.1));
      expect(tl.y, closeTo(0, 1e-9));
      expect(br.x, closeTo(733.33, 0.1));
      expect(br.x + tl.x, closeTo(400, 0.1)); // symmetric crop
    });

    test('contain: letterboxed, all corners inside', () {
      final tl = PreviewMapping.previewPointFit(
        normX: 0,
        normY: 0,
        analysisW: 320,
        analysisH: 240,
        boxW: 400,
        boxH: 800,
        cover: false,
      );
      final br = PreviewMapping.previewPointFit(
        normX: 1,
        normY: 1,
        analysisW: 320,
        analysisH: 240,
        boxW: 400,
        boxH: 800,
        cover: false,
      );
      expect(tl.x, closeTo(0, 1e-9));
      expect(br.x, closeTo(400, 1e-9));
      expect(tl.y, greaterThan(0)); // letterbox top gap
      expect(br.y, lessThan(800));
    });

    test('round-trip: preview -> analysis returns the original', () {
      for (final cover in [true, false]) {
        final fwd = PreviewMapping.previewPointFit(
          normX: 0.25,
          normY: 0.75,
          analysisW: 640,
          analysisH: 480,
          boxW: 390,
          boxH: 844,
          cover: cover,
        );
        final back = PreviewMapping.analysisPointFromPreview(
          previewX: fwd.x,
          previewY: fwd.y,
          analysisW: 640,
          analysisH: 480,
          boxW: 390,
          boxH: 844,
          cover: cover,
        );
        expect(back, isNotNull);
        expect(back!.x, closeTo(0.25, 1e-9));
        expect(back.y, closeTo(0.75, 1e-9));
      }
    });

    test('out-of-bounds preview point maps to null', () {
      final back = PreviewMapping.analysisPointFromPreview(
        previewX: -50,
        previewY: -50,
        analysisW: 320,
        analysisH: 240,
        boxW: 400,
        boxH: 800,
        cover: false,
      );
      expect(back, isNull);
    });

    // Android portrait: sensor frames are landscape (320x240) but
    // the sensor is rotated 90/270, so the preview shows them
    // portrait. The overlay must rotate the normalized point
    // instead of treating the frame as square/portrait — the old
    // square assumption put the crop in the wrong place entirely.
    test('sensorOrientation 90/270 round-trips and swaps axes', () {
      for (final orient in [90, 270]) {
        final fwd = PreviewMapping.previewPointFit(
          normX: 0.25,
          normY: 0.75,
          analysisW: 640,
          analysisH: 480,
          boxW: 390,
          boxH: 844,
          cover: true,
          sensorOrientation: orient,
        );
        final back = PreviewMapping.analysisPointFromPreview(
          previewX: fwd.x,
          previewY: fwd.y,
          analysisW: 640,
          analysisH: 480,
          boxW: 390,
          boxH: 844,
          cover: true,
          sensorOrientation: orient,
        );
        expect(back, isNotNull);
        expect(back!.x, closeTo(0.25, 1e-9), reason: 'orient $orient x');
        expect(back.y, closeTo(0.75, 1e-9), reason: 'orient $orient y');
      }
    });
  });
}
