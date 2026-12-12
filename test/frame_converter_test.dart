import 'dart:typed_data';
import 'package:cardex/features/scanner/frame_converter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_commons/google_mlkit_commons.dart';

void main() {
  group('FrameConverter.nv21ToRgb', () {
    test('neutral chroma stays gray', () {
      final y = Uint8List.fromList([10, 20, 30, 40]);
      final vu = Uint8List.fromList([128, 128]);
      final rgb = FrameConverter.nv21ToRgb(y: y, yStride: 2, vu: vu, vuStride: 2, width: 2, height: 2);
      expect(rgb, [10, 10, 10, 20, 20, 20, 30, 30, 30, 40, 40, 40]);
    });

    test('red-ish chroma (high V) is red, not gray', () {
      final y = Uint8List.fromList([81, 81, 81, 81]);
      final vu = Uint8List.fromList([240, 90]); // V=240, U=90
      final rgb = FrameConverter.nv21ToRgb(y: y, yStride: 2, vu: vu, vuStride: 2, width: 2, height: 2);
      expect(rgb[0], greaterThan(200));
      expect(rgb[1], lessThan(40));
      expect(rgb[2], lessThan(40));
    });

    test('respects row stride padding', () {
      final y = Uint8List.fromList([50, 60, 99, 99, 70, 80, 99, 99]); // stride 4, width 2
      final vu = Uint8List.fromList([128, 128, 0, 0]);
      final rgb = FrameConverter.nv21ToRgb(y: y, yStride: 4, vu: vu, vuStride: 4, width: 2, height: 2);
      expect(rgb[0], 50);
      expect(rgb[3], 60);
      expect(rgb[6], 70);
      expect(rgb[9], 80);
    });
  });

  group('FrameConverter.nv21PlanesToRgb', () {
    test('splits a single-plane NV21 frame into Y and VU rows', () {
      // width 2, height 2, stride 2: Y = [10,20,30,40], VU row = [128,128]
      final plane = Uint8List.fromList([10, 20, 30, 40, 128, 128]);
      final rgb = FrameConverter.nv21PlanesToRgb(y: plane, yStride: 2, width: 2, height: 2);
      expect(rgb, [10, 10, 10, 20, 20, 20, 30, 30, 30, 40, 40, 40]);
    });

    test('accepts separate Y/VU planes (legacy YUV stream)', () {
      final y = Uint8List.fromList([10, 20, 30, 40]);
      final vu = Uint8List.fromList([128, 128]);
      final rgb = FrameConverter.nv21PlanesToRgb(y: y, yStride: 2, vu: vu, vuStride: 2, width: 2, height: 2);
      expect(rgb, [10, 10, 10, 20, 20, 20, 30, 30, 30, 40, 40, 40]);
    });

    test('single-plane frame respects row stride padding', () {
      // stride 4, width 2: Y rows carry 2 pad bytes, VU row is 128,128 + pad
      final plane = Uint8List.fromList([50, 60, 99, 99, 70, 80, 99, 99, 128, 128, 0, 0]);
      final rgb = FrameConverter.nv21PlanesToRgb(y: plane, yStride: 4, width: 2, height: 2);
      expect(rgb, [50, 50, 50, 60, 60, 60, 70, 70, 70, 80, 80, 80]);
    });

    test('returns null when the plane is too short', () {
      final plane = Uint8List.fromList([10, 20, 30, 40]); // missing VU row
      expect(FrameConverter.nv21PlanesToRgb(y: plane, yStride: 2, width: 2, height: 2), isNull);
    });
  });

  group('FrameConverter.compensatedRotationDegrees', () {
    int? rotation(int sensor, {bool front = false, int device = 0}) =>
        FrameConverter.compensatedRotationDegrees(
          sensorOrientation: sensor,
          isFrontCamera: front,
          deviceOrientationDegrees: device,
        );

    test('back camera, upright device: rotation equals sensor orientation', () {
      expect(rotation(90), 90);
      expect(rotation(270), 270);
      expect(rotation(0), 0);
    });

    test('back camera, device rotated 90 clockwise: subtract device angle', () {
      expect(rotation(90, device: 90), 0);
      expect(rotation(90, device: 270), 180);
    });

    test('front camera mirrors: add device angle', () {
      expect(rotation(270, front: true), 270);
      expect(rotation(270, front: true, device: 90), 0);
      expect(rotation(270, front: true, device: 270), 180);
    });

    test('matches the google_mlkit InputImageRotation raw values', () {
      InputImageRotation required(int degrees) =>
          InputImageRotation.values.firstWhere((r) => r.rawValue == degrees);
      expect(required(rotation(90)!), InputImageRotation.rotation90deg);
      expect(required(rotation(180)!), InputImageRotation.rotation180deg);
      expect(required(rotation(270)!), InputImageRotation.rotation270deg);
      expect(required(rotation(0)!), InputImageRotation.rotation0deg);
      expect(
        InputImageFormatValue.fromRawValue(17), // android.graphics.ImageFormat.NV21
        InputImageFormat.nv21,
      );
      expect(InputImageFormatValue.fromRawValue(999999), isNull);
    });

    test('rejects non-right-angle orientations', () {
      expect(rotation(45), isNull);
      expect(rotation(90, device: 45), isNull);
    });
  });

  group('FrameConverter.yuv420ToNv21', () {
    test('packs planar Y/U/V into NV21 (VU interleaved)', () {
      final nv21 = FrameConverter.yuv420ToNv21(
        y: Uint8List.fromList([1, 2, 3, 4]),
        yStride: 2,
        u: Uint8List.fromList([200]),
        uStride: 1,
        uPixelStride: 1,
        v: Uint8List.fromList([100]),
        vStride: 1,
        vPixelStride: 1,
        width: 2,
        height: 2,
      );
      expect(nv21, [1, 2, 3, 4, 100, 200]); // Y, then V,U
    });

    test('strips row padding and honours semi-planar pixelStride', () {
      // Y: stride 4 (2 pad bytes/row). U/V: stride 4, pixelStride 2 (x, 0, x, 0)
      final nv21 = FrameConverter.yuv420ToNv21(
        y: Uint8List.fromList([1, 2, 9, 9, 3, 4, 9, 9]),
        yStride: 4,
        u: Uint8List.fromList([200, 8, 0, 0]),
        uStride: 4,
        uPixelStride: 2,
        v: Uint8List.fromList([100, 8, 0, 0]),
        vStride: 4,
        vPixelStride: 2,
        width: 2,
        height: 2,
      );
      expect(nv21, [1, 2, 3, 4, 100, 200]);
    });

    test('handles odd dimensions (ceil chroma rows)', () {
      final nv21 = FrameConverter.yuv420ToNv21(
        y: Uint8List.fromList([1, 2, 3, 4, 5, 6]),
        yStride: 3,
        u: Uint8List.fromList([10, 20]),
        uStride: 2,
        uPixelStride: 1,
        v: Uint8List.fromList([30, 40]),
        vStride: 2,
        vPixelStride: 1,
        width: 3,
        height: 2,
      );
      expect(nv21, [1, 2, 3, 4, 5, 6, 30, 10, 40, 20]);
    });

    test('returns null for short planes or bad pixelStride', () {
      expect(
        FrameConverter.yuv420ToNv21(
          y: Uint8List.fromList([1, 2]),
          yStride: 2,
          u: Uint8List.fromList([200]),
          uStride: 1,
          uPixelStride: 1,
          v: Uint8List.fromList([100]),
          vStride: 1,
          vPixelStride: 1,
          width: 2,
          height: 2,
        ),
        isNull,
      );
      expect(
        FrameConverter.yuv420ToNv21(
          y: Uint8List.fromList([1, 2, 3, 4]),
          yStride: 2,
          u: Uint8List.fromList([200]),
          uStride: 1,
          uPixelStride: 0,
          v: Uint8List.fromList([100]),
          vStride: 1,
          vPixelStride: 1,
          width: 2,
          height: 2,
        ),
        isNull,
      );
    });
  });

  group('FrameConverter.bgraToRgb', () {
    test('swaps B and R, drops alpha, skips row padding', () {
      // width 1, height 2, stride 8 (4 bytes padding)
      final bytes = Uint8List.fromList([1, 2, 3, 255, 9, 9, 9, 9, 4, 5, 6, 255, 9, 9, 9, 9]);
      final rgb = FrameConverter.bgraToRgb(bytes: bytes, stride: 8, width: 1, height: 2);
      expect(rgb, [3, 2, 1, 6, 5, 4]);
    });
  });
}
