import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';
import '../models/card_model.dart';
import '../services/offline_image_store.dart';
import 'foil_overlay.dart';
import 'minimal_card_graphic.dart';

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

  /// Detail-screen framing: `contain` letterboxes the whole card
  /// inside its fixed aspect-ratio box (zero zoom/crop on tap or
  /// variant switch); tiles keep `cover`.
  final BoxFit fit;

  const CardFace({
    super.key,
    required this.card,
    required this.variant,
    this.tilt = 0,
    this.foilIntensity = 0.55,
    this.thumbnail = true,
    this.fit = BoxFit.cover,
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
    final image = Image.network(
      path,
      key: ValueKey('remote-${card.id}'),
      fit: fit,
      cacheWidth: thumbnail ? 360 : null,
      gaplessPlayback: true,
      frameBuilder: (_, child, frame, _) =>
          frame == null ? _placeholder() : child,
      errorBuilder: (_, _, _) => _placeholder(),
    );
    return image;
  }

  Widget _fileImage(File file, {required String key}) {
    return Image.file(
      file,
      key: ValueKey(key),
      fit: fit,
      cacheWidth: thumbnail ? 360 : null,
      gaplessPlayback: true,
      frameBuilder: (_, child, frame, _) =>
          frame == null ? _placeholder() : child,
      errorBuilder: (_, _, _) => _placeholder(),
    );
  }

  Widget _image() {
    final path = card.imagePath;

    // Card-id file first (auto-downloaded owned images), then the
    // legacy URL-segment pack file, then network, then fallback.
    final byId = OfflineImageStore.instance.fileForCardId(card.id);
    if (byId != null) {
      return _fileImage(byId, key: 'local-${card.id}');
    }
    if (path.isEmpty) return _placeholder();

    final file = OfflineImageStore.instance.fileForUrl(path);
    if (file != null) {
      return _fileImage(file, key: 'pack-${card.id}');
    }
    try {
      // Validate before handing to Image.network: an unparsable URL
      // would otherwise error into the fallback silently.
      if (Uri.tryParse(path)?.hasScheme != true) return _placeholder();
    } catch (_) {
      return _placeholder();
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
