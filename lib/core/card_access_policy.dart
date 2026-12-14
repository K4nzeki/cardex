import '../models/card_model.dart';
import '../services/ownership_service.dart';

/// Whether the collector number (`local_id`) is shown on a locked tile.
const bool kShowLockedCardNumber = true;

enum CardAccessContext { collection, browse, detail, addFlow, scannerConfirm }

/// The single visibility decision point (rule 6). Screens must not
/// implement their own "is owned" checks.
bool canReveal(String cardId, CardAccessContext ctx) {
  switch (ctx) {
    case CardAccessContext.collection:
    case CardAccessContext.addFlow:
    case CardAccessContext.scannerConfirm:
      return true;
    case CardAccessContext.browse:
    case CardAccessContext.detail:
      return OwnershipService.instance.isOwned(cardId);
  }
}

/// Card data stripped to the only fields a locked tile may use:
/// id, expansion id and the collector number. Physically carries no
/// name, image, rarity, HP, types or price.
class LockedCardStub {
  final String id;
  final String expansionId;
  final String localId;

  const LockedCardStub({
    required this.id,
    required this.expansionId,
    required this.localId,
  });

  factory LockedCardStub.fromCard(CardModel card) => LockedCardStub(
        id: card.id,
        expansionId: card.expansionId,
        localId: card.number,
      );
}

/// Data→UI boundary: returns the full [CardModel] when revealable,
/// otherwise a [LockedCardStub] so unowned data never reaches widgets.
Object toDisplayItem(CardModel card, CardAccessContext ctx) {
  if (canReveal(card.id, ctx)) return card;
  return LockedCardStub.fromCard(card);
}

/// Owned distinct cards in [expansionId], from a counts map computed
/// via `DatabaseService.ownedCountsByExpansion()` (OwnershipService +
/// `expansion_id`, never per-card UI data).
int ownedCountForExpansion(
  String expansionId,
  Map<String, int> countsByExpansion,
) =>
    countsByExpansion[expansionId] ?? 0;
