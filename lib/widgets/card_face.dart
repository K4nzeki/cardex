import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';
import '../models/card_model.dart';
import '../services/offline_image_store.dart';
import 'card_back.dart';
import 'foil_overlay.dart';

/// Card artwork image, local-first: offline pack file → network URL →
/// official card back while loading, on error, or when there is no image.
///
/// Pictures are not bundled as files (plan.md §4): the grid never shows
/// broken-image chrome. Owned cards with a real image keep showing it.
class CardFace extends StatelessWidget {
  final CardModel card;
  final CardVariant variant;
  final double tilt;
  final double foilIntensity;

  /// Grid/collection tiles decode a 360px thumbnail (lazy, low memory);
  /// the detail hero keeps full quality.
  final bool thumbnail;
  final bool offlineOnly;

  /// `contain` letterboxes the whole card inside its container
  /// (zero zoom/crop) — the default everywhere so VMAX/full-art
  /// images with varying source dimensions are never cropped.
  /// Callers may still pass `cover` explicitly if ever needed.
  final BoxFit fit;

  const CardFace({
    super.key,
    required this.card,
    required this.variant,
    this.tilt = 0,
    this.foilIntensity = 0.55,
    this.thumbnail = true,
    this.offlineOnly = false,
    this.fit = BoxFit.contain,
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
    if (offlineOnly) return _placeholder();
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
    // CardBack already enforces 63:88; in a `contain` grid stage it
    // centers on the neutral background instead of stretching.
    return const CardBack();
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
