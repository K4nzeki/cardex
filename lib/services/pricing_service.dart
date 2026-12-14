import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/card_model.dart';

/// Real market price for one card printing + finish, from TCGdex.
class CardPrice {
  final double? usd;
  final double? eur;
  final String variantUsed;
  final DateTime? updatedAt;
  final String source;
  final bool fromCache;

  const CardPrice({
    this.usd,
    this.eur,
    required this.variantUsed,
    this.updatedAt,
    required this.source,
    this.fromCache = false,
  });

  bool get hasUsd => usd != null;
  bool get hasAny => usd != null || eur != null;

  CardPrice copyWith({bool? fromCache}) => CardPrice(
        usd: usd,
        eur: eur,
        variantUsed: variantUsed,
        updatedAt: updatedAt,
        source: source,
        fromCache: fromCache ?? this.fromCache,
      );

  @override
  String toString() =>
      'CardPrice(usd: $usd, eur: $eur, variantUsed: $variantUsed, '
      'source: $source, updatedAt: $updatedAt, fromCache: $fromCache)';
}

String? tcgplayerKeyFor(CardVariant v) => switch (v) {
      CardVariant.normal => 'normal',
      CardVariant.holo => 'holofoil',
      CardVariant.reverse => 'reverse-holofoil',
      CardVariant.firstEdition => '1st-edition',
      CardVariant.pokeball => null,
      CardVariant.masterball => null,
    };

const List<String> _fallbackOrder = <String>[
  'normal',
  'holofoil',
  'reverse-holofoil',
  '1st-edition',
];

double? _asDouble(Object? v) => v is num ? v.toDouble() : null;

DateTime? _asDate(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

CardPrice? parseTcgdexPricing(
  Map<String, dynamic>? pricing,
  CardVariant variant,
) {
  if (pricing == null || pricing.isEmpty) return null;

  double? usd;
  String? usedKey;
  DateTime? updatedAt;

  final tpRaw = pricing['tcgplayer'];
  if (tpRaw is Map) {
    updatedAt ??= _asDate(tpRaw['updated']);
    final groups = <String, Map<String, dynamic>>{
      for (final e in tpRaw.entries)
        if (e.value is Map) e.key.toString(): (e.value as Map).cast<String, dynamic>(),
    };
    final wanted = tcgplayerKeyFor(variant);
    final candidates = <String>[
      ?wanted,
      ..._fallbackOrder.where((k) => k != wanted),
    ];
    for (final key in candidates) {
      final g = groups[key];
      if (g == null) continue;
      final value = _asDouble(g['marketPrice']) ?? _asDouble(g['midPrice']);
      if (value != null) {
        usd = value;
        usedKey = key;
        break;
      }
    }
  }

  double? eur;
  final cmRaw = pricing['cardmarket'];
  if (cmRaw is Map) {
    final cm = cmRaw.cast<String, dynamic>();
    eur = _asDouble(cm['trend']);
    updatedAt ??= _asDate(cm['updated']);
  }

  if (usd == null && eur == null) return null;
  return CardPrice(
    usd: usd,
    eur: eur,
    variantUsed: usedKey ?? 'cardmarket',
    updatedAt: updatedAt,
    source: usd != null ? 'TCGplayer' : 'Cardmarket',
  );
}

class TcgdexCardDetail {
  final String id;
  final String? localId;
  final Map<String, dynamic>? pricing;
  const TcgdexCardDetail({required this.id, this.localId, this.pricing});
}

typedef PricingFetch = Future<(int, String)> Function(Uri uri);

Future<(int, String)> _defaultFetchJson(Uri uri) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 10));
    req.headers.set('User-Agent', 'CardexApp/1.0');
    final resp = await req.close().timeout(const Duration(seconds: 10));
    final body = await resp.transform(utf8.decoder).join();
    return (resp.statusCode, body);
  } finally {
    client.close(force: true);
  }
}

