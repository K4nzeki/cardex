import 'dart:typed_data';

/// Converts raw camera frames to packed RGB (3 bytes per pixel, row-major, no padding).
///
/// Kept free of Flutter/camera imports so it can be unit-tested with plain bytes.
class FrameConverter {
  /// Converts a camera NV21 frame to RGB.
  ///
  /// With [ImageFormatGroup.nv21] the frame arrives as ONE plane: the Y rows
  /// (each [yStride] bytes) followed by the interleaved VU rows. Older
  /// YUV_420_888 streams arrive as separate Y and VU planes, passed as [vu]/[vuStride].
  /// Returns null when the planes are too short for the given dimensions.
  static Uint8List? nv21PlanesToRgb({
    required Uint8List y,
    required int yStride,
    Uint8List? vu,
    int? vuStride,
    required int width,
    required int height,
  }) {
    final Uint8List chroma;
    final int chromaStride;
    if (vu != null && vuStride != null) {
      chroma = vu;
      chromaStride = vuStride;
    } else {
      final ySize = yStride * height;
      final chromaSize = yStride * ((height + 1) ~/ 2);
      if (y.length < ySize + chromaSize) return null;
      chroma = Uint8List.sublistView(y, ySize, ySize + chromaSize);
      chromaStride = yStride;
    }
    if (y.length < yStride * height ||
        chroma.length < chromaStride * ((height + 1) ~/ 2)) {
      return null;
    }
    return nv21ToRgb(
      y: y,
      yStride: yStride,
      vu: chroma,
      vuStride: chromaStride,
      width: width,
      height: height,
    );
  }

  /// Repacks a 3-plane YUV_420_888 frame into packed NV21 (what ML Kit accepts
  /// via `InputImage.fromByteArray`): tightly packed Y rows followed by
  /// interleaved VU rows, no row padding. Chroma samples are picked with each
  /// plane's `pixelStride` (1 = planar, 2 = semi-planar). Returns null when a
  /// plane is too short for the given dimensions.
  static Uint8List? yuv420ToNv21({
    required Uint8List y,
    required int yStride,
    required Uint8List u,
    required int uStride,
    required int uPixelStride,
    required Uint8List v,
    required int vStride,
    required int vPixelStride,
    required int width,
    required int height,
  }) {
    if (uPixelStride < 1 || vPixelStride < 1) return null;
    final chromaWidth = (width + 1) >> 1;
    final chromaHeight = (height + 1) >> 1;
    if (y.length < yStride * (height - 1) + width ||
        u.length < uStride * (chromaHeight - 1) + (chromaWidth - 1) * uPixelStride + 1 ||
        v.length < vStride * (chromaHeight - 1) + (chromaWidth - 1) * vPixelStride + 1) {
      return null;
    }
    final out = Uint8List(width * height + 2 * chromaWidth * chromaHeight);
    var pos = 0;
    for (var row = 0; row < height; row++) {
      final rowStart = row * yStride;
      out.setRange(pos, pos + width, y, rowStart);
      pos += width;
    }
    for (var row = 0; row < chromaHeight; row++) {
      final uRow = u.sublist(row * uStride);
      final vRow = v.sublist(row * vStride);
      for (var col = 0; col < chromaWidth; col++) {
        out[pos++] = vRow[col * vPixelStride];
        out[pos++] = uRow[col * uPixelStride];
      }
    }
    return out;
  }

  /// Clockwise rotation (0/90/180/270) ML Kit needs for a camera frame.
  ///
  /// [sensorOrientation] is the angle the sensor is mounted at;
  /// [deviceOrientationDegrees] is 0 when the device is upright (portrait).
  /// Front cameras mirror, so their compensation runs the other way.
  /// Returns null for values that are not multiples of 90 degrees.
  static int? compensatedRotationDegrees({
    required int sensorOrientation,
    required bool isFrontCamera,
    required int deviceOrientationDegrees,
  }) {
    int mod360(int v) => ((v % 360) + 360) % 360;
    if (mod360(sensorOrientation) % 90 != 0 ||
        mod360(deviceOrientationDegrees) % 90 != 0) {
      return null;
    }
    final rotation = isFrontCamera
        ? mod360(sensorOrientation + deviceOrientationDegrees)
        : mod360(sensorOrientation - deviceOrientationDegrees);
    return rotation % 90 == 0 ? rotation : null;
  }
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
