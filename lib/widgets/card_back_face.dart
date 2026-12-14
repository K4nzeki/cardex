import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';

import '../core/card_back_rules.dart';

/// Visual identity of one back key's placeholder. The navy
/// `international` entry echoes the real international back; every
/// other key gets a distinct colour so groups stay tellable apart
/// until the owner supplies real photos.
class CardBackStyle {
  final Color fill;
  final Color motif;
  final Color rim;

  const CardBackStyle({
    required this.fill,
    required this.motif,
    required this.rim,
  });
}

const Map<String, CardBackStyle> kCardBackStyles = <String, CardBackStyle>{
  // Navy blue with a pale Poké Ball motif (the international back).
  'international': CardBackStyle(
    fill: Color(0xFF1B2A6B),
    motif: Color(0xFFE8ECF8),
    rim: Color(0xFF31438F),
  ),
  // Warm crimson for the pre-2001 Japanese design family.
  'japanese': CardBackStyle(
    fill: Color(0xFF8E2F38),
    motif: Color(0xFFF6E3E0),
    rim: Color(0xFFB04A54),
  ),
  // Deep violet for TCG Pocket's digital back.
  'pocket': CardBackStyle(
    fill: Color(0xFF3D2A6E),
    motif: Color(0xFFDCD4F5),
    rim: Color(0xFF5A45A0),
  ),
  // Forest green for Trainer Deck prints.
  'trainer_deck': CardBackStyle(
    fill: Color(0xFF2F5D3A),
    motif: Color(0xFFDFF0E3),
    rim: Color(0xFF4E8562),
  ),
  // Sandy gold for the one-off Ancient Mew print.
  'ancient_mew': CardBackStyle(
    fill: Color(0xFF8A6D2F),
    motif: Color(0xFFF7EBCE),
    rim: Color(0xFFB08F45),
  ),
  // Slate blue for World Championship Deck prints.
  'worlds_deck': CardBackStyle(
    fill: Color(0xFF2E4A62),
    motif: Color(0xFFDCE9F2),
    rim: Color(0xFF4A7295),
  ),
};

/// Paints the vector placeholder back: rounded rect in the key's
/// colour, a slightly lighter rim, and a centered circle motif
/// (offset up, like a Poké Ball). Never throws; unknown keys use
/// the default style.
class CardBackPlaceholderPainter extends CustomPainter {
  final String backKey;
  final double cornerRadius;

  const CardBackPlaceholderPainter(this.backKey, {this.cornerRadius = 12});

  static CardBackStyle styleFor(String key) =>
      kCardBackStyles[key] ?? kCardBackStyles[kDefaultBackKey]!;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final style = styleFor(backKey);
    final radius =
        cornerRadius.clamp(0.0, size.shortestSide / 2).toDouble();
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));

    // Base fill.
    canvas.drawRRect(rrect, Paint()..color = style.fill);
    // Rim inset stroke.
    canvas.drawRRect(
      rrect.deflate(size.shortestSide * 0.045),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.shortestSide * 0.035
        ..color = style.rim,
    );
    // Centered circle motif, slightly above middle.
    final motifRadius = size.shortestSide * 0.30;
    final center = Offset(size.width / 2, size.height * 0.44);
    canvas.drawCircle(center, motifRadius, Paint()..color = style.motif);
    // Horizontal split + hub dot, Poké Ball style.
    final split = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = motifRadius * 0.16
      ..color = style.fill;
    canvas.drawLine(
      Offset(center.dx - motifRadius, center.dy),
      Offset(center.dx + motifRadius, center.dy),
      split,
    );
    canvas.drawCircle(
      center,
      motifRadius * 0.22,
      Paint()..color = style.fill,
    );
    canvas.drawCircle(
      center,
      motifRadius * 0.12,
      Paint()..color = style.motif,
    );
  }

  @override
  bool shouldRepaint(CardBackPlaceholderPainter oldDelegate) =>
      oldDelegate.backKey != backKey ||
      oldDelegate.cornerRadius != cornerRadius;
}

/// One shared image provider per back key, so a Browse grid decodes
/// each asset once (rule 5) instead of per tile. The widget wraps
/// this in `ResizeImage(width: cacheWidth)`; the shared inner
/// provider identity is what dedupes the underlying asset bytes.
final Map<String, ImageProvider> _backProviders = <String, ImageProvider>{};

