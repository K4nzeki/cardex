enum CardCategory { pokemon, trainer, energy }

class CardQueryFilter {
  final Set<CardCategory> categories;
  final Set<String> rarities;
  final Set<String> expansionIds;
  final String? illustrator;
  final int? minHp;
  final int? maxHp;

  const CardQueryFilter({
    this.categories = const {},
    this.rarities = const {},
    this.expansionIds = const {},
    this.illustrator,
    this.minHp,
    this.maxHp,
  });
}
