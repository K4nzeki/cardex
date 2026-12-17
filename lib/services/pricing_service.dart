import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../database/database_service.dart';
import '../models/card_model.dart';

/// Real market price for one card printing + finish, from TCGdex or PokéWallet.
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

CardVariant? variantForPricingKey(String key) => switch (key) {
      'normal' => CardVariant.normal,
      'holofoil' => CardVariant.holo,
      'reverse-holofoil' => CardVariant.reverse,
      '1st-edition' => CardVariant.firstEdition,
      _ => null,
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

CardPrice? parsePokewalletPricing(
  Map<String, dynamic>? jsonBody,
  CardVariant variant,
) {
  if (jsonBody == null || jsonBody.isEmpty) return null;
  final tcg = jsonBody['tcgplayer'];
  if (tcg is! Map) return null;

  final pricesList = tcg['prices'];
  if (pricesList is! List) return null;

  final groups = <String, Map<String, dynamic>>{};
  DateTime? updatedAt;

  for (final p in pricesList) {
    if (p is! Map) continue;
    final subType = (p['sub_type_name'] as String? ?? '').toLowerCase();
    final dt = _asDate(p['updated_at']);
    if (dt != null) updatedAt = dt;

    String key = 'normal';
    if (subType.contains('holo') && !subType.contains('reverse')) {
      key = 'holofoil';
    } else if (subType.contains('reverse')) {
      key = 'reverse-holofoil';
    } else if (subType.contains('1st') || subType.contains('first')) {
      key = '1st-edition';
    } else if (subType.contains('normal') || subType.contains('unlimited')) {
      key = 'normal';
    }
    groups[key] = p.cast<String, dynamic>();
  }

  double? usd;
  String? usedKey;
  final wanted = tcgplayerKeyFor(variant);
  final candidates = <String>[
    ?wanted,
    ..._fallbackOrder.where((k) => k != wanted),
  ];

  for (final key in candidates) {
    final g = groups[key];
    if (g == null) continue;
    final value = _asDouble(g['market_price']) ?? _asDouble(g['mid_price']);
    if (value != null) {
      usd = value;
      usedKey = key;
      break;
    }
  }

  if (usd == null) return null;
  return CardPrice(
    usd: usd,
    eur: null,
    variantUsed: usedKey ?? 'pokewallet',
    updatedAt: updatedAt,
    source: 'PokéWallet',
  );
}

class TcgdexCardDetail {
  final String id;
  final String? localId;
  final Map<String, dynamic>? pricing;
  const TcgdexCardDetail({required this.id, this.localId, this.pricing});
}

typedef PricingFetch = Future<(int, String, Map<String, String>)> Function(Uri uri, {String? apiKey});

Future<(int, String, Map<String, String>)> _defaultFetchJson(Uri uri, {String? apiKey}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 10));
    req.headers.set('User-Agent', 'CardexApp/1.0');
    if (apiKey != null && apiKey.isNotEmpty) {
      req.headers.set('X-API-Key', apiKey);
    }
    final resp = await req.close().timeout(const Duration(seconds: 10));
    final body = await resp.transform(utf8.decoder).join();
    final headers = <String, String>{};
    resp.headers.forEach((name, values) {
      if (values.isNotEmpty) headers[name] = values.first;
    });
    return (resp.statusCode, body, headers);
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
    this._cacheMaxAge = const Duration(hours: 24),
  })  : _fetchJson = fetchJson ?? _defaultFetchJson;

  PricingService._shared()
      : _fetchJson = _defaultFetchJson,
        _cache = null,
        _timeout = const Duration(seconds: 10),
        _cacheMaxAge = const Duration(hours: 24);

  static final PricingService instance = PricingService._shared();

  final PricingFetch _fetchJson;
  PriceCacheStore? _cache;
  final Duration _timeout;
  final Duration _cacheMaxAge;

  final Map<String, Future<CardPrice?>> _inFlight = {};

  void attachCache(PriceCacheStore store) => _cache = store;

  set debugFetchJson(PricingFetch f) => _fetchJsonOverride = f;
  PricingFetch? _fetchJsonOverride;
  PricingFetch get _fetch => _fetchJsonOverride ?? _fetchJson;

  static Uri tcgdexUri(String setId, String localId) => Uri.parse(
        'https://api.tcgdex.net/v2/en/cards/'
        '${Uri.encodeComponent(setId)}-${Uri.encodeComponent(localId)}',
      );

  static Uri pokewalletSearchUri(String query) => Uri.parse(
        'https://api.pokewallet.io/search?q=${Uri.encodeComponent(query)}',
      );

  Future<String?> _getApiKey() async {
    try {
      const envKey = String.fromEnvironment('POKEWALLET_API_KEY');
      if (envKey.isNotEmpty) return envKey;
      return await DatabaseService.instance.getSetting('pokewallet_api_key');
    } catch (_) {
      return null;
    }
  }

  Future<CardPrice?> fetchPrice(
    String setId,
    String localId,
    CardVariant variant, {
    String? cardId,
    String? cleanName,
  }) async {
    final variantKey = variant.dbKey;
    final cacheCardId = cardId ?? '$setId-$localId';
    final inflightKey = '$cacheCardId-$variantKey';

    if (_inFlight.containsKey(inflightKey)) {
      return _inFlight[inflightKey]!;
    }

    final future = _fetchPriceInner(setId, localId, variant, cacheCardId, variantKey, cleanName);
    _inFlight[inflightKey] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(inflightKey);
    }
  }

  Future<CardPrice?> _fetchPriceInner(
    String setId,
    String localId,
    CardVariant variant,
    String cacheCardId,
    String variantKey,
    String? cleanName,
  ) async {
    final cached = await _readCache(cacheCardId, variantKey);
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) <= _cacheMaxAge) {
      return cached.price.copyWith(fromCache: true);
    }

    TcgdexCardDetail? detail;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final uri = tcgdexUri(setId, localId);
        final (status, body, _) = await _fetch(uri).timeout(_timeout);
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

    CardPrice? parsed = detail != null ? parseTcgdexPricing(detail.pricing, variant) : null;

    if (parsed == null || parsed.usd == null) {
      final apiKey = await _getApiKey();
      if (apiKey != null && apiKey.isNotEmpty) {
        for (var attempt = 0; attempt < 2; attempt++) {
          try {
            final query = cleanName != null && cleanName.isNotEmpty
                ? '$cleanName $localId'
                : '$setId $localId';
            final uri = pokewalletSearchUri(query);
            final (status, body, _) = await _fetch(uri, apiKey: apiKey).timeout(_timeout);
            if (status == 429) {
              break;
            }
            if (status == 200) {
              final decoded = jsonDecode(body);
              if (decoded is Map<String, dynamic>) {
                final results = decoded['results'] as List? ?? [];
                for (final r in results) {
                  if (r is Map<String, dynamic>) {
                    final info = r['card_info'] as Map<String, dynamic>? ?? {};
                    final num = (info['card_number'] as String? ?? '').trim();
                    // PokéWallet prints "SV110/SV122"; the catalog's
                    // localId is "SV110". Accept exact, bare, or the
                    // part before '/' on either side.
                    final bareNum = num.split('/').first.trim().toLowerCase();
                    final want = localId.split('/').first.trim().toLowerCase();
                    if (bareNum == want ||
                        num.toLowerCase() == localId.toLowerCase()) {
                      parsed = parsePokewalletPricing(r, variant);
                      if (parsed != null && parsed.usd != null) break;
                    }
                  }
                }
              }
            }
            if (parsed != null && parsed.usd != null) break;
          } catch (_) {
            if (attempt == 0) continue;
          }
        }
      }
    }

    if (parsed != null) {
      await _writeCache(cacheCardId, variantKey, parsed);
      return parsed;
    }

    if (cached != null) {
      return cached.price.copyWith(fromCache: true);
    }

    return null;
  }

  Future<CardPrice?> fetchPriceForCard(
    CardModel card,
    CardVariant variant,
  ) async {
    final price = await _fetchPriceForCardVariant(card, variant);
    if (variant != CardVariant.normal || card.hasNormal) return price;
    if (price != null &&
        price.hasUsd &&
        variantForPricingKey(price.variantUsed) != CardVariant.normal) {
      return price;
    }

    CardPrice? fallbackWithoutUsd;
    for (final existingVariant in CardVariant.values.where(
      (candidate) =>
          candidate != CardVariant.normal && candidate.existsOn(card),
    )) {
      final candidate = await _fetchPriceForCardVariant(card, existingVariant);
      if (candidate == null) continue;
      final usedVariant = variantForPricingKey(candidate.variantUsed);
      if (candidate.hasUsd && usedVariant != CardVariant.normal) {
        return candidate;
      }
      if (candidate.hasAny && fallbackWithoutUsd == null) {
        fallbackWithoutUsd = candidate;
      }
    }

    if (fallbackWithoutUsd != null) return fallbackWithoutUsd;
    return variantForPricingKey(price?.variantUsed ?? '') == CardVariant.normal
        ? null
        : price;
  }

  Future<CardPrice?> _fetchPriceForCardVariant(
    CardModel card,
    CardVariant variant,
  ) async {
    final localId = card.number.trim();
    var price = await fetchPrice(card.expansionId, localId, variant,
        cardId: card.id, cleanName: card.cleanName);
    if (price != null) return price;
    final bare = localId.split('/').first.trim();
    if (bare.isNotEmpty && bare != localId) {
      price = await fetchPrice(card.expansionId, bare, variant,
          cardId: card.id, cleanName: card.cleanName);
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
