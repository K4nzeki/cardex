import 'dart:math' as math;

/// Coordinate mapping between the camera Y-plane (analysis space)
/// and the on-screen preview (JOB 9.2).
///
/// Camera frames arrive in sensor orientation. The `camera` plugin's
/// [CameraImage] for portrait-locked preview is already rotated by
/// the platform; the Y plane dimensions (w×h) match the preview's
/// aspect. Mapping therefore consists of:
/// 1. normalized Y-plane coords (0..1) — detector output, and
/// 2. preview widget coords after `BoxFit.cover` scaling/centering.
///
/// For `BoxFit.contain` (letterboxed) the scale is min(...); for
/// `cover` it is max(...). The preview widget uses `cover` by
/// default in [CameraPreview], so [previewPointCover] is the common
/// path; [previewPointFit] handles both.
abstract final class PreviewMapping {
  /// Maps a normalized analysis point to preview pixel coords under
  /// [fit] within a preview box of [boxW]×[boxH] (logical pixels).
  ///
  /// [sensorOrientation] is the camera sensor's rotation angle (0, 90, 180, 270).
  /// On Android in portrait mode, `sensorOrientation` is usually 90 degrees,
  /// meaning raw sensor frames are 90° rotated landscape images.
  static ({double x, double y}) previewPointFit({
    required double normX,
    required double normY,
    required int analysisW,
    required int analysisH,
    required double boxW,
    required double boxH,
    required bool cover,
    int sensorOrientation = 0,
  }) {
    double nx = normX;
    double ny = normY;
    int aW = analysisW;
    int aH = analysisH;

    switch (sensorOrientation) {
      case 90:
        nx = 1.0 - normY;
        ny = normX;
        aW = analysisH;
        aH = analysisW;
        break;
      case 180:
        nx = 1.0 - normX;
        ny = 1.0 - normY;
        break;
      case 270:
        nx = normY;
        ny = 1.0 - normX;
        aW = analysisH;
        aH = analysisW;
        break;
    }

    if (aW <= 0 || aH <= 0 || boxW <= 0 || boxH <= 0) {
      return (x: 0, y: 0);
    }
    final scaleX = boxW / aW;
    final scaleY = boxH / aH;
    final scale = cover ? math.max(scaleX, scaleY) : math.min(scaleX, scaleY);
    final scaledW = aW * scale;
    final scaledH = aH * scale;
    final offsetX = (boxW - scaledW) / 2;
    final offsetY = (boxH - scaledH) / 2;
    return (x: offsetX + nx * aW * scale, y: offsetY + ny * aH * scale);
  }

  /// Maps a preview pixel point back to normalized analysis coords
  /// (inverse of [previewPointFit]) — used for focus-point taps.
  static ({double x, double y})? analysisPointFromPreview({
    required double previewX,
    required double previewY,
    required int analysisW,
    required int analysisH,
    required double boxW,
    required double boxH,
    required bool cover,
    int sensorOrientation = 0,
  }) {
    int aW = analysisW;
    int aH = analysisH;

    if (sensorOrientation == 90 || sensorOrientation == 270) {
      aW = analysisH;
      aH = analysisW;
    }

    if (aW <= 0 || aH <= 0 || boxW <= 0 || boxH <= 0) {
      return null;
    }
    final scaleX = boxW / aW;
    final scaleY = boxH / aH;
    final scale = cover ? math.max(scaleX, scaleY) : math.min(scaleX, scaleY);
    final scaledW = aW * scale;
    final scaledH = aH * scale;
    final offsetX = (boxW - scaledW) / 2;
    final offsetY = (boxH - scaledH) / 2;
    final pnx = ((previewX - offsetX) / scale) / aW;
    final pny = ((previewY - offsetY) / scale) / aH;
    if (pnx < 0 || pnx > 1 || pny < 0 || pny > 1) return null;

    double nx = pnx;
    double ny = pny;

    switch (sensorOrientation) {
      case 90:
        nx = pny;
        ny = 1.0 - pnx;
        break;
      case 180:
        nx = 1.0 - pnx;
        ny = 1.0 - pny;
        break;
      case 270:
        nx = 1.0 - pny;
        ny = pnx;
        break;
    }

    return (x: nx, y: ny);
  }

  /// Whether the analysis frame is landscape (wider than tall).
  /// The preview is portrait-locked; landscape analysis frames are
  /// rotated by the plugin before delivery on Android (CameraX), so
  /// this is informational for the overlay painter.
  static bool isLandscape(int w, int h) => w > h;
}
