import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';
import '../models/card_model.dart';
import 'foil_overlay.dart';

/// Minimalist Pokémon Trading Card graphic as seen in the Figma designs:
///  - Concentric circular orbital rings behind the card
///  - Clean white trading card with rounded corners, subtle shadow
///  - Element type symbol centered above a bold 3-digit collector number
///  - Foil overlay support for holographic finishes
class MinimalTradingCard extends StatelessWidget {
  final CardModel card;
  final CardVariant variant;
  final double cardWidth;
  final double cardHeight;
  final bool showOrbits;
  final double orbitRadius;

  const MinimalTradingCard({
    super.key,
    required this.card,
    this.variant = CardVariant.normal,
    this.cardWidth = 140,
    this.cardHeight = 196,
    this.showOrbits = false,
    this.orbitRadius = 220,
  });

  String get _threeDigitNumber {
    final digits = card.normalizedNumber.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return card.normalizedNumber;
    return digits.padLeft(3, '0');
  }

  @override
  Widget build(BuildContext context) {
    final element = ElementColors.forCard(card.cleanName);
    final radius = (cardWidth * 0.11).clamp(6.0, 16.0);

    final cardContent = Container(
      width: cardWidth,
      height: cardHeight,
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1A000000),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: FoilOverlay(
          variant: variant,
          intensity: 0.85,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Element Icon
              Icon(
                element.icon,
                size: cardWidth * 0.28,
                color: element.accent,
              ),
              SizedBox(height: cardHeight * 0.08),
              // Padded collector number
              Text(
                _threeDigitNumber,
                style: TextStyle(
                  fontFamily: '.SF Pro Display',
                  fontSize: cardWidth * 0.16,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.5,
                  color: AppTheme.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (!showOrbits) {
      return cardContent;
    }

    return SizedBox(
      width: orbitRadius * 2,
      height: orbitRadius * 2,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size(orbitRadius * 2, orbitRadius * 2),
            painter: _ConcentricOrbitsPainter(
              color: element.accent.withValues(alpha: 0.18),
            ),
          ),
          cardContent,
        ],
      ),
    );
  }
}

class _ConcentricOrbitsPainter extends CustomPainter {
  final Color color;

  const _ConcentricOrbitsPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    final maxR = size.width / 2;
    // 3 subtle concentric rings
    canvas.drawCircle(center, maxR * 0.96, paint);
    canvas.drawCircle(center, maxR * 0.72, paint);
    canvas.drawCircle(center, maxR * 0.48, paint);
  }

  @override
  bool shouldRepaint(_ConcentricOrbitsPainter oldDelegate) =>
      oldDelegate.color != color;
}
