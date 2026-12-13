/// Card category: Pokémon, Trainer, or Energy.
enum CardCategory {
  pokemon('Pokemon'),
  trainer('Trainer'),
  energy('Energy');

  final String label;
  const CardCategory(this.label);

  static CardCategory fromString(String? val) {
    switch (val?.toLowerCase()) {
      case 'trainer':
        return CardCategory.trainer;
      case 'energy':
        return CardCategory.energy;
      case 'pokemon':
      default:
        return CardCategory.pokemon;
    }
  }
}

/// Normalized expansion set metadata.
class ExpansionModel {
  final String id;
  final String name;
  final String? series;
  final String? releaseDate;
  final int? cardCountOfficial;
  final String? symbolUrl;
  final String? logoUrl;

  const ExpansionModel({
    required this.id,
    required this.name,
    this.series,
    this.releaseDate,
    this.cardCountOfficial,
    this.symbolUrl,
    this.logoUrl,
  });

  factory ExpansionModel.fromMap(Map<String, dynamic> map) {
    return ExpansionModel(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? '',
      series: map['series'] as String?,
      releaseDate: map['release_date'] as String?,
      cardCountOfficial: (map['card_count_official'] as num?)?.toInt(),
      symbolUrl: map['symbol_url'] as String?,
      logoUrl: map['logo_url'] as String?,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'series': series,
        'release_date': releaseDate,
        'card_count_official': cardCountOfficial,
        'symbol_url': symbolUrl,
        'logo_url': logoUrl,
      };
}

/// A single printed Pokémon TCG card (plan §7).
///
/// Variants are boolean flags: not every card exists in every finish —
/// an Illustration Rare only comes in Holofoil, a Common in Normal /
/// Reverse Holo. The UI only offers toggle pills for finishes that exist.
class CardModel {
  final String id; // e.g. "sv3pt5-199"
  final String cleanName; // lowercase, e.g. "charizard ex"
  final String displayName; // e.g. "Charizard ex"
  final String setCode; // e.g. "MEW"
  final String setName; // e.g. "Pokémon 151"
  final String number; // printed, e.g. "199/165"
  final String normalizedNumber; // no leading zeros, e.g. "199"
  final int? printedTotal; // denominator, e.g. 165 — resolves "4/102"
  final String rarity;
  final String artist;
  final String releaseDate; // ISO yyyy-MM-dd; ranking tiebreak (newer first)
  final String imagePath; // offline-relative path or https URL (seed data)

  final CardCategory category;
  final List<String> subTypes;
  final int? hp;
  final String expansionId;
  final String? illustrator;

  final bool hasNormal;
  final bool hasHolo;
  final bool hasReverse;
  final bool hasFirstEdition;
  final bool hasPokeball;
  final bool hasMasterball;

  final double priceStandard;
  final double priceReverseHolo;

  const CardModel({
    required this.id,
    required this.cleanName,
    required this.displayName,
    required this.setCode,
    required this.setName,
    required this.number,
    required this.normalizedNumber,
    this.printedTotal,
    required this.rarity,
    required this.artist,
    this.releaseDate = '',
    required this.imagePath,
    this.category = CardCategory.pokemon,
    this.subTypes = const [],
    this.hp,
    this.expansionId = '',
    this.illustrator,
    this.hasNormal = false,
    this.hasHolo = false,
    this.hasReverse = false,
    this.hasFirstEdition = false,
    this.hasPokeball = false,
    this.hasMasterball = false,
    this.priceStandard = 2.50,
    this.priceReverseHolo = 4.50,
  });

  double priceForVariant(CardVariant variant) {
    switch (variant) {
      case CardVariant.reverse:
      case CardVariant.pokeball:
      case CardVariant.masterball:
        return priceReverseHolo > 0 ? priceReverseHolo : priceStandard * 1.5;
      case CardVariant.holo:
      case CardVariant.firstEdition:
        return priceReverseHolo > 0 ? priceReverseHolo : priceStandard * 2.0;
      case CardVariant.normal:
        return priceStandard;
    }
  }

