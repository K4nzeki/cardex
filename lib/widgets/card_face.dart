import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';
import '../models/card_model.dart';
import 'foil_overlay.dart';
import 'minimal_card_graphic.dart';
import 'skeleton_card.dart';

/// Card artwork image with graceful offline fallback.
///
/// Seed/sample images are remote URLs; the full offline pack stores
/// local WebP/`cards/<set>/<number>.webp` files. Both render here, and
/// when neither loads we draw a designed placeholder (set code + number
/// monogram) so the grid never shows broken-image chrome.
class CardFace extends StatelessWidget {
  final CardModel card;
  final CardVariant variant;
  final double tilt;
  final double foilIntensity;

  /// Grid/collection tiles decode a 360px thumbnail (lazy, low memory);
  /// the detail hero keeps full quality.
  final bool thumbnail;

  const CardFace({
    super.key,
    required this.card,
    required this.variant,
    this.tilt = 0,
    this.foilIntensity = 0.55,
    this.thumbnail = true,
  });

  @override
  Widget build(BuildContext context) {
    return FoilOverlay(
      variant: variant,
      tilt: tilt,
      intensity: foilIntensity,
      child: _image(),
    );
  }

  Widget _image() {
    final assetPath = 'assets/cards/${card.id}.png';
    Widget frameBuilder(_, image, progress, _) =>
        progress == null ? image : const SkeletonCard();

    return Image.asset(
      assetPath,
      fit: BoxFit.cover,
      cacheWidth: thumbnail ? 360 : null,
      gaplessPlayback: true,
      frameBuilder: frameBuilder,
      errorBuilder: (_, __, ___) {
        final path = card.imagePath;
        final isRemote = path.startsWith('http://') || path.startsWith('https://');
        if (isRemote) {
          return Image.network(path,
              fit: BoxFit.cover,
              cacheWidth: thumbnail ? 360 : null,
              gaplessPlayback: true,
              frameBuilder: frameBuilder,
              errorBuilder: (_, _, _) => _placeholder());
        }
        return _placeholder();
      },
    );
  }

  Widget _placeholder() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth > 0 ? constraints.maxWidth : 140.0;
        final h = constraints.maxHeight > 0 ? constraints.maxHeight : 196.0;
        return MinimalTradingCard(
          card: card,
          variant: variant,
          cardWidth: w,
          cardHeight: h,
          showOrbits: false,
        );
      },
    );
  }
}

/// Small "×N" pill shown on grid thumbnails when copies are owned.
class OwnedBadge extends StatelessWidget {
  final int count;
  const OwnedBadge({super.key, required this.count});

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: AppTheme.systemPurple.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(9),
        boxShadow: const [
          BoxShadow(color: Color(0x66000000), blurRadius: 4, offset: Offset(0, 1)),
        ],
      ),
      child: Text('×$count',
          style: const TextStyle(
              fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFFFFFFFF))),
    );
  }
}
