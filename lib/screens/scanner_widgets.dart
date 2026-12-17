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

class ScannerToast extends StatelessWidget {
  final String text;
  final bool isError;

  const ScannerToast({super.key, required this.text, this.isError = false});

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
  final CardModel? card;
  final List<CardModel> candidates;
  final CardModel? selectedCard;
  final ScanConfidence confidence;
  final VoidCallback onConfirm;
  final VoidCallback onScanAgain;
  final VoidCallback onSearchManually;
  final VoidCallback onCancel;
  final ValueChanged<CardModel> onSelect;
  final bool saving;
  final Widget? capturedPhoto;

  const ScannerMatchPanel({
    super.key,
    required this.card,
    this.candidates = const [],
    this.selectedCard,
    required this.confidence,
    required this.onConfirm,
    required this.onScanAgain,
    required this.onSearchManually,
    required this.onCancel,
    required this.onSelect,
    this.saving = false,
    this.capturedPhoto,
  });

  @override
  Widget build(BuildContext context) {
    final options = (candidates.isEmpty ? <CardModel>[?card] : candidates)
        .take(5)
        .toList();
    final selected = selectedCard ?? card;
    final title = selected == null
        ? 'Not sure — choose a card'
        : switch (confidence) {
            ScanConfidence.high => 'Strong match',
            ScanConfidence.medium => 'Not sure — check these matches',
            ScanConfidence.low => 'Not sure',
          };

    return GestureDetector(
      onVerticalDragEnd: (details) {
        if (!saving &&
            details.primaryVelocity != null &&
            details.primaryVelocity! > 280) {
          onCancel();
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
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.78,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
              child: Column(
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
                  Text(
                    title,
                    style: AppTheme.title
                        .r(context)
                        .copyWith(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  if (selected != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      '${selected.displayName} · ${selected.setName} · #${selected.number}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.subhead.r(context),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (capturedPhoto != null)
                        _thumbnail(capturedPhoto!, 'Your scan'),
                      if (capturedPhoto != null && selected != null)
                        const SizedBox(width: 18),
                      if (selected != null)
                        _thumbnail(
                          CardFace(
                            card: selected,
                            variant: CardVariant.defaultFor(selected),
                            foilIntensity: 0,
                            offlineOnly: false,
                          ),
                          'Candidate',
                        ),
                    ],
                  ),
                  if (options.isNotEmpty &&
                      (options.length > 1 || selected == null)) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'Other possible matches',
                      style: AppTheme.caption,
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 118,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: options.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, index) {
                          final candidate = options[index];
                          final isSelected = candidate.id == selected?.id;
                          return GestureDetector(
                            onTap: saving ? null : () => onSelect(candidate),
                            child: Container(
                              width: 76,
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: context.rc(AppTheme.elevatedSurface),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: isSelected
                                      ? context.rc(AppTheme.actionBlue)
                                      : context.rc(AppTheme.separator),
                                  width: isSelected ? 2 : 1,
                                ),
                              ),
                              child: Column(
                                children: [
                                  Expanded(
                                    child: CardFace(
                                      card: candidate,
                                      variant: CardVariant.defaultFor(
                                        candidate,
                                      ),
                                      foilIntensity: 0,
                                      offlineOnly: false,
                                    ),
                                  ),
                                  Text(
                                    candidate.number,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTheme.caption.r(context),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  CupertinoButton(
                    color: context.rc(AppTheme.actionBlue),
                    borderRadius: BorderRadius.circular(15),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    onPressed: saving || selected == null ? null : onConfirm,
                    child: Text(
                      saving ? 'Saving…' : 'Confirm match',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: CupertinoButton(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          onPressed: saving ? null : onScanAgain,
                          child: const Text('Scan again'),
                        ),
                      ),
                      Expanded(
                        child: CupertinoButton(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          onPressed: saving ? null : onSearchManually,
                          child: const Text('Search manually'),
                        ),
                      ),
                    ],
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    onPressed: saving ? null : onCancel,
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _thumbnail(Widget image, String label) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 72,
          height: 100,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: image,
          ),
        ),
        const SizedBox(height: 4),
        Text(label, style: AppTheme.caption),
      ],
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
