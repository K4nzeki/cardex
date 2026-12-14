import 'dart:convert';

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
  final String? setCode;

  const ExpansionModel({
    required this.id,
    required this.name,
    this.series,
    this.releaseDate,
    this.cardCountOfficial,
    this.symbolUrl,
    this.logoUrl,
    this.setCode,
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
      setCode: map['set_code'] as String?,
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
        'set_code': setCode,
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
  final String imagePath; // catalog image_url (TCGdex CDN https URL, may be '')

  /// Network artwork URL from the bundled catalog row (`image_url`).
  String get imageUrl => imagePath;

  final CardCategory category;
  final List<String> subTypes;
  final List<String> types;
  final int? hp;
  final String expansionId;
  final String? illustrator;

  final bool hasNormal;
  final bool hasHolo;
  final bool hasReverse;
  final bool hasFirstEdition;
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
    this.types = const [],
    this.hp,
    this.expansionId = '',
    this.illustrator,
    this.hasNormal = false,
    this.hasHolo = false,
    this.hasReverse = false,
    this.hasFirstEdition = false,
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
      imagePath: (map['image_url'] as String?) ?? map['image_path'] as String? ?? '',
      category: CardCategory.fromString(map['category'] as String?),
      subTypes: (map['sub_types'] as String? ?? '').isNotEmpty
          ? (map['sub_types'] as String).split(',')
          : const [],
      types: (map['types'] as String? ?? '').isNotEmpty
          ? (map['types'] as String)
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList()
          : const [],
      hp: (map['hp'] as num?)?.toInt(),
      expansionId: map['expansion_id'] as String? ?? map['set_code'] as String? ?? '',
      illustrator: map['illustrator'] as String? ?? map['artist'] as String?,
      hasNormal: flag('has_normal') == 1,
      hasHolo: flag('has_holo') == 1,
      hasReverse: flag('has_reverse') == 1,
      hasFirstEdition: flag('has_first_edition') == 1,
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
        'types': types.join(','),
        'hp': hp,
        'expansion_id': expansionId.isNotEmpty ? expansionId : setCode,
        'illustrator': illustrator ?? artist,
        'has_normal': hasNormal ? 1 : 0,
        'has_holo': hasHolo ? 1 : 0,
        'has_reverse': hasReverse ? 1 : 0,
        'has_first_edition': hasFirstEdition ? 1 : 0,
        'price_standard': priceStandard,
        'price_reverse_holo': priceReverseHolo,
      };

  /// Primary type (first element of type list) or null, used for the themed style.
  String? get primaryType => types.isNotEmpty ? types.first : null;

    /// Reads a row from the bundled catalog (`cards` table in
  /// `assets/database/card_catalog.db`): `name`/`image_url`/`types`
  /// (JSON list)/`variants` (JSON flags)/`local_id` are TCGdex-native,
  /// while the legacy field names (`clean_name`, `normalized_number`, …)
  /// are derived so the rest of the app keeps one CardModel shape.
  factory CardModel.fromCatalogMap(Map<String, dynamic> map) {
    List<String> jsonList(Object? raw) {
      if (raw is List) {
        return [for (final e in raw) '$e'];
      }
      if (raw is String && raw.isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is List) return [for (final e in decoded) '$e'];
        } catch (_) {
          return raw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
        }
      }
      return const [];
    }

    bool variantFlag(String key) {
      final raw = map['variants'];
      if (raw is String && raw.isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) return decoded[key] == true;
        } catch (_) {}
      }
      return false;
    }

    final localId = map['local_id'] as String? ?? '';
    final localIdKey = (map['local_id_key'] as String?) ??
        (localId.replaceFirst(RegExp(r'^0+'), '').isEmpty
            ? (localId.isEmpty ? '' : '0')
            : localId.replaceFirst(RegExp(r'^0+'), ''));
    final expansionId = map['expansion_id'] as String? ?? '';
    final imageUrl = (map['image_url'] as String?) ??
        (map['image_path'] as String?) ??
        '';

    return CardModel(
      id: map['id'] as String? ?? '',
      cleanName: (map['name_key'] as String?) ??
          ((map['name'] as String? ?? '').toLowerCase()),
      displayName: map['name'] as String? ?? '',
      setCode: (map['set_code'] as String?) ?? expansionId.toUpperCase(),
      setName: map['set_name'] as String? ?? '',
      number: localId,
      normalizedNumber: localIdKey,
      printedTotal: (map['set_printed_total'] as num?)?.toInt(),
      rarity: map['rarity'] as String? ?? '',
      artist: map['illustrator'] as String? ?? '',
      releaseDate: map['release_date'] as String? ?? '',
      imagePath: imageUrl,
      category: CardCategory.fromString(map['category'] as String?),
      subTypes: (map['sub_types'] as String? ?? '').isNotEmpty
          ? (map['sub_types'] as String).split(',')
          : const [],
      types: jsonList(map['types']),
      hp: (map['hp'] as num?)?.toInt(),
      expansionId: expansionId,
      illustrator: map['illustrator'] as String?,
      hasNormal: variantFlag('normal'),
      hasHolo: variantFlag('holo'),
      hasReverse: variantFlag('reverse'),
      hasFirstEdition: variantFlag('firstEdition'),
    );
  }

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
        CardVariant.pokeball => false,
        CardVariant.masterball => false,
      };

  static List<CardVariant> availableOn(CardModel card) =>
      values.where((v) => v.existsOn(card)).toList();

  /// This variant if it exists on [card], else the card's default.
  CardVariant normalize(CardModel card) =>
      existsOn(card) ? this : CardVariant.defaultFor(card);

  /// Displayed/saved variant for [card] given collection [counts]
  /// (`cardId_variantKey -> copies`): the first variant the user
  /// actually owns (Standard preferred, matching Collection's
  /// ordering), else [defaultFor]. Browse tiles and Card details'
  /// opening variant both derive from this so the three screens
  /// agree; switching variants afterwards only previews locally.
  static CardVariant savedOrDefaultFor(
      CardModel card, Map<String, int> counts) {
    for (final v in const [
      CardVariant.normal,
      CardVariant.holo,
      CardVariant.reverse,
      CardVariant.firstEdition,
      CardVariant.pokeball,
      CardVariant.masterball,
    ]) {
      if ((counts['${card.id}_${v.dbKey}'] ?? 0) > 0) return v;
    }
    return defaultFor(card);
  }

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
