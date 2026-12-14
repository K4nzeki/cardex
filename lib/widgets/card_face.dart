import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';
import '../models/card_model.dart';
import '../services/offline_image_store.dart';
import 'foil_overlay.dart';
import 'minimal_card_graphic.dart';
import 'skeleton_card.dart';

/// Card artwork image, local-first: offline pack file → network URL →
/// designed fallback (set code + number monogram).
///
/// Pictures are not bundled as files (plan.md §4): when no offline
/// file exists the tile shows the network photo with a skeleton
/// placeholder while loading. The grid never shows broken-image chrome.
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
      child: ValueListenableBuilder<int>(
        valueListenable: OfflineImageStore.instance.revision,
        builder: (_, _, _) => _image(),
      ),
    );
  }

  Widget _networkImage(String path) {
    Widget frameBuilder(_, image, progress, _) =>
        progress == null ? image : const SkeletonCard();

    return Image.network(
      path,
      fit: BoxFit.cover,
      cacheWidth: thumbnail ? 360 : null,
      gaplessPlayback: true,
      frameBuilder: frameBuilder,
      errorBuilder: (_, _, _) => _placeholder(),
    );
  }

  Widget _image() {
    final path = card.imagePath;

    // Card-id file first (auto-downloaded owned images), then the
    // legacy URL-segment pack file, then network, then fallback.
    final byId = OfflineImageStore.instance.fileForCardId(card.id);
    if (byId != null) {
      Widget frameBuilder(_, image, progress, _) =>
          progress == null ? image : const SkeletonCard();
      return Image.file(
        byId,
        fit: BoxFit.cover,
        cacheWidth: thumbnail ? 360 : null,
        gaplessPlayback: true,
        frameBuilder: frameBuilder,
        errorBuilder: (_, _, _) => _placeholder(),
      );
    }
    if (path.isEmpty) return _placeholder();

    final file = OfflineImageStore.instance.fileForUrl(path);
    if (file != null) {
      Widget frameBuilder(_, image, progress, _) =>
          progress == null ? image : const SkeletonCard();
      return Image.file(
        file,
        fit: BoxFit.cover,
        cacheWidth: thumbnail ? 360 : null,
        gaplessPlayback: true,
        frameBuilder: frameBuilder,
        errorBuilder: (_, _, _) => _networkImage(path),
      );
    }
    return _networkImage(path);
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
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: Text(
        '×$count',
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: Color(0xFFFFFFFF),
        ),
      ),
    );
  }
}
