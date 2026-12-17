import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import '../scanner/scan_controller.dart';
import 'scanner_config.dart';

/// Result of [CardDetector.detectCard]: quad (normalized, TL/TR/BR/BL)
/// plus per-gate booleans and measured quality values.
///
/// [rejectReason] is set when no quad passed (diagnostics):
/// best contour area fraction, approx vertex count, and which
/// check rejected the best candidate.
class DetectionDiagnostics {
  final double bestAreaFrac;
  final int bestApproxVerts;
  final String reason;
  const DetectionDiagnostics(
    this.bestAreaFrac,
    this.bestApproxVerts,
    this.reason,
  );

  @override
  String toString() =>
      'areaFrac=${bestAreaFrac.toStringAsFixed(2)} verts=$bestApproxVerts $reason';
}

class DetectionResult {
  final List<NormPoint> quad; // TL, TR, BR, BL normalized 0..1
  final bool gateSharpness;
  final bool gateExposure;
  final bool gateGlare;
  final bool gateSize;
  final bool gateInFrame;
  final bool gateShape;
  final double sharpness;
  final double meanLuma;
  final double glareFrac;
  final double areaFrac;
  final int detectMs;
  final DetectionDiagnostics? diagnostics;

  /// Min normalized corner-to-edge margins (x, y). ~1.0 = far inside.
  final double minMarginX;
  final double minMarginY;

  const DetectionResult({
    required this.quad,
    required this.gateSharpness,
    required this.gateExposure,
    required this.gateGlare,
    required this.gateSize,
    required this.gateInFrame,
    required this.gateShape,
    required this.sharpness,
    required this.meanLuma,
    required this.glareFrac,
    required this.areaFrac,
    required this.detectMs,
    this.diagnostics,
    this.minMarginX = 1.0,
    this.minMarginY = 1.0,
  });

  bool get passesGates =>
      gateSharpness &&
      gateExposure &&
      gateGlare &&
      gateSize &&
      gateInFrame &&
      gateShape;

  CardObservation toObservation(FingerprintShim? fp) => CardObservation(
    quad: quad,
    passesGates: passesGates,
    gateSharpness: gateSharpness,
    gateExposure: gateExposure,
    gateGlare: gateGlare,
    gateSize: gateSize,
    gateInFrame: gateInFrame,
    gateShape: gateShape,
    previewFingerprint: fp?.fingerprint,
  );
}

/// Indirection so detector does not import fingerprint at top level
/// for the live path (the caller attaches the preview fingerprint).
class FingerprintShim {
  final dynamic fingerprint;
  const FingerprintShim(this.fingerprint);
}

/// Card detection on the Y (luma) plane (JOB 6).
///
/// Pipeline: median-based Canny → dilate → findContours (external) →
/// approxPolyDP → convex 4-point quads → angle/side-ratio rejection →
/// best (area × rectangularity). Second pass with adaptiveThreshold
/// when the first finds nothing. Quality gates are computed on the
/// warped card normalized to 252×352.
abstract final class CardDetector {
  /// Diagnostics from the most recent [detectCard] call. Set on
  /// every call (null only before the first call).
  static DetectionDiagnostics? lastDiagnostics;

