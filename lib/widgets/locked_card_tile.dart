import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';
import '../core/card_access_policy.dart';

/// Locked Browse tile: lock icon + collector number only. Takes a
/// [LockedCardStub], never a CardModel, so it cannot render card data.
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
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: AppTheme.surface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Center(
                child: Icon(CupertinoIcons.lock_fill,
                    size: 28, color: AppTheme.textMuted),
              ),
            ),
          ),
          const SizedBox(height: 6),
          if (kShowLockedCardNumber && stub.localId.isNotEmpty)
            Text(
              '#${stub.localId}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppTheme.textSecondary,
              ),
            ),
        ],
      ),
    );
  }
}

/// Small sheet shown when a locked tile is tapped. Never opens detail.
Future<void> showLockedCardSheet(BuildContext context,
    {VoidCallback? onAddCard}) {
  return showCupertinoModalPopup<void>(
    context: context,
    builder: (sheetContext) => CupertinoActionSheet(
      title: const Text('Locked'),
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
