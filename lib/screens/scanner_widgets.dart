import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;

import '../core/app_colors.dart';
import '../core/app_theme.dart';
import '../models/card_model.dart';
import '../scanner/art_cropper.dart';
import '../scanner/card_recognizer.dart';
import '../scanner/preview_mapping.dart';
import '../scanner/scan_controller.dart';
import '../scanner/scanner_config.dart';
import '../widgets/card_face.dart';

const _cyan = Color(0xFF29D3E6);
const _green = Color(0xFF2E9E5B);
const _amber = Color(0xFFFFC107);

class ScannerModePill extends StatelessWidget {
  const ScannerModePill({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: AppTheme.surface.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppTheme.separator, width: 0.5),
      ),
      child: const Text(
        'Mode: Art Recognition (Visual Match)',
        style: AppTheme.caption,
      ),
    );
  }
}

class ScannerStatusBadge extends StatelessWidget {
  final String text;
  final ScanState state;

  const ScannerStatusBadge({
    super.key,
    required this.text,
    required this.state,
  });

  Color get _fill => switch (state) {
    ScanState.locking => const Color(0xFFFFF3C4),
    ScanState.capturing ||
    ScanState.recognizing ||
    ScanState.showingResult => const Color(0xFFDDF7EC),
    _ => const Color(0xFFDFF9FC),
  };

  Color get _foreground => switch (state) {
    ScanState.locking => const Color(0xFF7A5700),
    ScanState.capturing ||
    ScanState.recognizing ||
    ScanState.showingResult => const Color(0xFF125E39),
    _ => AppTheme.textPrimary,
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: _fill,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: state == ScanState.capturing || state == ScanState.recognizing
              ? _cyan
              : AppTheme.separator,
          width: state == ScanState.capturing || state == ScanState.recognizing
              ? 1
              : 0.5,
        ),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTheme.caption.copyWith(
          color: _foreground,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class ScannerCaptureButton extends StatelessWidget {
  final VoidCallback? onPressed;

  const ScannerCaptureButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Opacity(
      opacity: enabled ? 1 : 0.4,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size(44, 44),
        borderRadius: BorderRadius.circular(12),
        color: AppTheme.surface.withValues(alpha: 0.92),
        onPressed: onPressed,
        child: const Icon(
          CupertinoIcons.viewfinder,
          size: 24,
          color: AppTheme.brandIndigo,
        ),
      ),
    );
  }
}

class ScannerArtworkCallout extends StatelessWidget {
  final double? similarity;

  const ScannerArtworkCallout({super.key, required this.similarity});