/// The shared provider for [key] (unknown keys → default). Exposed
/// for startup precache; tests use [debugCardBackProviderCount].
ImageProvider cardBackProviderFor(String key) {
  final resolved =
      kCardBackStyles.containsKey(key) ? key : kDefaultBackKey;
  return _providerFor(resolved);
}

/// Test seam: how many distinct providers have been vended.
int get debugCardBackProviderCount => _backProviders.length;

/// Test seam: preset availability (found/not-found) per key without
/// touching the asset bundle.
@visibleForTesting
void debugSetCardBackAvailable(String key, bool available) {
  _availability[key] = available;
}

/// Test seam: forget cached availability + providers.
@visibleForTesting
void debugResetCardBackCache() {
  _availability.clear();
  _backProviders.clear();
  loadCount = 0;
}

/// How many times a per-key availability probe has actually run.
/// Tiles must probe at most once per key (rule 5 / JOB 4 perf check).
int loadCount = 0;

final Map<String, bool> _availability = <String, bool>{};

String _assetPathFor(String key) => 'assets/card_backs/$key.webp';

/// Public path helper (also exercised by tests / precache).
String resolveCardBackAssetPath(String key) => _assetPathFor(key);

/// Instant synchronous probe: true only if this key is *known* to
/// have an asset. Unknown keys count as missing until [resolveCardBacks]
/// has run — so the first frame never flashes a broken image.
bool isCardBackAvailable(String key) => _availability[key] ?? false;

/// Probes the asset bundle ONCE per key (via the manifest) and
/// caches found/not-found. Safe to call repeatedly; later calls are
/// no-ops. Never throws: any bundle/manifest failure marks the key
/// missing so the vector placeholder is used.
Future<void> resolveCardBacks(
  Iterable<String> keys, {
  AssetBundle? bundle,
}) async {
  final pending = <String>{
    for (final k in keys)
      if (!_availability.containsKey(k)) k,
  };
  if (pending.isEmpty) return;
  try {
    final manifest =
        await AssetManifest.loadFromAssetBundle(bundle ?? rootBundle);
    final available = manifest.listAssets().toSet();
    for (final key in pending) {
      loadCount++;
      _availability[key] = available.contains(_assetPathFor(key));
    }
  } catch (_) {
    for (final key in pending) {
      loadCount++;
      _availability[key] = false;
    }
  }
}

ImageProvider _providerFor(String key) {
  return _backProviders.putIfAbsent(
    key,
    () => AssetImage(_assetPathFor(key)),
  );
}

/// The back face of a locked card: the bundled photo when the owner
/// has supplied `<key>.webp`, otherwise the vector placeholder.
/// Takes ONLY a back key — never card data. Scales to any tile size
/// at the card aspect (63:88); corner radius matches the tiles.
class CardBackFace extends StatelessWidget {
  final String backKey;

  /// Corner radius of the drawn back (tiles use 12 inside their
  /// radius-16 shell).
  final double cornerRadius;

  /// Decode width hint for asset images (tile thumbnails need far
  /// less than the 245px source).
  final int cacheWidth;

  const CardBackFace({
    super.key,
    required this.backKey,
    this.cornerRadius = 12,
    this.cacheWidth = 360,
  });

  String get _key =>
      kCardBackStyles.containsKey(backKey) ? backKey : kDefaultBackKey;

  @override
  Widget build(BuildContext context) {
    final key = _key;
    final radius = BorderRadius.circular(cornerRadius);
    if (!isCardBackAvailable(key)) {
      return ClipRRect(
        borderRadius: radius,
        child: CustomPaint(
          painter: CardBackPlaceholderPainter(key,
              cornerRadius: cornerRadius),
          child: const SizedBox.expand(),
        ),
      );
    }
    return ClipRRect(
      borderRadius: radius,
      child: Image(
        // ResizeImage applies the decode width (Image itself has no
        // cacheWidth on the generic-provider constructor).
        image: ResizeImage(_providerFor(key), width: cacheWidth),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        frameBuilder: (_, child, frame, _) =>
            frame == null ? _placeholder(key) : child,
        errorBuilder: (_, _, _) => _placeholder(key),
      ),
    );
  }

  Widget _placeholder(String key) => CustomPaint(
        painter:
            CardBackPlaceholderPainter(key, cornerRadius: cornerRadius),
        child: const SizedBox.expand(),
      );
}