  /// [yPlane] with row stride [rowStride] (bytesPerRow; may differ
  /// from [width]). Returns null when no card-shaped quad is found.
  static DetectionResult? detectCard(
    Uint8List yPlane,
    int width,
    int height,
    int rowStride,
  ) {
    final sw = Stopwatch()..start();
    var src = _matFromYPlane(yPlane, width, height, rowStride);
    var wEff = width;
    var hEff = height;
    // Live frames arrive at full sensor resolution; detection only
    // needs ~320px wide (JOB 6 design). Downscale here as a safety
    // net for both the live worker and the full-res still path so
    // Canny/contours/quality stats never run on megapixel Mats.
    // Normalized quad coordinates are invariant under this resize.
    if (width > ScannerConfig.kLiveAnalysisWidth) {
      final targetW = ScannerConfig.kLiveAnalysisWidth;
      final targetH = (height * targetW / width).round().clamp(1, 1 << 20);
      final resized = cv.resize(src, (
        targetW,
        targetH,
      ), interpolation: cv.INTER_AREA);
      src.dispose();
      src = resized;
      wEff = targetW;
      hEff = targetH;
    }
    try {
      var quad = _findQuad(src, wEff, hEff);
      quad ??= _findQuadAdaptive(src, wEff, hEff);
      quad ??= _findQuadFallback(src, wEff, hEff);
      if (quad == null) {
        lastDiagnostics ??= const DetectionDiagnostics(
          0,
          0,
          'no contours >= min area',
        );
        return null;
      }
      lastDiagnostics = DetectionDiagnostics(
        quadAreaFrac(quad, wEff, hEff),
        4,
        'ok',
      );

      // Phase 1 refinement: prefer a slightly larger card-shaped contour
      // that fully contains the chosen quad (outer card edge rather than
      // an inner border/frame). Area must be within [1.0, 1.25x] of the
      // chosen quad and it must pass the same angle/side-ratio checks.
      final refinedQuad = _findOuterContour(src, wEff, hEff, quad);
      final finalQuad = refinedQuad ?? quad;
      final areaFracFinal = quadAreaFrac(finalQuad, wEff, hEff);
      final (mmXf, mmYf) = minEdgeMargins(finalQuad, wEff, hEff);
      final inFrameFinal = _fullyInFrame(finalQuad, wEff, hEff);
      final shapeOkFinal = _shapeOk(finalQuad);

      // Quality gates on the warped (252x352) card.
      final warped = _warpGray(src, finalQuad, wEff, hEff);
      var sharpness = 0.0;
      var meanLuma = 0.0;
      var glareFrac = 0.0;
      try {
        final stats = _qualityStats(warped);
        sharpness = stats.$1;
        meanLuma = stats.$2;
        glareFrac = stats.$3;
      } finally {
        warped.dispose();
      }

      return DetectionResult(
        quad: [for (final p in finalQuad) NormPoint(p.x / wEff, p.y / hEff)],
        gateSharpness: sharpness >= ScannerConfig.kMinSharpness,
        gateExposure:
            meanLuma >= ScannerConfig.kMinExposureMean &&
            meanLuma <= ScannerConfig.kMaxExposureMean,
        gateGlare: glareFrac <= ScannerConfig.kMaxGlareFrac,
        gateSize:
            areaFracFinal >= ScannerConfig.kMinCardAreaFrac &&
            areaFracFinal <= ScannerConfig.kMaxCardAreaFrac,
        gateInFrame: inFrameFinal,
        gateShape: shapeOkFinal,
        sharpness: sharpness,
        meanLuma: meanLuma,
        glareFrac: glareFrac,
        areaFrac: areaFracFinal,
        detectMs: sw.elapsedMilliseconds,
        minMarginX: mmXf,
        minMarginY: mmYf,
      );
    } finally {
      src.dispose();
    }
  }

  static cv.Mat _matFromYPlane(Uint8List y, int w, int h, int rowStride) {
    // Copy into a tight Mat (respecting stride ≠ width).
    if (rowStride == w && y.length >= w * h) {
      return cv.Mat.fromList(
        h,
        w,
        cv.MatType.CV_8UC1,
        y.sublist(0, w * h).toList(),
      );
    }
    final tight = Uint8List(w * h);
    for (var r = 0; r < h; r++) {
      final srcOff = r * rowStride;
      tight.setRange(r * w, r * w + w, y, srcOff);
    }
    return cv.Mat.fromList(h, w, cv.MatType.CV_8UC1, tight.toList());
  }

  static List<cv.Point>? _findQuad(cv.Mat src, int w, int h) {
    final blurred = cv.gaussianBlur(src, (5, 5), 0);
    try {
      final median = _median(blurred);
      final lower = (0.66 * median).clamp(1, 254).toDouble();
      final upper = (1.33 * median).clamp(lower + 1, 255).toDouble();
      final edges = cv.canny(blurred, lower, upper);
      try {
        final kernel = cv.getStructuringElement(cv.MORPH_RECT, (3, 3));
        final dilated = cv.dilate(edges, kernel);
        kernel.dispose();
        try {
          return _bestQuadFromEdges(dilated, w, h);
        } finally {
          dilated.dispose();
        }
      } finally {
        edges.dispose();
      }
    } finally {
      blurred.dispose();
    }
  }