  @override
  Widget build(BuildContext context) {
    final percentage = similarity == null
        ? null
        : (similarity!.clamp(0.0, 1.0) * 100).round();
    return Container(
      constraints: const BoxConstraints(maxWidth: 190),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.surface.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _cyan, width: 1),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Matching artwork pattern...',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
            ),
          ),
          if (percentage != null) ...[
            const SizedBox(height: 2),
            Text(
              '$percentage% Confidence',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: _green,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class ScannerToast extends StatelessWidget {
  final String text;
  final bool isError;

  const ScannerToast({
    super.key,
    required this.text,
    this.isError = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.surface.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: isError ? const Color(0xFFE53935) : AppTheme.separator,
          width: 0.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isError
                ? CupertinoIcons.exclamationmark_circle_fill
                : CupertinoIcons.check_mark_circled_solid,
            size: 16,
            color: isError ? const Color(0xFFE53935) : _green,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.caption.copyWith(
                color: AppTheme.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ScannerMatchPanel extends StatelessWidget {
  final CardModel card;
  final ScanConfidence confidence;
  final double? similarity;
  final VoidCallback onAdd;
  final VoidCallback onScanNext;
  final bool saving;
  final bool saved;
  final double? marketUsd;
  final bool priceLoading;
  final Widget? capturedPhoto;

  const ScannerMatchPanel({
    super.key,
    required this.card,
    required this.confidence,
    required this.similarity,
    required this.onAdd,
    required this.onScanNext,
    this.saving = false,
    this.saved = false,
    this.marketUsd,
    this.priceLoading = false,
    this.capturedPhoto,
  });

  @override
  Widget build(BuildContext context) {
    final number = card.number.trim();
    final setName = card.setName.trim();
    final subtitle = number.isEmpty
        ? setName
        : setName.isEmpty
        ? number
        : '$number ($setName)';
    final metaParts = <String>[
      if (card.artist.trim().isNotEmpty) 'Artist: ${card.artist.trim()}',
      if (card.rarity.trim().isNotEmpty) 'Rarity: ${card.rarity.trim()}',
    ];
    final percentage = similarity == null
        ? null
        : (similarity!.clamp(0.0, 1.0) * 100).round();
    final medium = confidence == ScanConfidence.medium;

    final marketLine = priceLoading
        ? 'Market value: loading…'
        : marketUsd == null
        ? 'Market value: not available'
        : 'Market value: \$${marketUsd!.toStringAsFixed(2)}';

    Widget buildImageColumn(Widget image, String label) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 96,
            child: AspectRatio(
              aspectRatio: 0.716,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: image,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: AppTheme.caption,
          ),
        ],
      );
    }

    final matchedCardWidget = CardFace(
      card: card,
      variant: CardVariant.defaultFor(card),
      foilIntensity: 0,
      offlineOnly: false,
    );

    return GestureDetector(
      onVerticalDragEnd: (details) {
        if (!saving &&
            details.primaryVelocity != null &&
            details.primaryVelocity! > 280) {
          onScanNext();
        }
      },
      child: Container(
        decoration: BoxDecoration(
          color: context.rc(AppTheme.surface),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x40000000),
              blurRadius: 20,
              offset: Offset(0, -4),
            ),
          ],
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: context.rc(AppTheme.hairline),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'MATCH FOUND:',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: CupertinoColors.secondaryLabel,
                    letterSpacing: 0.9,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  card.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.title.r(context).copyWith(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.subhead.r(context),
                  ),
                ],
                if (metaParts.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    metaParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.caption.r(context),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  marketLine,
                  style: AppTheme.priceStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: context.rc(AppTheme.actionBlue),
                  ),
                ),
                if (percentage != null) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: medium
                            ? CupertinoDynamicColor.resolve(const CupertinoDynamicColor.withBrightness(color: Color(0xFFFFF3C4), darkColor: Color(0xFF3A2E0A)), context)
                            : CupertinoDynamicColor.resolve(const CupertinoDynamicColor.withBrightness(color: Color(0xFFE2F6EA), darkColor: Color(0xFF133822)), context),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.check_mark_circled_solid,
                            size: 14,
                            color: medium ? _amber : context.rc(AppTheme.successGreen),
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              medium
                                  ? 'Art Match: $percentage% (Check)'
                                  : 'Art Match: $percentage% (Visual Signature)',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: medium
                                    ? const Color(0xFF7A5700)
                                    : context.rc(AppTheme.successGreen),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                if (capturedPhoto != null)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      buildImageColumn(capturedPhoto!, 'Your scan'),
                      const SizedBox(width: 20),
                      buildImageColumn(matchedCardWidget, 'Matched'),
                    ],
                  )
                else
                  Center(
                    child: buildImageColumn(matchedCardWidget, 'Matched'),
                  ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: context.rc(AppTheme.elevatedSurface),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        CupertinoIcons.info_circle_fill,
                        size: 15,
                        color: context.rc(AppTheme.actionBlue),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Searching database by illustration & visual features, ignoring text/names.',
                          style: AppTheme.caption.r(context),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: CupertinoButton(
                        color: context.rc(AppTheme.actionBlue),
                        borderRadius: BorderRadius.circular(15),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        onPressed: saving ? null : onAdd,
                        child: const Text(
                          'Add to collection',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: CupertinoButton(
                        color: context.rc(AppTheme.elevatedSurface),
                        borderRadius: BorderRadius.circular(15),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        onPressed: saving ? null : onScanNext,
                        child: Text(
                          saving ? 'Saving…' : 'Scan next',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: context.rc(AppTheme.textPrimary),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ScannerViewfinderGeometry {
  static final ({double x0, double y0, double x1, double y1})
  _standardArtBounds = _measureStandardArtBounds();

  /// Maps normalized analysis points onto the preview.
  ///
  /// [CameraPreview] already rotates the texture to portrait and
  /// letterboxes it (contain) inside its aspect-ratio box, so the
  /// overlay must use contain math with NO extra sensor rotation.
  /// Applying cover + a second rotation shifted the box by half a
  /// card (the "half-scanned" bug).
  static List<Offset> mappedQuad({
    required List<Offset> normalizedQuad,
    required int analysisW,
    required int analysisH,
    required Size size,
    required int sensorOrientation,
  }) {
    final w = analysisW > 0 ? analysisW : ScannerConfig.kLiveAnalysisWidth;
    final h = analysisH > 0 ? analysisH : ScannerConfig.kLiveAnalysisWidth;
    return [
      for (final point in normalizedQuad)
        Offset(
          PreviewMapping.previewPointFit(
            normX: point.dx,
            normY: point.dy,
            analysisW: w,
            analysisH: h,
            boxW: size.width,
            boxH: size.height,
            cover: false,
            sensorOrientation: 0,
          ).x,
          PreviewMapping.previewPointFit(
            normX: point.dx,
            normY: point.dy,
            analysisW: w,
            analysisH: h,
            boxW: size.width,
            boxH: size.height,
            cover: false,
            sensorOrientation: 0,
          ).y,
        ),
    ];
  }

  static List<Offset> defaultGuide(Size size) {
    var width = size.width * 0.75;
    var height = width / 0.716;
    if (height > size.height * 0.72) {
      height = size.height * 0.72;
      width = height * 0.716;
    }
    final left = (size.width - width) / 2;
    final top = (size.height - height) / 2;
    return [
      Offset(left, top),
      Offset(left + width, top),
      Offset(left + width, top + height),
      Offset(left, top + height),
    ];
  }

  static List<Offset> artworkPolygon(List<Offset> quad) {
    final bounds = _standardArtBounds;
    return [
      _bilinear(quad, bounds.x0, bounds.y0),
      _bilinear(quad, bounds.x1, bounds.y0),
      _bilinear(quad, bounds.x1, bounds.y1),
      _bilinear(quad, bounds.x0, bounds.y1),
    ];
  }

  static Offset _bilinear(List<Offset> quad, double u, double v) {
    final top = Offset.lerp(quad[0], quad[1], u)!;
    final bottom = Offset.lerp(quad[3], quad[2], u)!;
    return Offset.lerp(top, bottom, v)!;
  }

  static ({double x0, double y0, double x1, double y1})
  _measureStandardArtBounds() {
    const width = 252;
    const height = 352;
    final values = <int>[];
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        values.addAll([x, y, 0]);
      }
    }
    final source = cv.Mat.fromList(height, width, cv.MatType.CV_16UC3, values);
    final crop = ArtCropper.cropArt(source, ArtLayout.standard);
    try {
      var minX = width;
      var minY = height;
      var maxX = -1;
      var maxY = -1;
      final rows = crop.toList();
      for (var y = 0; y < rows.length; y++) {
        final row = rows[y];
        for (var x = 0; x < row.length; x += 3) {
          final px = row[x].toInt();
          final py = row[x + 1].toInt();
          if (px < minX) minX = px;
          if (px > maxX) maxX = px;
          if (py < minY) minY = py;
          if (py > maxY) maxY = py;
        }
      }
      return (
        x0: minX / width,
        y0: minY / height,
        x1: (maxX + 1) / width,
        y1: (maxY + 1) / height,
      );
    } finally {
      crop.dispose();
      source.dispose();
    }
  }
}

class ScannerViewfinderPainter extends CustomPainter {
  final List<Offset>? quad;
  final ScanState state;
  final double progress;

  const ScannerViewfinderPainter({
    required this.quad,
    required this.state,
    required this.progress,
  });

  Color get _bracketColor => switch (state) {
    ScanState.locking => _amber,
    ScanState.capturing ||
    ScanState.recognizing ||
    ScanState.showingResult => _cyan,
    _ => const Color(0xFFFFFFFF),
  };

  @override
  void paint(Canvas canvas, Size size) {
    final points = quad ?? ScannerViewfinderGeometry.defaultGuide(size);
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = _bracketColor.withValues(alpha: 0.28);
    final path = Path()
      ..moveTo(points[0].dx, points[0].dy)
      ..lineTo(points[1].dx, points[1].dy)
      ..lineTo(points[2].dx, points[2].dy)
      ..lineTo(points[3].dx, points[3].dy)
      ..close();
    canvas.drawPath(path, outline);

    final bracketPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = _bracketColor;
    const arm = 22.0;
    for (var i = 0; i < 4; i++) {
      final point = points[i];
      final first = points[(i + 1) % 4];
      final second = points[(i + 3) % 4];
      final firstVector = (first - point).normalize();
      final secondVector = (second - point).normalize();
      final bracket = Path()
        ..moveTo(
          point.dx + firstVector.dx * arm,
          point.dy + firstVector.dy * arm,
        )
        ..lineTo(point.dx, point.dy)
        ..lineTo(
          point.dx + secondVector.dx * arm,
          point.dy + secondVector.dy * arm,
        );
      canvas.drawPath(bracket, bracketPaint);
    }

    if (state == ScanState.capturing || state == ScanState.recognizing) {
      final art = ScannerViewfinderGeometry.artworkPolygon(points);
      final highlight = Path()
        ..moveTo(art[0].dx, art[0].dy)
        ..lineTo(art[1].dx, art[1].dy)
        ..lineTo(art[2].dx, art[2].dy)
        ..lineTo(art[3].dx, art[3].dy)
        ..close();
      canvas.drawPath(
        highlight,
        Paint()
          ..style = PaintingStyle.fill
          ..color = _cyan.withValues(alpha: 0.12),
      );
      canvas.drawPath(
        highlight,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = _cyan.withValues(alpha: 0.9),
      );
      _drawMesh(canvas, art);
    }

    if (state == ScanState.locking) {
      final center =
          points.fold<Offset>(Offset.zero, (sum, point) => sum + point) / 4;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: 22),
        -math.pi / 2,
        math.pi * 2 * progress.clamp(0.0, 1.0),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = _amber,
      );
    }
  }

  void _drawMesh(Canvas canvas, List<Offset> polygon) {
    final points = <Offset>[];
    for (var row = 0; row < 4; row++) {
      for (var col = 0; col < 4; col++) {
        points.add(
          ScannerViewfinderGeometry._bilinear(polygon, col / 3, row / 3),
        );
      }
    }
    final meshPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = _cyan.withValues(alpha: 0.38);
    for (var row = 0; row < 4; row++) {
      canvas.drawLine(points[row * 4], points[row * 4 + 3], meshPaint);
    }
    for (var col = 0; col < 4; col++) {
      canvas.drawLine(points[col], points[12 + col], meshPaint);
    }
    final dotPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = _cyan.withValues(alpha: 0.75);
    for (final point in points) {
      canvas.drawCircle(point, 1.7, dotPaint);
    }
  }

  @override
  bool shouldRepaint(ScannerViewfinderPainter old) =>
      old.quad != quad || old.state != state || old.progress != progress;
}

extension on Offset {
  Offset normalize() {
    final length = distance;
    if (length == 0) return Offset.zero;
    return this / length;
  }
}
