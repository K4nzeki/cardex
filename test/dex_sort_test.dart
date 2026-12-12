import 'package:flutter_test/flutter_test.dart';
import 'package:cardex/models/card_item.model.dart';

void main() {
  group('Pokédex Sort Logic Tests', () {
    final cards = [
      CardItem(
        cardId: '1',
        name: 'Bulbasaur',
        dexId: 1,
        variant: 'Normal',
        localImagePath: 'c1.webp',
        priceUsd: 10.0,
        scannedAt: 100,
        expansionId: 'base1',
      ),
      CardItem(
        cardId: '25',
        name: 'Pikachu',
        dexId: 25,
        variant: 'Normal',
        localImagePath: 'c2.webp',
        priceUsd: 50.0,
        scannedAt: 200,
        expansionId: 'base1',
      ),
      CardItem(
        cardId: '99',
        name: 'Unknown Dex Card',
        dexId: null,
        variant: 'Normal',
        localImagePath: 'c3.webp',
        priceUsd: 5.0,
        scannedAt: 300,
        expansionId: 'base1',
      ),
    ];

    test('Dex Ascending sort places nulls last and sorts ascending', () {
      final sorted = List<CardItem>.from(cards)..sort((a, b) {
        if (a.dexId == null && b.dexId == null) return a.name.compareTo(b.name);
        if (a.dexId == null) return 1; // nulls last
        if (b.dexId == null) return -1;
        return a.dexId!.compareTo(b.dexId!);
      });

      expect(sorted[0].dexId, 1);
      expect(sorted[1].dexId, 25);
      expect(sorted[2].dexId, isNull);
    });

    test('Dex Descending sort places nulls last and sorts descending', () {
      final sorted = List<CardItem>.from(cards)..sort((a, b) {
        if (a.dexId == null && b.dexId == null) return a.name.compareTo(b.name);
        if (a.dexId == null) return 1; // nulls last
        if (b.dexId == null) return -1;
        return b.dexId!.compareTo(a.dexId!);
      });

      expect(sorted[0].dexId, 25);
      expect(sorted[1].dexId, 1);
      expect(sorted[2].dexId, isNull);
    });
  });
}
