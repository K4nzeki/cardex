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
    );
  }
}
