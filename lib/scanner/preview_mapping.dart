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
  static ({double x, double y}) previewPointFit({
    required double normX,
    required double normY,
    required int analysisW,
    required int analysisH,
    required double boxW,
    required double boxH,
    required bool cover,
  }) {
    if (analysisW <= 0 || analysisH <= 0 || boxW <= 0 || boxH <= 0) {
      return (x: 0, y: 0);
    }
    final scaleX = boxW / analysisW;
    final scaleY = boxH / analysisH;
    final scale = cover ? math.max(scaleX, scaleY) : math.min(scaleX, scaleY);
    final scaledW = analysisW * scale;
    final scaledH = analysisH * scale;
    final offsetX = (boxW - scaledW) / 2;
    final offsetY = (boxH - scaledH) / 2;
    return (
      x: offsetX + normX * analysisW * scale,
      y: offsetY + normY * analysisH * scale,
    );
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
  }) {
    if (analysisW <= 0 || analysisH <= 0 || boxW <= 0 || boxH <= 0) {
      return null;
    }
    final scaleX = boxW / analysisW;
    final scaleY = boxH / analysisH;
    final scale = cover ? math.max(scaleX, scaleY) : math.min(scaleX, scaleY);
    final scaledW = analysisW * scale;
    final scaledH = analysisH * scale;
    final offsetX = (boxW - scaledW) / 2;
    final offsetY = (boxH - scaledH) / 2;
    final nx = ((previewX - offsetX) / scale) / analysisW;
    final ny = ((previewY - offsetY) / scale) / analysisH;
    if (nx < 0 || nx > 1 || ny < 0 || ny > 1) return null;
    return (x: nx, y: ny);
  }

  /// Whether the analysis frame is landscape (wider than tall).
  /// The preview is portrait-locked; landscape analysis frames are
  /// rotated by the plugin before delivery on Android (CameraX), so
  /// this is informational for the overlay painter.
  static bool isLandscape(int w, int h) => w > h;
}