class CachedPrice {
  final CardPrice price;
  final DateTime fetchedAt;
  const CachedPrice(this.price, this.fetchedAt);
}

abstract class PriceCacheStore {
  Future<CachedPrice?> read(String cardId, String variantKey);
  Future<void> write(String cardId, String variantKey, CardPrice price, DateTime fetchedAt);
}

class PricingService {
  PricingService({
    PricingFetch? fetchJson,
    this._cache,
    this._timeout = const Duration(seconds: 10),
    this._cacheMaxAge = const Duration(hours: 6),
  })  : _fetchJson = fetchJson ?? _defaultFetchJson;

  PricingService._shared()
      : _fetchJson = _defaultFetchJson,
        _cache = null,
        _timeout = const Duration(seconds: 10),
        _cacheMaxAge = const Duration(hours: 6);

  static final PricingService instance = PricingService._shared();

  final PricingFetch _fetchJson;
  PriceCacheStore? _cache;
  final Duration _timeout;
  final Duration _cacheMaxAge;

  void attachCache(PriceCacheStore store) => _cache = store;

  set debugFetchJson(PricingFetch f) => _fetchJsonOverride = f;
  PricingFetch? _fetchJsonOverride;
  PricingFetch get _fetch => _fetchJsonOverride ?? _fetchJson;

  static Uri cardUri(String setId, String localId) => Uri.parse(
        'https://api.tcgdex.net/v2/en/cards/'
        '${Uri.encodeComponent(setId)}-${Uri.encodeComponent(localId)}',
      );

  Future<CardPrice?> fetchPrice(
    String setId,
    String localId,
    CardVariant variant, {
    String? cardId,
  }) async {
    final variantKey = variant.dbKey;
    final cacheCardId = cardId ?? '$setId-$localId';

    TcgdexCardDetail? detail;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final uri = cardUri(setId, localId);
        final (status, body) = await _fetch(uri).timeout(_timeout);
        if (status == 404) {
          detail = null;
          break;
        }
        if (status != 200) {
          detail = null;
          continue;
        }
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) {
          detail = TcgdexCardDetail(
            id: decoded['id'] as String? ?? cacheCardId,
            localId: decoded['localId'] as String?,
            pricing: (decoded['pricing'] as Map?)?.cast<String, dynamic>(),
          );
        }
        break;
      } catch (_) {
        detail = null;
        if (attempt == 0) continue;
      }
    }

    CardPrice? parsed;
    if (detail != null) {
      parsed = parseTcgdexPricing(detail.pricing, variant);
    }

    if (parsed != null) {
      await _writeCache(cacheCardId, variantKey, parsed);
      return parsed;
    }

    final cached = await _readCache(cacheCardId, variantKey);
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) <= _cacheMaxAge) {
      return cached.price.copyWith(fromCache: true);
    }
    return null;
  }

  Future<CardPrice?> fetchPriceForCard(
    CardModel card,
    CardVariant variant,
  ) async {
    final localId = card.number.trim();
    var price = await fetchPrice(card.expansionId, localId, variant,
        cardId: card.id);
    if (price != null) return price;
    final bare = localId.split('/').first.trim();
    if (bare.isNotEmpty && bare != localId) {
      price = await fetchPrice(card.expansionId, bare, variant,
          cardId: card.id);
    }
    return price;
  }

  Future<CachedPrice?> _readCache(String cardId, String variantKey) async {
    try {
      return await _cache?.read(cardId, variantKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(
      String cardId, String variantKey, CardPrice price) async {
    try {
      await _cache?.write(cardId, variantKey, price, DateTime.now());
    } catch (_) {}
  }
}

String formatUsdPrice(double? usd) =>
    usd == null ? 'No price available' : '\$${usd.toStringAsFixed(2)}';

String formatEurPrice(double? eur) =>
    eur == null ? '' : '€${eur.toStringAsFixed(2)}';
