import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'scanner_config.dart';

/// Perspective rectification (JOB 6.3): warps the card quad to a
/// portrait image, rotating when the quad is landscape.
abstract final class CardRectifier {
  /// Warps [srcBgr] (BGR Mat) by [quadPx] (source pixels, TL/TR/BR/BL)
  /// to `outWidth` × `outWidth*1.397`. Portrait card required.
  /// [shrink] (0..0.015) insets the quad inward.
  static cv.Mat rectify(
    cv.Mat srcBgr,
    List<cv.Point> quadPx, {
    int outWidth = ScannerConfig.kWarpWidth,
    double shrink = 0.0,
    double margin = 0.0,
    int? srcWidth,
    int? srcHeight,
  }) {
    final ordered = _orderAndMaybeRotate(quadPx);
    return _warp(
      srcBgr,
      ordered,
      outWidth,
      margin - shrink,
      srcWidth ?? srcBgr.width,
      srcHeight ?? srcBgr.height,
    );
  }

  /// Returns both (matchingWarp, displayWarp).
  static (cv.Mat, cv.Mat) rectifyPair(
    cv.Mat srcBgr,
    List<cv.Point> quadPx, {
    int outWidth = ScannerConfig.kWarpWidth,
    double padding = ScannerConfig.kFullCardMargin,
    int? srcWidth,
    int? srcHeight,
  }) {
    final ordered = _orderAndMaybeRotate(quadPx);
    final boundsWidth = srcWidth ?? srcBgr.width;
    final boundsHeight = srcHeight ?? srcBgr.height;
    final matching = _warp(
      srcBgr,
      ordered,
      outWidth,
      -ScannerConfig.kRectifyShrink,
      boundsWidth,
      boundsHeight,
    );
    try {
      final display = _warp(
        srcBgr,
        ordered,
        outWidth,
        padding,
        boundsWidth,
        boundsHeight,
      );
      return (matching, display);
    } catch (_) {
      matching.dispose();
      rethrow;
    }
  }

  static cv.Mat _warp(
    cv.Mat srcBgr,
    List<cv.Point> ordered,
    int outWidth,
    double padding,
    int? srcWidth,
    int? srcHeight,
  ) {
    final outH = (outWidth * 1.397).round();

    // Adjust quad with padding
    final cx = ordered.fold<int>(0, (s, p) => s + p.x) / 4;
    final cy = ordered.fold<int>(0, (s, p) => s + p.y) / 4;
    var adjusted = [
      for (final p in ordered)
        cv.Point(
          (p.x + (p.x - cx) * padding).round(),
          (p.y + (p.y - cy) * padding).round(),
        ),
    ];
    if (srcWidth != null && srcHeight != null) {
      final clamped = [
        for (final p in adjusted)
          cv.Point(p.x.clamp(0, srcWidth - 1), p.y.clamp(0, srcHeight - 1)),
      ];
      for (final p in adjusted) {
        p.dispose();
      }
      adjusted = clamped;
    }

    final dst = cv.VecPoint.fromList([
      cv.Point(0, 0),
      cv.Point(outWidth - 1, 0),
      cv.Point(outWidth - 1, outH - 1),
      cv.Point(0, outH - 1),
    ]);
    final src = cv.VecPoint.fromList(adjusted);
    for (final p in adjusted) {
      p.dispose();
    }
    cv.Mat? transform;
    try {
      transform = cv.getPerspectiveTransform(src, dst);
      return cv.warpPerspective(srcBgr, transform, (outWidth, outH));
    } finally {
      transform?.dispose();
      src.dispose();
      dst.dispose();
    }
  }

  static List<cv.Point> _orderAndMaybeRotate(List<cv.Point> pts) {
    var tl = pts.first, tr = pts.first, br = pts.first, bl = pts.first;
    for (final p in pts) {
      if (p.x + p.y < tl.x + tl.y) tl = p;
      if (p.x + p.y > br.x + br.y) br = p;
      if (p.x - p.y > tr.x - tr.y) tr = p;
      if (p.x - p.y < bl.x - bl.y) bl = p;
    }
    final ordered = [tl, tr, br, bl];
    final topLength = _distance(tl, tr);
    final sideLength = _distance(tl, bl);
    if (topLength > sideLength) {
      return [tr, br, bl, tl];
    }
    return ordered;
  }

  static double _distance(cv.Point a, cv.Point b) {
    final dx = (a.x - b.x).toDouble();
    final dy = (a.y - b.y).toDouble();
    return math.sqrt(dx * dx + dy * dy);
  }

  /// Rotates a warped card 180° (for upside-down fingerprint/OCR).
  static cv.Mat rotate180(cv.Mat src) {
    // flipCode 0 = flip around x-axis, 1 = y-axis, -1 = both (180°).
    return cv.flip(src, -1);
  }

  /// Resizes gray to exact [w]×[h] with INTER_AREA; returns tight bytes.
  static Uint8List resizeGray(cv.Mat gray, int w, int h) {
    final resized = cv.resize(gray, (w, h), interpolation: cv.INTER_AREA);
    try {
      return matToUint8List(resized);
    } finally {
      resized.dispose();
    }
  }

  /// Resizes BGR to exact [w]×[h] with INTER_AREA; returns RGB bytes
  /// (RGB order: BGR channels swapped) for the histogram input.
  static Uint8List resizeRgb(cv.Mat bgr, int w, int h) {
    final rgb = cv.cvtColor(bgr, cv.COLOR_BGR2RGB);
    final resized = cv.resize(rgb, (w, h), interpolation: cv.INTER_AREA);
    rgb.dispose();
    try {
      return matToUint8List(resized);
    } finally {
      resized.dispose();
    }
  }

  /// Converts a uint8 Mat to a flat byte list (row-major).
  /// `Mat.toList()` gives `[rows][cols*channels]` nums — flatten all.
  static Uint8List matToUint8List(cv.Mat mat) {
    final rows = mat.toList();
    final flat = <int>[
      for (final row in rows)
        for (final v in row) v.round().clamp(0, 255),
    ];
    return Uint8List.fromList(flat);
  }
}
