import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';
import '../models/card_model.dart';

/// Dynamic foil rendering (plan §5): one base image, every finish.
///
/// The finish is a blend-mode overlay driven by [tilt] (drag position
/// mapped to -1..1). Rather than storing a photo per variant we layer
/// gradients + a repeating sparkle/pattern painter over the artwork at
/// 60fps with zero I/O:
///
/// - normal       -> clean matte image
/// - holo         -> rainbow sheen masked to the art box + sparkles
/// - reverse      -> sheen on the frame, clean art box
/// - pokeball     -> tiled translucent Poké Ball watermark + radial sheen
/// - masterball   -> tiled Master Ball watermark, pink/purple metallic
/// - firstEdition -> diagonal gold sheen + 1st Edition banner tint
class FoilOverlay extends StatelessWidget {
  final CardVariant variant;

  /// -1 (left) .. 1 (right); shifts the sheen like tilting the card.
  final double tilt;

  /// Strength of the foil layer, 0..1 (detail screen uses 1, grid 0.55).
  final double intensity;

  final Widget child;

  const FoilOverlay({
    super.key,
    required this.variant,
    required this.child,
    this.tilt = 0,
    this.intensity = 1,
  });

  @override
  Widget build(BuildContext context) {
    if (variant == CardVariant.normal || intensity <= 0) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _FoilPainter(variant, tilt, intensity),
            ),
          ),
        ),
      ],
    );
  }
}

class _FoilPainter extends CustomPainter {
  final CardVariant variant;
  final double tilt;
  final double intensity;

  _FoilPainter(this.variant, this.tilt, this.intensity);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final t = tilt.clamp(-1.0, 1.0);
    final shift = t * size.width * 0.6;

