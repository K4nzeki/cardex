import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';
import '../models/card_model.dart';
import 'card_back.dart';
import 'card_face.dart';

/// Label for a variant pill/tile.
String variantDisplayLabel(CardVariant v) => v.label;

/// One variant in the add-card variant picker, with exactly two states:
///
/// - OWNED: the variant's real [CardFace] image + its name.
/// - LOCKED: [CardBack] + lock badge + variant NAME only. The locked
///   branch structurally cannot show a price or metadata because it
///   never receives a [CardModel] (no image URL, no price, nothing).
class VariantTile extends StatelessWidget {
  /// Full card for an owned or otherwise selectable variant.
  final CardModel? ownedCard;
  final CardVariant variant;
  final bool isOwned;

  /// Tap handler. For locked tiles the caller shows the
  /// "Add {variant} to your collection?" confirm dialog.
  final VoidCallback? onTap;

  const VariantTile({
    super.key,
    required this.variant,
    this.ownedCard,
    this.isOwned = true,
    this.onTap,
  });

  bool get _locked => ownedCard == null;

  @override
  Widget build(BuildContext context) {
    final label = variantDisplayLabel(variant);
    final card = ownedCard;
    final state = _locked ? 'locked' : (isOwned ? 'owned' : 'available');
    final child = _locked
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const AspectRatio(
                aspectRatio: 63 / 88,
                child: CardBack(locked: true),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 63 / 88,
                child: CardFace(
                  card: card!,
                  variant: variant,
                  foilIntensity: 0,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
            ],
          );
    return GestureDetector(
      key: ValueKey(
        'variant-tile-${variant.dbKey}-$state',
      ),
      onTap: onTap,
      child: child,
    );
  }
}
