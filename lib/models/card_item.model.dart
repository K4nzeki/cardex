enum CardCategory { pokemon, trainer, energy }

class CardItem {
  final int? id;
  final String cardId;
  final String name;
  final String? setName;
  final String? collectorNumber;
  final int? dexId;
  final String variant;
  final String localImagePath;
  final double? priceUsd;
  final int quantity;
  final int scannedAt;
  final int? hp;
  final CardCategory category;
  final List<String> subTypes;
  final String? rarity;
  final String expansionId;
  final String? illustrator;

  CardItem({
    this.id,
    required this.cardId,
    required this.name,
    this.setName,
    this.collectorNumber,
    this.dexId,
    required this.variant,
    required this.localImagePath,
    this.priceUsd,
    this.quantity = 1,
    required this.scannedAt,
    this.hp,
    this.category = CardCategory.pokemon,
    this.subTypes = const [],
    this.rarity,
    required this.expansionId,
    this.illustrator,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'card_id': cardId,
      'name': name,
      'set_name': setName,
      'collector_number': collectorNumber,
      'dex_id': dexId,
      'variant': variant,
      'local_image_path': localImagePath,
      'price_usd': priceUsd,
      'quantity': quantity,
      'scanned_at': scannedAt,
      'hp': hp,
      'category': category.name,
      'sub_types': subTypes.join(','),
      'rarity': rarity,
      'expansion_id': expansionId,
      'illustrator': illustrator,
    };
  }

  factory CardItem.fromMap(Map<String, dynamic> map) {
    return CardItem(
      id: map['id'] as int?,
      cardId: map['card_id'] as String,
      name: map['name'] as String,
      setName: map['set_name'] as String?,
      collectorNumber: map['collector_number'] as String?,
      dexId: map['dex_id'] as int?,
      variant: map['variant'] as String,
      localImagePath: map['local_image_path'] as String,
      priceUsd: map['price_usd'] as double?,
      quantity: map['quantity'] as int? ?? 1,
      scannedAt: map['scanned_at'] as int,
      hp: map['hp'] as int?,
      category: CardCategory.values.firstWhere(
        (e) => e.name == (map['category'] as String? ?? 'pokemon'),
        orElse: () => CardCategory.pokemon,
      ),
      subTypes: (map['sub_types'] as String?)?.split(',').where((s) => s.isNotEmpty).toList() ?? [],
      rarity: map['rarity'] as String?,
      expansionId: map['expansion_id'] as String? ?? '',
      illustrator: map['illustrator'] as String?,
    );
  }

  CardItem copyWith({
    int? id,
    String? cardId,
    String? name,
    String? setName,
    String? collectorNumber,
    int? dexId,
    String? variant,
    String? localImagePath,
    double? priceUsd,
    int? quantity,
    int? scannedAt,
    int? hp,
    CardCategory? category,
    List<String>? subTypes,
    String? rarity,
    String? expansionId,
    String? illustrator,
  }) {
    return CardItem(
      id: id ?? this.id,
      cardId: cardId ?? this.cardId,
      name: name ?? this.name,
      setName: setName ?? this.setName,
      collectorNumber: collectorNumber ?? this.collectorNumber,
      dexId: dexId ?? this.dexId,
      variant: variant ?? this.variant,
      localImagePath: localImagePath ?? this.localImagePath,
      priceUsd: priceUsd ?? this.priceUsd,
      quantity: quantity ?? this.quantity,
      scannedAt: scannedAt ?? this.scannedAt,
      hp: hp ?? this.hp,
      category: category ?? this.category,
      subTypes: subTypes ?? this.subTypes,
      rarity: rarity ?? this.rarity,
      expansionId: expansionId ?? this.expansionId,
      illustrator: illustrator ?? this.illustrator,
    );
  }
}