  static List<cv.Point>? _findQuadAdaptive(cv.Mat src, int w, int h) {
    final blurred = cv.gaussianBlur(src, (5, 5), 0);
    try {
      final bin = cv.adaptiveThreshold(
        blurred,
        255,
        cv.ADAPTIVE_THRESH_GAUSSIAN_C,
        cv.THRESH_BINARY_INV,
        31,
        10,
      );
      final kernel = cv.getStructuringElement(cv.MORPH_RECT, (3, 3));
      final dilated = cv.dilate(bin, kernel);
      kernel.dispose();
      bin.dispose();
      try {
        return _bestQuadFromEdges(dilated, w, h);
      } finally {
        dilated.dispose();
      }
    } finally {
      blurred.dispose();
    }
  }

  /// Fallback when approxPoly rejects every contour (phone edges,
  /// non-convex glare blobs, held-at-angle cards): take the largest
  /// plausible contour's min-area rect. Still gated by area + side
  /// ratio, and the still-photo gate remains the final check.
  static List<cv.Point>? _findQuadFallback(cv.Mat src, int w, int h) {
    final blurred = cv.gaussianBlur(src, (5, 5), 0);
    try {
      final edges = cv.canny(blurred, 50, 150);
      try {
        final (contours, hierarchy) = cv.findContours(
          edges,
          cv.RETR_EXTERNAL,
          cv.CHAIN_APPROX_SIMPLE,
        );
        try {
          final frameArea = (w * h).toDouble();
          cv.VecPoint? bestContour;
          var bestArea = 0.0;
          for (var i = 0; i < contours.length; i++) {
            final contour = contours[i];
            final area = cv.contourArea(contour);
            final frac = area / frameArea;
            if (frac >= ScannerConfig.kFallbackMinAreaFrac &&
                frac <= ScannerConfig.kMaxCardAreaFrac &&
                area > bestArea) {
              bestArea = area;
              bestContour = contour;
            } else {
              contour.dispose();
            }
          }
          if (bestContour == null) return null;
          try {
            final rect = cv.minAreaRect(bestContour);
            final box = cv.boxPoints(rect);
            try {
              final pts = [
                for (var j = 0; j < 4; j++)
                  cv.Point(box[j].x.round(), box[j].y.round()),
              ];
              final ordered = _orderPoints(pts);
              if (!_sideRatiosOk(ordered)) return null;
              lastDiagnostics = DetectionDiagnostics(
                bestArea / frameArea,
                4,
                'fallback minAreaRect',
              );
              return ordered;
            } finally {
              box.dispose();
              rect.dispose();
            }
          } finally {
            bestContour.dispose();
          }
        } finally {
          contours.dispose();
          hierarchy.dispose();
        }
      } finally {
        edges.dispose();
      }
    } finally {
      blurred.dispose();
    }
  }

  static List<cv.Point>? _bestQuadFromEdges(cv.Mat edges, int w, int h) {
    final (contours, hierarchy) = cv.findContours(
      edges,
      cv.RETR_EXTERNAL,
      cv.CHAIN_APPROX_SIMPLE,
    );
    try {
      final frameArea = (w * h).toDouble();
      List<cv.Point>? best;
      var bestScore = -1.0;
      var bestAreaFrac = 0.0;
      var bestVerts = 0;
      var reason =
          'no contour with area in [${ScannerConfig.kMinCardAreaFrac}, ${ScannerConfig.kMaxCardAreaFrac}]';
      for (var i = 0; i < contours.length; i++) {
        final contour = contours[i];
        final area = cv.contourArea(contour);
        final areaFrac = area / frameArea;
        if (areaFrac > bestAreaFrac &&
            areaFrac <= ScannerConfig.kMaxCardAreaFrac) {
          bestAreaFrac = areaFrac;
        }
        if (area < ScannerConfig.kMinCardAreaFrac * frameArea) {
          contour.dispose();
          continue;
        }
        // Reject frame-border contours (whole-image edges) too.
        if (area > ScannerConfig.kMaxCardAreaFrac * frameArea) {
          contour.dispose();
          continue;
        }
        final peri = cv.arcLength(contour, true);
        // Multi-epsilon approx: real card outlines (rounded corners,
        // inner border, finger edges) often yield 5-7 verts at the
        // base epsilon. Measured on-device (RMX3760): a 0.63-area
        // contour reliably gave 7 verts at eps=0.025. Escalate eps
        // until 4 verts emerge; stop early when they do.
        cv.VecPoint? approx;
        for (final epsFrac in [0.025, 0.04, 0.06, 0.09]) {
          final cand = cv.approxPolyDP(contour, epsFrac * peri, true);
          if (approx != null) approx.dispose();
          approx = cand;
          if (cand.length == 4) break;
        }
        final approxPoly = approx!;
        try {
          if (approxPoly.length != 4) {
            if (areaFrac >= bestAreaFrac) {
              bestVerts = approxPoly.length;
              reason = 'approx verts=${approxPoly.length} (need 4)';
            }
            continue;
          }
          if (!cv.isContourConvex(approxPoly)) {
            reason = 'non-convex quad';
            continue;
          }
          final pts = [for (var j = 0; j < 4; j++) approxPoly[j]];
          final ordered = _orderPoints(pts);
          if (!_anglesOk(ordered)) {
            reason =
                'interior angle outside [${ScannerConfig.kMinInteriorAngleDeg}, ${ScannerConfig.kMaxInteriorAngleDeg}]';
            continue;
          }
          if (!_sideRatiosOk(ordered)) {
            reason =
                'side ratio outside [${ScannerConfig.kMinSideRatio}, ${ScannerConfig.kMaxSideRatio}]';
            continue;
          }
          final rect = _rectangularity(ordered);
          final score = area * rect;
          if (score > bestScore) {
            bestScore = score;
            best = ordered;
            bestVerts = 4;
            reason = 'ok';
          }
        } finally {
          approxPoly.dispose();
        }
        contour.dispose();
      }
      lastDiagnostics = DetectionDiagnostics(bestAreaFrac, bestVerts, reason);
      return best;
    } finally {
      contours.dispose();
      hierarchy.dispose();
    }
  }

