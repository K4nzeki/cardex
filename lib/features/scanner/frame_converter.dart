import 'dart:typed_data';

/// Converts raw camera frames to packed RGB (3 bytes per pixel, row-major, no padding).
///
/// Kept free of Flutter/camera imports so it can be unit-tested with plain bytes.
class FrameConverter {
  const FrameConverter._();

  static int _clamp(num v) => v < 0 ? 0 : (v > 255 ? 255 : v.round());

  /// Android NV21: [y] is the luma plane, [vu] the interleaved V,U chroma plane
  /// (one pair per 2x2 pixel block). Strides are bytes per row, which may exceed the width.
  static Uint8List nv21ToRgb({
    required Uint8List y,
    required int yStride,
    required Uint8List vu,
    required int vuStride,
    required int width,
    required int height,
  }) {
    final rgb = Uint8List(width * height * 3);
    for (var r = 0; r < height; r++) {
      final yRow = r * yStride;
      final uvRow = (r >> 1) * vuStride;
      for (var c = 0; c < width; c++) {
        final yy = y[yRow + c];
        final uvIdx = uvRow + (c & ~1);
        final v = vu[uvIdx] - 128;
        final u = vu[uvIdx + 1] - 128;
        final o = (r * width + c) * 3;
        rgb[o] = _clamp(yy + 1.402 * v);
        rgb[o + 1] = _clamp(yy - 0.344136 * u - 0.714136 * v);
        rgb[o + 2] = _clamp(yy + 1.772 * u);
      }
    }
    return rgb;
  }

  /// iOS BGRA8888: single plane, bytes ordered B,G,R,A. [stride] is bytes per row.
  static Uint8List bgraToRgb({
    required Uint8List bytes,
    required int stride,
    required int width,
    required int height,
  }) {
    final rgb = Uint8List(width * height * 3);
    for (var r = 0; r < height; r++) {
      final row = r * stride;
      for (var c = 0; c < width; c++) {
        final i = row + c * 4;
        final o = (r * width + c) * 3;
        rgb[o] = bytes[i + 2];
        rgb[o + 1] = bytes[i + 1];
        rgb[o + 2] = bytes[i];
      }
    }
    return rgb;
  }
}
