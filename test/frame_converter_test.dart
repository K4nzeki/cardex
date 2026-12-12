import 'dart:typed_data';
import 'package:cardex/features/scanner/frame_converter.dart';
import 'package:flutter_test/flutter_test.dart';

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

  group('FrameConverter.bgraToRgb', () {
    test('swaps B and R, drops alpha, skips row padding', () {
      // width 1, height 2, stride 8 (4 bytes padding)
      final bytes = Uint8List.fromList([1, 2, 3, 255, 9, 9, 9, 9, 4, 5, 6, 255, 9, 9, 9, 9]);
      final rgb = FrameConverter.bgraToRgb(bytes: bytes, stride: 8, width: 1, height: 2);
      expect(rgb, [3, 2, 1, 6, 5, 4]);
    });
  });
}
