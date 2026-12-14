import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';
import '../core/card_access_policy.dart';
import 'card_back.dart';

/// Locked Browse tile: the official card back with a lock badge and,
/// when enabled, the collector number. Takes a [LockedCardStub] —
/// never a CardModel — so it cannot render card name/art/rarity/price.
class LockedCardTile extends StatelessWidget {
  final LockedCardStub stub;

  const LockedCardTile({super.key, required this.stub});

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
          const Expanded(
            child: CardBack(locked: true),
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
/// Shows the official card back in the header; the existing text and
/// buttons are unchanged.
Future<void> showLockedCardSheet(
  BuildContext context, {
  VoidCallback? onAddCard,
}) async {
  await showCupertinoModalPopup<void>(
    context: context,
    builder: (sheetContext) => CupertinoActionSheet(
      title: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Locked'),
          const SizedBox(height: 12),
          SizedBox(
            height: 176,
            child: AspectRatio(
              aspectRatio: 63 / 88,
              child: CardBack(),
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
