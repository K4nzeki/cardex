import 'dart:convert';
import 'dart:io';

import 'package:cardex/models/card_model.dart';
import 'package:cardex/services/pricing_service.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _pricingOf(Map<String, dynamic> all, String cardId) {
  final entry = (all[cardId] as Map).cast<String, dynamic>();
  return (entry['pricing'] as Map).cast<String, dynamic>();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, dynamic> samples;
  setUpAll(() {
    final f = File('test/fixtures/pricing/samples.json');
    samples = (jsonDecode(f.readAsStringSync()) as Map).cast<String, dynamic>();
  });

  test('normal card: Pikachu normal group, marketPrice USD', () {
    final pricing = _pricingOf(samples, 'base1-58');
    final p = parseTcgdexPricing(pricing, CardVariant.normal);
    expect(p, isNotNull);
    expect(p!.usd, closeTo(5.49, 0.01));
    expect(p.variantUsed, 'normal');
    expect(p.source, 'TCGplayer');
    expect(p.updatedAt, isNotNull);
  });

  test('holo-only card: normal missing falls back to holofoil labelled', () {
    final pricing = _pricingOf(samples, 'base1-4');
    final p = parseTcgdexPricing(pricing, CardVariant.normal);
    expect(p, isNotNull);
    expect(p!.usd, closeTo(991.32, 0.01));
    expect(p.variantUsed, 'holofoil');
    final h = parseTcgdexPricing(pricing, CardVariant.holo);
    expect(h!.usd, closeTo(991.32, 0.01));
    expect(h.variantUsed, 'holofoil');
  });

  test(
    'holo-only card ignores a zero normal quote and uses its holo price',
    () async {
      final card = CardModel(
        id: 'test-holo-only',
        cleanName: 'test',
        displayName: 'Test',
        setCode: 'TST',
        setName: 'Test set',
        number: '1',
        normalizedNumber: '1',
        rarity: 'Rare',
        artist: 'Test',
        imagePath: '',
        expansionId: 'test',
        hasNormal: false,
        hasHolo: true,
      );
      final service = PricingService(
        fetchJson: (uri, {apiKey}) async => (
          200,
          jsonEncode({
            'pricing': {
              'tcgplayer': {
                'normal': {'marketPrice': 0},
                'holofoil': {'marketPrice': 12.5},
              },
            },
          }),
          <String, String>{},
        ),
      );

      final price = await service.fetchPriceForCard(card, CardVariant.normal);
      expect(price?.usd, 12.5);
      expect(price?.variantUsed, 'holofoil');
    },
  );

  test('reverse-holo card: reverse group chosen over normal', () {
    final pricing = _pricingOf(samples, 'swsh9-046');
    final p = parseTcgdexPricing(pricing, CardVariant.reverse);
    expect(p, isNotNull);
    expect(p!.usd, closeTo(0.22, 0.001));
    expect(p.variantUsed, 'reverse-holofoil');
    final n = parseTcgdexPricing(pricing, CardVariant.normal);
    expect(n!.usd, closeTo(0.12, 0.001));
    expect(n.variantUsed, 'normal');
  });

  test('Shiny Vault SV110: tcgplayer null, EUR trend, USD null (never 0)', () {
    final pricing = _pricingOf(samples, 'swsh4.5sv-SV110');
    final p = parseTcgdexPricing(pricing, CardVariant.holo);
    expect(p, isNotNull);
    expect(p!.usd, isNull);
    expect(p.eur, closeTo(4.39, 0.01));
    expect(p.source, 'Cardmarket');
    expect(formatUsdPrice(p.usd), 'No price available');
    expect(formatUsdPrice(p.usd), isNot(contains('\$0.00')));
  });

  test('card with no pricing returns null, not 0', () {
    expect(parseTcgdexPricing(null, CardVariant.normal), isNull);
    expect(parseTcgdexPricing(const {}, CardVariant.normal), isNull);
    expect(
      parseTcgdexPricing({'tcgplayer': null, 'cardmarket': null},
          CardVariant.holo),
      isNull,
    );
    expect(formatUsdPrice(null), 'No price available');
  });

  test('Pokewallet parser parses TCGPlayer prices', () {
    final pwJson = {
      'tcgplayer': {
        'prices': [
          {
            'sub_type_name': 'Holofoil',
            'market_price': 12.50,
          }
        ]
      }
    };
    final p = parsePokewalletPricing(pwJson, CardVariant.holo);
    expect(p, isNotNull);
    expect(p!.usd, 12.50);
    expect(p.source, 'PokéWallet');
    expect(p.variantUsed, 'holofoil');
  });

  test('Pokewallet parser matches variant fallback order', () {
    final pwJson = {
      'tcgplayer': {
        'prices': [
          {'sub_type_name': 'Normal', 'market_price': 1.0},
          {'sub_type_name': 'Reverse Holofoil', 'market_price': 2.0},
        ]
      }
    };
    final p = parsePokewalletPricing(pwJson, CardVariant.reverse);
    expect(p, isNotNull);
    expect(p!.usd, 2.0);
    expect(p.variantUsed, 'reverse-holofoil');

    final p2 = parsePokewalletPricing(pwJson, CardVariant.holo);
    expect(p2, isNotNull);
    // holo missing -> falls back to normal (first in fallback order)
    expect(p2!.usd, 1.0);
    expect(p2.variantUsed, 'normal');
  });

  test('midPrice fallback when marketPrice missing', () {
    final p = parseTcgdexPricing({
      'tcgplayer': {
        'unit': 'USD',
        'updated': '2026-01-01T00:00:00Z',
        'normal': {'midPrice': 3.25, 'lowPrice': 1.0},
      },
    }, CardVariant.normal);
    expect(p!.usd, 3.25);
    expect(p.variantUsed, 'normal');
  });

  test('only show 0 when API really returns 0', () {
    final p = parseTcgdexPricing({
      'tcgplayer': {
        'normal': {'marketPrice': 0},
      },
    }, CardVariant.normal);
    expect(p!.usd, 0.0);
    expect(formatUsdPrice(p.usd), '\$0.00');
  });

  test('set+number URI keeps SV110 verbatim', () {
    expect(
      PricingService.tcgdexUri('swsh4.5sv', 'SV110').toString(),
      'https://api.tcgdex.net/v2/en/cards/swsh4.5sv-SV110',
    );
    expect(
      PricingService.tcgdexUri('base1', '4').toString(),
      'https://api.tcgdex.net/v2/en/cards/base1-4',
    );
  });

  test('fetchPrice 404 returns null without retry storm', () async {
    var calls = 0;
    final svc = PricingService(fetchJson: (uri, {apiKey}) async {
      calls++;
      return (404, 'not found', <String, String>{});
    });
    final p = await svc.fetchPrice('base1', '9999', CardVariant.normal);
    expect(p, isNull);
    expect(calls, 1);
  });

  test('fetchPrice retries once on network error then succeeds', () async {
    var calls = 0;
    final svc = PricingService(fetchJson: (uri, {apiKey}) async {
      calls++;
      if (calls == 1) throw const SocketException('boom');
      return (200, jsonEncode(samples['base1-58']), <String, String>{});
    });
    final p = await svc.fetchPrice('base1', '58', CardVariant.normal);
    expect(p, isNotNull);
    expect(p!.usd, closeTo(5.49, 0.01));
    expect(calls, 2);
  });
  test('TCGdex success caches and fresh cache prevents duplicate network', () async {
    var calls = 0;
    final cache = _FakeCache();
    final svc = PricingService(
      cache: cache,
      fetchJson: (uri, {apiKey}) async {
        calls++;
        return (200, jsonEncode(samples['base1-58']), <String, String>{});
      },
    );
    final a = await svc.fetchPrice('base1', '58', CardVariant.normal, cardId: 'base1-58');
    expect(a!.usd, closeTo(5.49, 0.01));
    expect(calls, 1);
    expect(cache.rows.containsKey('base1-58|normal'), isTrue);
    final b = await svc.fetchPrice('base1', '58', CardVariant.normal, cardId: 'base1-58');
    expect(b!.usd, closeTo(5.49, 0.01));
    expect(b.fromCache, isTrue);
    expect(calls, 1);
  });

  test('concurrent same card+variant dedupes in-flight requests', () async {
    var calls = 0;
    final svc = PricingService(fetchJson: (uri, {apiKey}) async {
      calls++;
      await Future.delayed(const Duration(milliseconds: 20));
      return (200, jsonEncode(samples['base1-58']), <String, String>{});
    });
    final results = await Future.wait([
      svc.fetchPrice('base1', '58', CardVariant.normal, cardId: 'base1-384'),
      svc.fetchPrice('base1', '58', CardVariant.normal, cardId: 'base1-384'),
    ]);
    expect(results.first!.usd, closeTo(5.49, 0.01));
    expect(results.last!.usd, closeTo(5.49, 0.01));
    expect(calls, 1);
  });

  test('Pokewallet 429 and missing key degrade to cache or null', () async {
    final cache = _FakeCache();
    cache.rows['x-1|normal'] = CachedPrice(
      const CardPrice(usd: 2.0, variantUsed: 'normal', source: 'TCGplayer'),
      DateTime.now().subtract(const Duration(hours: 30)),
    );
    final svc = PricingService(
      cache: cache,
      fetchJson: (uri, {apiKey}) async {
        if (uri.toString().contains('pokewallet')) {
          return (429, '{"error":"Rate limit exceeded"}', <String, String>{});
        }
        return (404, 'not found', <String, String>{});
      },
    );
    // No API key configured in test env -> Pokewallet skipped,
    // stale (>24h) cache is still returned as last resort.
    final p = await svc.fetchPrice('x', '1', CardVariant.normal, cardId: 'x-1');
    expect(p, isNotNull);
    expect(p!.usd, 2.0);
    expect(p.fromCache, isTrue);
  });

  test('Pokewallet search sample parses via fixture', () {
    final f = File('test/fixtures/pricing/pokewallet_samples.json');
    final doc = (jsonDecode(f.readAsStringSync()) as Map).cast<String, dynamic>();
    final results = doc['results'] as List;
    final first = (results.first as Map).cast<String, dynamic>();
    final p = parsePokewalletPricing(first, CardVariant.holo);
    expect(p, isNotNull);
    // Real captured sample: Lapras V SV110 Holofoil market_price.
    expect(p!.usd, closeTo(3.82, 0.01));
    expect(p.source, 'PokéWallet');
    expect(p.variantUsed, 'holofoil');
  });

}

class _FakeCache implements PriceCacheStore {
  final Map<String, CachedPrice> rows = {};
  @override
  Future<CachedPrice?> read(String cardId, String variantKey) async =>
      rows['$cardId|$variantKey'];
  @override
  Future<void> write(String cardId, String variantKey, CardPrice price,
      DateTime fetchedAt) async {
    rows['$cardId|$variantKey'] = CachedPrice(price, fetchedAt);
  }
}