    switch (variant) {
      case CardVariant.normal:
        break;
      case CardVariant.holo:
        _sheen(canvas, rect, _holoColors, artBoxOnly: true, shift: shift);
        _sparkles(canvas, size, count: 42, alpha: 0.5 * intensity, seed: 7);
      case CardVariant.reverse:
        _sheen(canvas, rect, _silverColors, artBoxOnly: false, shift: shift);
        _frameMask(canvas, size);
        _sparkles(canvas, size, count: 26, alpha: 0.35 * intensity, seed: 11);
      case CardVariant.pokeball:
        _pattern(canvas, size, master: false);
        _sheen(canvas, rect, _holoColors, artBoxOnly: false, shift: shift);
      case CardVariant.masterball:
        _pattern(canvas, size, master: true);
        _sheen(canvas, rect, _masterColors, artBoxOnly: false, shift: shift);
        _sparkles(canvas, size, count: 30, alpha: 0.4 * intensity, seed: 3);
      case CardVariant.firstEdition:
        _sheen(canvas, rect, _goldColors, artBoxOnly: false, shift: shift);
        _firstEditionBanner(canvas, size);
    }
  }

  static const _holoColors = [
    Color(0x66B388FF),
    Color(0x6699E5FF),
    Color(0x66FFE29A),
    Color(0x66FF9DE2),
    Color(0x66B388FF),
  ];
  static const _silverColors = [
    Color(0x55FFFFFF),
    Color(0x5599C2FF),
    Color(0x55D6D6DE),
    Color(0x55FFFFFF),
  ];
  static const _masterColors = [
    Color(0x77FF6EC7),
    Color(0x77B388FF),
    Color(0x7766E0FF),
    Color(0x77FF6EC7),
  ];
  static const _goldColors = [
    Color(0x66FFD60A),
    Color(0x66FFB340),
    Color(0x66FFF3B0),
    Color(0x66FFD60A),
  ];

  /// Diagonal rainbow beam. With [artBoxOnly] the beam is clipped to the
  /// artwork window (approx. top 8%..62% of the card), like real holofoil.
  void _sheen(Canvas canvas, Rect rect, List<Color> colors,
      {required bool artBoxOnly, required double shift}) {
    final region = artBoxOnly
        ? Rect.fromLTRB(rect.left + rect.width * 0.07,
            rect.top + rect.height * 0.08, rect.right - rect.width * 0.07,
            rect.height * 0.62)
        : rect;
    final fade = (0.55 * intensity).clamp(0.0, 1.0);
    final paint = Paint()
      ..blendMode = BlendMode.overlay
      ..shader = LinearGradient(
        colors: [for (final c in colors) c.withValues(alpha: c.a * fade * 2)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        transform: _ShiftTransform(shift / math.max(1, region.width)),
      ).createShader(region);
    canvas.drawRect(region, paint);
  }

  /// Reverse holo: clear the art box back to the clean image.
  void _frameMask(Canvas canvas, Size size) {
    final art = Rect.fromLTRB(size.width * 0.07, size.height * 0.08,
        size.width * 0.93, size.height * 0.62);
    final paint = Paint()
      ..blendMode = BlendMode.dstOut
      ..color = Color(0xFF000000).withValues(alpha: 0.85 * intensity);
    canvas.drawRect(art, paint);
  }

  /// Deterministic glitter — same star field on every frame (no flicker).
  void _sparkles(Canvas canvas, Size size,
      {required int count, required double alpha, required int seed}) {
    final rand = math.Random(seed);
    final paint = Paint()
      ..blendMode = BlendMode.screen
      ..color = const Color(0xFFFFFFFF).withValues(alpha: alpha * 0.8);
    for (var i = 0; i < count; i++) {
      final x = rand.nextDouble() * size.width;
      final y = rand.nextDouble() * size.height;
      final r = 0.8 + rand.nextDouble() * 1.8;
      canvas.drawCircle(Offset(x, y), r, paint);
    }
  }

  /// Tiled translucent Poké Ball / Master Ball watermark (151-style).
  void _pattern(Canvas canvas, Size size, {required bool master}) {
    final cell = size.width / 4;
    final ballPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = (master ? AppTheme.systemPink : AppTheme.systemRed)
          .withValues(alpha: 0.20 * intensity);
    final fillPaint = Paint()
      ..color = (master ? AppTheme.systemPurple : const Color(0xFFFF3B30))
          .withValues(alpha: 0.08 * intensity);
    for (var row = 0; row * cell < size.height + cell; row++) {
      for (var col = -1; col * cell < size.width + cell; col++) {
        final cx = col * cell + cell / 2 + (row.isOdd ? cell / 2 : 0);
        final cy = row * cell + cell / 2;
        final r = cell * 0.32;
        final center = Offset(cx, cy);
        canvas.drawCircle(center, r, fillPaint);
        canvas.drawCircle(center, r, ballPaint);
        canvas.drawLine(Offset(cx - r, cy), Offset(cx + r, cy), ballPaint);
        canvas.drawCircle(center, r * 0.28, ballPaint);
      }
    }
  }

  void _firstEditionBanner(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(0, size.height * 0.10, size.width, 18);
    final paint = Paint()
      ..color = AppTheme.systemYellow.withValues(alpha: 0.75 * intensity);
    canvas.drawRect(rect, paint);
    final text = TextPainter(
      text: TextSpan(
        text: '1ST EDITION',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 2,
          color: const Color(0xFF1A1A1C).withValues(alpha: intensity),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width);
    text.paint(
        canvas,
        Offset((size.width - text.width) / 2,
            rect.top + (rect.height - text.height) / 2));
  }

  @override
  bool shouldRepaint(_FoilPainter old) =>
      old.variant != variant || old.tilt != tilt || old.intensity != intensity;
}

class _ShiftTransform extends GradientTransform {
  final double fraction;
  const _ShiftTransform(this.fraction);

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * fraction, 0, 0);
}

/// Interactive card face: drag to tilt the foil (plan §5). Used on the
/// detail screen; the grid uses a static [FoilOverlay].
class TiltCard extends StatefulWidget {
  final CardVariant variant;
  final Widget child;
  final double borderRadius;

  const TiltCard({
    super.key,
    required this.variant,
    required this.child,
    this.borderRadius = 18,
  });

  @override
  State<TiltCard> createState() => _TiltCardState();
}

class _TiltCardState extends State<TiltCard> {
  double _tilt = 0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onPanUpdate: (details) {
        setState(() {
          _tilt = (_tilt + details.delta.dx / 140).clamp(-1.0, 1.0);
        });
      },
      onPanEnd: (_) => setState(() => _tilt = 0),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        transform: Matrix4.identity()
          ..setEntry(3, 2, 0.0012)
          ..rotateY(_tilt * 0.28)
          ..rotateX(-_tilt * 0.06),
        transformAlignment: Alignment.center,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          child:
              FoilOverlay(variant: widget.variant, tilt: _tilt, child: widget.child),
        ),
      ),
    );
  }
}
