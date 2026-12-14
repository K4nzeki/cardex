import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../core/card_access_policy.dart';
import '../core/card_back_resolver.dart';
import 'card_back_face.dart';

/// Small circular lock badge overlaid on a locked card back.
class LockedBadge extends StatelessWidget {
  const LockedBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 26,
      height: 26,
      decoration: const BoxDecoration(
        color: Color(0xB3000000),
        shape: BoxShape.circle,
      ),
      child: const Icon(
        CupertinoIcons.lock_fill,
        size: 14,
        color: Color(0xFFFFFFFF),
        semanticLabel: 'Locked',
      ),
    );
  }
}

/// Locked Browse tile: the card BACK (resolved from the stub's
/// expansion) with a lock badge and, when enabled, the collector
/// number. Takes a [LockedCardStub] plus a resolved back key — never
/// a CardModel — so it cannot render card name/art/rarity/price.
class LockedCardTile extends StatelessWidget {
  final LockedCardStub stub;

  /// Resolved back key. When null (existing callers), resolved
  /// synchronously from the stub via [CardBackResolver].
  final String? backKey;

  const LockedCardTile({super.key, required this.stub, this.backKey});

  String get _backKey =>
      backKey ??
      CardBackResolver.instance
          .backKeyFor(cardId: stub.id, expansionId: stub.expansionId);

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surfaceAlt,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.separator, width: 1),
      ),
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                CardBackFace(backKey: _backKey),
                const Positioned(
                  right: 6,
                  bottom: 6,
                  child: LockedBadge(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          if (kShowLockedCardNumber && stub.localId.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: AppTheme.separator, width: 0.5),
              ),
              child: Text(
                '#${stub.localId}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Small sheet shown when a locked tile is tapped. Never opens detail.
/// [backKey] (when given) shows that card back in the header; the
/// existing text and buttons are unchanged. A named [stub] resolves
/// the back when no key is passed.
Future<void> showLockedCardSheet(
  BuildContext context, {
  VoidCallback? onAddCard,
  String? backKey,
  LockedCardStub? stub,
}) async {
  final resolvedKey = backKey ??
      (stub == null
          ? null
          : CardBackResolver.instance
              .backKeyFor(cardId: stub.id, expansionId: stub.expansionId));
  await showCupertinoModalPopup<void>(
    context: context,
    builder: (sheetContext) => CupertinoActionSheet(
      title: resolvedKey == null
          ? const Text('Locked')
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Locked'),
                const SizedBox(height: 12),
                SizedBox(
                  height: 176,
                  child: AspectRatio(
                    aspectRatio: 63 / 88,
                    child: CardBackFace(backKey: resolvedKey),
                  ),
                ),
                const SizedBox(height: 4),
              ],
            ),
      message: const Text(
        'Locked — add or scan this card to unlock it',
      ),
      actions: [
        CupertinoActionSheetAction(
          onPressed: () {
            Navigator.of(sheetContext).pop();
            // No scanner screen exists yet; Scan routes to the
            // same add-by-number flow rather than auto-adding.
            onAddCard?.call();
          },
          child: const Text('Scan a card'),
        ),
        CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () {
            Navigator.of(sheetContext).pop();
            onAddCard?.call();
          },
          child: const Text('Add a card'),
        ),
      ],
      cancelButton: CupertinoActionSheetAction(
        onPressed: () => Navigator.of(sheetContext).pop(),
        child: const Text('Cancel'),
      ),
    ),
  );
}

/// Precache helper: reserves decode for every used back key once.
/// Call after `CardBackResolver.init` (see `main.dart`). Only keys
/// whose assets exist are precached; missing keys keep placeholders.
/// Never throws.
Future<void> precacheCardBacks(BuildContext context) async {
  try {
    final keys = CardBackResolver.instance.usedBackKeys;
    await resolveCardBacks(keys, bundle: rootBundle);
    if (!context.mounted) return;
    for (final key in keys) {
      if (!isCardBackAvailable(key)) continue;
      await precacheImage(
        ResizeImage(cardBackProviderFor(key), width: 360),
        context,
        onError: (_, _) {},
      );
    }
  } catch (_) {
    // Placeholder fallback covers every failure path.
  }
}
