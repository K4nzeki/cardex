import 'package:flutter_test/flutter_test.dart';
import 'package:cardex/services/pokemon_api_service.dart';

void main() {
  group('PokemonApiService', () {
    test('chooseImagePath prefers catalog URL over imageBase', () {
      expect(
        chooseImagePath(
          'https://storage.example.com/cards/123.webp',
          'https://images.tcgdex.net/en/set/1',
        ),
        'https://storage.example.com/cards/123.webp',
      );
    });

    test('chooseImagePath falls back to imageBase for new cards', () {
      expect(
        chooseImagePath(null, 'https://images.tcgdex.net/en/set/1'),
        'https://images.tcgdex.net/en/set/1/high.webp',
      );
    });

    test('chooseImagePath returns empty if both are empty', () {
      expect(chooseImagePath(null, ''), '');
    });
  });
}
