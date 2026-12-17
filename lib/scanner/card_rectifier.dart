import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import 'scanner_config.dart';

/// Perspective rectification (JOB 6.3): warps the card quad to a
/// portrait image, rotating when the quad is landscape.
abstract final class CardRectifier {
  /// Warps [srcBgr] (BGR Mat) by [quadPx] (source pixels, TL/TR/BR/BL)
  /// to `outWidth` × `outWidth*1.397`. Landscape quads are handled by
  /// rotating the destination mapping 90° so the result is portrait.
  /// [shrink] (0..0.015) insets the quad inward — DB fingerprints are
  /// of full-card scans, so a small shrink removes border effects.
  static cv.Mat rectify(
    cv.Mat srcBgr,
    List<cv.Point> quadPx, {
    int outWidth = ScannerConfig.kWarpWidth,
    double shrink = 0.0,
    double margin = 0.0,
    int? srcWidth,
    int? srcHeight,
  }) {
    final ordered = _orderAndMaybeRotate(
      quadPx,
      shrink,
      margin,
      srcWidth: srcWidth,
      srcHeight: srcHeight,
    );
    final outH = (outWidth * 1.397).round();
    final dst = cv.VecPoint.fromList([
      cv.Point(0, 0),
      cv.Point(outWidth - 1, 0),
      cv.Point(outWidth - 1, outH - 1),
      cv.Point(0, outH - 1),
    ]);
    final src = cv.VecPoint.fromList(ordered);
    final m = cv.getPerspectiveTransform(src, dst);
    src.dispose();
    dst.dispose();
    final warped = cv.warpPerspective(srcBgr, m, (outWidth, outH));
    m.dispose();
    return warped;
  }

  /// Orders corners TL/TR/BR/BL; if the quad is wider than tall
  /// (landscape), rotates the corner assignment 90° so the top edge
  /// becomes the left edge — the card then warps upright-portrait.
  static List<cv.Point> _orderAndMaybeRotate(
    List<cv.Point> pts,
    double shrink,
    double margin, {
    int? srcWidth,
    int? srcHeight,
  }) {
    var tl = pts.first, tr = pts.first, br = pts.first, bl = pts.first;
    for (final p in pts) {
      if (p.x + p.y < tl.x + tl.y) tl = p;
      if (p.x + p.y > br.x + br.y) br = p;
      if (p.x - p.y > tr.x - tr.y) tr = p;
      if (p.x - p.y < bl.x - bl.y) bl = p;
    }
    final widthTop = (tr.x - tl.x).abs() + (tr.y - tl.y).abs();
    final heightLeft = (bl.x - tl.x).abs() + (bl.y - tl.y).abs();
    List<cv.Point> ordered;
    if (widthTop > heightLeft) {
      // Landscape: card held sideways. Rotate assignment so the
      // long edge becomes vertical in the output.
      ordered = [tr, br, bl, tl];
    } else {
      ordered = [tl, tr, br, bl];
    }

    if (shrink <= 0 && margin <= 0) return ordered;

    // Combine shrink (inward: p moves toward the centroid) and
    // margin (outward: p moves away from the centroid). Net factor
    // is margin - shrink.
    final cx = ordered.fold<int>(0, (s, p) => s + p.x) / 4;
    final cy = ordered.fold<int>(0, (s, p) => s + p.y) / 4;
    final factor = margin - shrink;

    var adjusted = [
      for (final p in ordered)
        cv.Point(
          (p.x + (p.x - cx) * factor).round(),
          (p.y + (p.y - cy) * factor).round(),
        ),
    ];

    // Clamp to source image bounds if provided.
    if (srcWidth != null && srcHeight != null) {
      adjusted = [
        for (final p in adjusted)
          cv.Point(
            p.x.clamp(0, srcWidth - 1),
            p.y.clamp(0, srcHeight - 1),
          ),
      ];
    }

    return adjusted;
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
