import 'dart:convert';
import 'dart:io';

import 'package:cardex/models/card_model.dart';
import 'package:cardex/screens/card_detail_screen.dart';
import 'package:cardex/services/ownership_service.dart';
import 'package:cardex/services/pricing_service.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_fixture.dart';

CardModel _card() => const CardModel(
  id: 'base1-58',
  cleanName: 'pikachu',
  displayName: 'Pikachu',
  setCode: 'BS',
  setName: 'Base Set',
  number: '58',
  normalizedNumber: '58',
  rarity: 'Common',
  artist: 'Mitsuhiro Arita',
  imagePath: '',
  expansionId: 'base1',
);

void _stubLivePrice() {
  PricingService.instance.debugFetchJson = (uri, {apiKey}) async {
    return (
      200,
      jsonEncode({
        'id': 'base1-58',
        'localId': '58',
        'pricing': {
          'tcgplayer': {
            'unit': 'USD',
            'updated': '2026-12-14T00:00:00Z',
            'normal': {'marketPrice': 5.49, 'midPrice': 5.52},
          },
          'cardmarket': {
            'unit': 'EUR',
            'updated': '2026-12-14T00:00:00Z',
            'trend': 5.35,
          },
        },
      }),
      <String, String>{},
    );
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(setupCatalogFixture);
  tearDownAll(teardownCatalogFixture);

  setUp(() {
    _stubLivePrice();
    OwnershipService.instance.debugReset();
    OwnershipService.instance.debugSetOwned('base1-58', true);
  });

  testWidgets('detail has no price widgets (Section 2: pricing removed)', (
    tester,
  ) async {
    await tester.pumpWidget(
      CupertinoApp(home: CardDetailScreen(card: _card())),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // Card detail must not show any pricing UI anymore.
    expect(find.textContaining('Market:'), findsNothing);
    expect(find.textContaining('Market value'), findsNothing);
    expect(find.textContaining('Total value'), findsNothing);
    expect(find.textContaining('Price details'), findsNothing);
    expect(find.textContaining('\$5.49'), findsNothing);
    expect(find.textContaining('No price available'), findsNothing);
    expect(find.textContaining('Cardmarket'), findsNothing);
    expect(find.textContaining('€'), findsNothing);
    // Kept content: name, set, rarity, collection status.
    expect(find.text('Pikachu'), findsOneWidget);
    expect(find.text('Common'), findsOneWidget);
  });

  test('no screen falls back to mock prices or EUR labels anymore', () {
    final collection = File('lib/screens/collection_screen.dart')
        .readAsStringSync();
    final detail = File('lib/screens/card_detail_screen.dart')
        .readAsStringSync();
    final addCard = File('lib/screens/add_card_screen.dart').readAsStringSync();
    expect(collection, isNot(contains('priceForVariant')));
    expect(collection, isNot(contains('\$2.50')));
    expect(detail, isNot(contains('Cardmarket (EUR)')));
    expect(detail, isNot(contains('_eurSubLabel')));
    expect(detail, isNot(contains('PricingService')));
    expect(detail, isNot(contains('formatCurrency')));
    expect(addCard, isNot(contains('_eurLine')));
    expect(addCard, isNot(contains('Cardmarket')));
  });
}