  static List<cv.Point> _orderPoints(List<cv.Point> pts) {
    // TL = min(x+y), BR = max(x+y), TR = max(x-y), BL = min(x-y).
    var tl = pts.first, br = pts.first, tr = pts.first, bl = pts.first;
    for (final p in pts) {
      if (p.x + p.y < tl.x + tl.y) tl = p;
      if (p.x + p.y > br.x + br.y) br = p;
      if (p.x - p.y > tr.x - tr.y) tr = p;
      if (p.x - p.y < bl.x - bl.y) bl = p;
    }
    return [tl, tr, br, bl];
  }

  static bool _anglesOk(List<cv.Point> q) {
    for (var i = 0; i < 4; i++) {
      final a = q[i];
      final b = q[(i + 1) % 4];
      final c = q[(i + 2) % 4];
      final v1x = (a.x - b.x).toDouble();
      final v1y = (a.y - b.y).toDouble();
      final v2x = (c.x - b.x).toDouble();
      final v2y = (c.y - b.y).toDouble();
      final dot = v1x * v2x + v1y * v2y;
      final n1 = math.sqrt(v1x * v1x + v1y * v1y);
      final n2 = math.sqrt(v2x * v2x + v2y * v2y);
      if (n1 == 0 || n2 == 0) return false;
      final cos = (dot / (n1 * n2)).clamp(-1.0, 1.0);
      final deg = math.acos(cos) * 180 / math.pi;
      if (deg < ScannerConfig.kMinInteriorAngleDeg ||
          deg > ScannerConfig.kMaxInteriorAngleDeg) {
        return false;
      }
    }
    return true;
  }

  static double _len(cv.Point a, cv.Point b) {
    final dx = (a.x - b.x).toDouble();
    final dy = (a.y - b.y).toDouble();
    return math.sqrt(dx * dx + dy * dy);
  }

  static bool _sideRatiosOk(List<cv.Point> q) {
    final top = _len(q[0], q[1]);
    final right = _len(q[1], q[2]);
    final bottom = _len(q[3], q[2]);
    final left = _len(q[0], q[3]);
    bool ratioOk(double a, double b) {
      final r = a / b;
      return r >= ScannerConfig.kMinOppositeSideRatio &&
          r <= ScannerConfig.kMaxOppositeSideRatio;
    }

    if (!ratioOk(top, bottom) || !ratioOk(left, right)) return false;
    final sides = [top, right, bottom, left]..sort();
    final longShort = sides.last / sides.first;
    return longShort >= ScannerConfig.kMinSideRatio &&
        longShort <= ScannerConfig.kMaxSideRatio;
  }

