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
    // Charizard has only holofoil; asking for normal must fall back.
    final p = parseTcgdexPricing(pricing, CardVariant.normal);
    expect(p, isNotNull);
    expect(p!.usd, closeTo(991.32, 0.01));
    expect(p.variantUsed, 'holofoil');
    // Asked as holo directly: same group, correct.
    final h = parseTcgdexPricing(pricing, CardVariant.holo);
    expect(h!.usd, closeTo(991.32, 0.01));
    expect(h.variantUsed, 'holofoil');
  });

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
      PricingService.cardUri('swsh4.5sv', 'SV110').toString(),
      'https://api.tcgdex.net/v2/en/cards/swsh4.5sv-SV110',
    );
    expect(
      PricingService.cardUri('base1', '4').toString(),
      'https://api.tcgdex.net/v2/en/cards/base1-4',
    );
  });

  test('fetchPrice 404 returns null without retry storm', () async {
    var calls = 0;
    final svc = PricingService(fetchJson: (uri) async {
      calls++;
      return (404, 'not found');
    });
    final p = await svc.fetchPrice('base1', '9999', CardVariant.normal);
    expect(p, isNull);
    expect(calls, 1);
  });

  test('fetchPrice retries once on network error then succeeds', () async {
    var calls = 0;
    final svc = PricingService(fetchJson: (uri) async {
      calls++;
      if (calls == 1) throw const SocketException('boom');
      return (200, jsonEncode(samples['base1-58']));
    });
    final p = await svc.fetchPrice('base1', '58', CardVariant.normal);
    expect(p, isNotNull);
    expect(p!.usd, closeTo(5.49, 0.01));
    expect(calls, 2);
  });
}