  factory CardModel.fromMap(Map<String, dynamic> map) {
    int flag(String key) => (map[key] as num?)?.toInt() ?? 0;
    double price(String key, double fallback) =>
        (map[key] as num?)?.toDouble() ?? fallback;
    return CardModel(
      id: map['id'] as String? ?? '',
      cleanName: map['clean_name'] as String? ?? '',
      displayName: map['display_name'] as String? ?? '',
      setCode: map['set_code'] as String? ?? '',
      setName: map['set_name'] as String? ?? '',
      number: map['number'] as String? ?? '',
      normalizedNumber: map['normalized_number'] as String? ?? '',
      printedTotal: (map['set_printed_total'] as num?)?.toInt(),
      rarity: map['rarity'] as String? ?? '',
      artist: map['artist'] as String? ?? '',
      releaseDate: map['release_date'] as String? ?? '',
      imagePath: map['image_path'] as String? ?? '',
      category: CardCategory.fromString(map['category'] as String?),
      subTypes: (map['sub_types'] as String? ?? '').isNotEmpty
          ? (map['sub_types'] as String).split(',')
          : const [],
      hp: (map['hp'] as num?)?.toInt(),
      expansionId: map['expansion_id'] as String? ?? map['set_code'] as String? ?? '',
      illustrator: map['illustrator'] as String? ?? map['artist'] as String?,
      hasNormal: flag('has_normal') == 1,
      hasHolo: flag('has_holo') == 1,
      hasReverse: flag('has_reverse') == 1,
      hasFirstEdition: flag('has_first_edition') == 1,
      hasPokeball: flag('has_pokeball') == 1,
      hasMasterball: flag('has_masterball') == 1,
      priceStandard: price('price_standard', 2.50),
      priceReverseHolo: price('price_reverse_holo', 4.50),
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'clean_name': cleanName,
        'display_name': displayName,
        'set_code': setCode,
        'set_name': setName,
        'number': number,
        'normalized_number': normalizedNumber,
        'set_printed_total': printedTotal,
        'rarity': rarity,
        'artist': artist,
        'release_date': releaseDate,
        'image_path': imagePath,
        'category': category.name,
        'sub_types': subTypes.join(','),
        'hp': hp,
        'expansion_id': expansionId.isNotEmpty ? expansionId : setCode,
        'illustrator': illustrator ?? artist,
        'has_normal': hasNormal ? 1 : 0,
        'has_holo': hasHolo ? 1 : 0,
        'has_reverse': hasReverse ? 1 : 0,
        'has_first_edition': hasFirstEdition ? 1 : 0,
        'has_pokeball': hasPokeball ? 1 : 0,
        'has_masterball': hasMasterball ? 1 : 0,
        'price_standard': priceStandard,
        'price_reverse_holo': priceReverseHolo,
      };

  /// One-letter set shorthand for badges, e.g. "SVI · 199/165".
  String get badge => '$setCode · $number';

  @override
  bool operator ==(Object other) =>
      other is CardModel && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Card finishes (plan §5). [defaultFor] implements plan §8: when the
/// normal finish does not exist, default straight to Holofoil.
enum CardVariant {
  normal('Normal'),
  holo('Holofoil'),
  reverse('Reverse Holo'),
  firstEdition('1st Edition'),
  pokeball('Poké Ball'),
  masterball('Master Ball');

  final String label;
  const CardVariant(this.label);

  bool existsOn(CardModel card) => switch (this) {
        CardVariant.normal => card.hasNormal,
        CardVariant.holo => card.hasHolo,
        CardVariant.reverse => card.hasReverse,
        CardVariant.firstEdition => card.hasFirstEdition,
        CardVariant.pokeball => card.hasPokeball,
        CardVariant.masterball => card.hasMasterball,
      };

  static List<CardVariant> availableOn(CardModel card) =>
      values.where((v) => v.existsOn(card)).toList();

  /// First existing finish in preference order — holo first because most
  /// chase cards have no normal printing at all (plan §8).
  static CardVariant defaultFor(CardModel card) {
    for (final v in const [
      CardVariant.holo,
      CardVariant.reverse,
      CardVariant.pokeball,
      CardVariant.masterball,
      CardVariant.normal,
      CardVariant.firstEdition,
    ]) {
      if (v.existsOn(card)) return v;
    }
    return CardVariant.normal;
  }

  /// Database key, e.g. `first_edition`.
  String get dbKey => switch (this) {
        CardVariant.firstEdition => 'first_edition',
        CardVariant.masterball => 'masterball',
        _ => name,
      };

  static CardVariant fromDbKey(String key) => switch (key) {
        'first_edition' => CardVariant.firstEdition,
        'masterball' => CardVariant.masterball,
        _ => values.firstWhere(
            (v) => v.name == key,
            orElse: () => CardVariant.normal,
          ),
      };
}

/// One row of the personal collection: card + finish + how many copies + custom value override.
class CollectionItem {
  final String cardId;
  final CardVariant variant;
  final int count;
  final double? customValue;

  const CollectionItem({
    required this.cardId,
    required this.variant,
    this.count = 1,
    this.customValue,
  });

  String get key => '${cardId}_${variant.dbKey}';

  CollectionItem copyWith({int? count, double? customValue}) => CollectionItem(
        cardId: cardId,
        variant: variant,
        count: count ?? this.count,
        customValue: customValue ?? this.customValue,
      );

  @override
  bool operator ==(Object other) =>
      other is CollectionItem &&
      other.cardId == cardId &&
      other.variant == variant;

  @override
  int get hashCode => Object.hash(cardId, variant);
}

/// One page of ranked search results for infinite-scroll lazy loading.
class CardPage {
  final List<CardModel> items;
  final int total;
  final int offset;
  final bool hasMore;

  const CardPage({
    required this.items,
    required this.total,
    required this.offset,
    required this.hasMore,
  });

  static CardPage empty(int offset) =>
      CardPage(items: const [], total: 0, offset: offset, hasMore: false);
}