  static double _rectangularity(List<cv.Point> q) {
    // 1.0 for a perfect rectangle; penalizes perspective distortion.
    final area = quadAreaFrac(q, 1, 1) * 1.0; // relative, unit frame
    final w = math.max(_len(q[0], q[1]), _len(q[3], q[2]));
    final h = math.max(_len(q[0], q[3]), _len(q[1], q[2]));
    final boxArea = w * h;
    if (boxArea <= 0) return 0;
    return (area / boxArea).clamp(0.0, 1.0);
  }

  static double quadAreaFrac(List<cv.Point> q, int w, int h) {
    var a = 0.0;
    for (var i = 0; i < 4; i++) {
      final p = q[i];
      final n = q[(i + 1) % 4];
      a += p.x * n.y - n.x * p.y;
    }
    return (a.abs() / 2) / (w * h);
  }

  /// Minimum normalized distance from any corner to any frame edge
  /// (separately for x and y). Logged for gate tuning.
  static (double, double) minEdgeMargins(List<cv.Point> q, int w, int h) {
    var mx = 1.0;
    var my = 1.0;
    for (final p in q) {
      final dx = math.min(p.x / w, 1 - p.x / w);
      final dy = math.min(p.y / h, 1 - p.y / h);
      if (dx < mx) mx = dx;
      if (dy < my) my = dy;
    }
    return (mx, my);
  }

  static bool _fullyInFrame(List<cv.Point> q, int w, int h) {
    // Evaluated in the full analysis (sensor) frame: the still-photo
    // re-detection runs on the same sensor frame, so "fully in
    // frame" must mean corners inside the sensor frame, not inside
    // the portrait preview crop (measured on-device RMX3760: card
    // fully visible on screen yet F failed under crop evaluation —
    // the preview texture is rotated by the platform, so landscape
    // crop math does not describe what's visible).
    final (mx, my) = minEdgeMargins(q, w, h);
    return mx >= ScannerConfig.kEdgeMarginFrac &&
        my >= ScannerConfig.kEdgeMarginFrac;
  }

  static bool _shapeOk(List<cv.Point> q) => _anglesOk(q) && _sideRatiosOk(q);

  /// Phase 1 refinement: looks for a slightly larger card-shaped contour
  /// that fully contains [chosenQuad] (outer card edge rather than an inner
  /// border/frame). Area must be within [1.0, 1.25x] of the chosen quad,
  /// same aspect ratio bounds, and pass angle/side-ratio checks.
  static List<cv.Point>? _findOuterContour(
    cv.Mat src,
    int w,
    int h,
    List<cv.Point> chosenQuad,
  ) {
    final chosenArea = quadAreaFrac(chosenQuad, w, h);
    final minAreaPx = chosenArea * 1.0 * (w * h);
    final maxAreaPx = chosenArea * 1.25 * (w * h);

    final blurred = cv.gaussianBlur(src, (5, 5), 0);
    List<cv.Point>? result;
    try {
      final median = _median(blurred);
      final lower = (0.66 * median).clamp(1, 254).toDouble();
      final upper = (1.33 * median).clamp(lower + 1, 255).toDouble();
      final edges = cv.canny(blurred, lower, upper);
      try {
        final kernel = cv.getStructuringElement(cv.MORPH_RECT, (3, 3));
        final dilated = cv.dilate(edges, kernel);
        kernel.dispose();
        try {
          final (contours, hierarchy) = cv.findContours(
            dilated,
            cv.RETR_EXTERNAL,
            cv.CHAIN_APPROX_SIMPLE,
          );
          try {
            for (var i = 0; i < contours.length; i++) {
              final contour = contours[i];
              final area = cv.contourArea(contour);
              if (area < minAreaPx || area > maxAreaPx) {
                contour.dispose();
                continue;
              }
              final peri = cv.arcLength(contour, true);
              cv.VecPoint? approx;
              for (final epsFrac in [0.025, 0.04, 0.06, 0.09]) {
                if (approx != null) approx.dispose();
                approx = cv.approxPolyDP(contour, epsFrac * peri, true);
                if (approx.length == 4) break;
              }
              if (approx == null || approx.length != 4) {
                approx?.dispose();
                contour.dispose();
                continue;
              }
              final pts = [for (var j = 0; j < 4; j++) approx[j]];
              final ordered = _orderPoints(pts);
              try {
                if (!cv.isContourConvex(approx)) continue;
                if (!_anglesOk(ordered)) continue;
                if (!_sideRatiosOk(ordered)) continue;
                if (!_containsQuad(ordered, chosenQuad)) continue;
                // Prefer the larger area (closer to true outer edge).
                final resultArea = result == null
                    ? -1.0
                    : quadAreaFrac(result, w, h) * (w * h);
                if (area > resultArea) {
                  result = ordered;
                }
              } finally {
                approx.dispose();
              }
              contour.dispose();
            }
          } finally {
            contours.dispose();
            hierarchy.dispose();
          }
        } finally {
          dilated.dispose();
        }
      } finally {
        edges.dispose();
      }
    } finally {
      blurred.dispose();
    }
    return result;
  }

  /// Checks whether [outer] (convex quad) fully contains [inner] (convex
  /// quad): all 4 corners of [inner] must lie inside [outer].
  static bool _containsQuad(List<cv.Point> outer, List<cv.Point> inner) {
    for (final p in inner) {
      if (!_pointInConvexQuad(p, outer)) return false;
    }
    return true;
  }

  /// Ray/cross-product test: is [p] inside convex quad [q]? Handles both
  /// clockwise and counter-clockwise winding.
  static bool _pointInConvexQuad(cv.Point p, List<cv.Point> q) {
    var signedArea = 0.0;
    for (var i = 0; i < 4; i++) {
      final a = q[i];
      final b = q[(i + 1) % 4];
      signedArea += (a.x * b.y - b.x * a.y);
    }
    final clockwise = signedArea < 0;
    for (var i = 0; i < 4; i++) {
      final a = q[i];
      final b = q[(i + 1) % 4];
      final cross = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x);
      if (clockwise) {
        if (cross > 0) return false;
      } else {
        if (cross < 0) return false;
      }
    }
    return true;
  }

  static double _median(cv.Mat gray) {
    // Sampled median: every 16th pixel is plenty for adaptive Canny
    // thresholds and avoids materializing the whole Mat per frame.
    final rows = gray.toList();
    final vals = <int>[];
    var i = 0;
    for (final row in rows) {
      for (final v in row) {
        if ((i++ & 15) == 0) vals.add(v.round());
      }
    }
    if (vals.isEmpty) return 127;
    vals.sort();
    return vals[vals.length ~/ 2].toDouble();
  }

  static cv.Mat _warpGray(cv.Mat src, List<cv.Point> quad, int w, int h) {
    final outW = ScannerConfig.kWarpWidth;
    final outH = (outW * 1.397).round();
    final dst = cv.VecPoint.fromList([
      cv.Point(0, 0),
      cv.Point(outW - 1, 0),
      cv.Point(outW - 1, outH - 1),
      cv.Point(0, outH - 1),
    ]);
    final srcPts = cv.VecPoint.fromList(quad);
    final m = cv.getPerspectiveTransform(srcPts, dst);
    srcPts.dispose();
    dst.dispose();
    final warped = cv.warpPerspective(src, m, (outW, outH));
    m.dispose();
    return warped;
  }

  /// (sharpness = variance of Laplacian, mean luma, glare fraction)
  /// Computed natively (meanStdDev / threshold+countNonZero) so the
  /// live path never materializes warped Mats into Dart lists.
  static (double, double, double) _qualityStats(cv.Mat gray252) {
    // ddepth as int: CV_32F = 5 (verified in dartcv4 MatType).
    final lap = cv.laplacian(gray252, cv.MatType.CV_32F, ksize: 3);
    var sharp = 0.0;
    try {
      final (_, stddev) = cv.meanStdDev(lap);
      sharp = stddev.val1 * stddev.val1;
      stddev.dispose();
    } finally {
      lap.dispose();
    }

    final (meanScalar, _) = cv.meanStdDev(gray252);
    final meanLuma = meanScalar.val1;
    meanScalar.dispose();

    // Glare: fraction of pixels >= 250 via native threshold + count.
    final (_, glareMask) = cv.threshold(gray252, 249, 255, cv.THRESH_BINARY);
    final glareCount = cv.countNonZero(glareMask);
    glareMask.dispose();
    final total = gray252.rows * gray252.cols;
    final glareFrac = total == 0 ? 1.0 : glareCount / total;
    return (sharp, meanLuma, glareFrac);
  }
}
