import 'package:cardex/models/card_model.dart';
import 'package:cardex/widgets/card_back.dart';
import 'package:cardex/widgets/card_face.dart';
import 'package:cardex/widgets/variant_tile.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

CardModel _card() => const CardModel(
  id: 'sv1-025',
  cleanName: 'pikachu',
  displayName: 'Pikachu',
  setCode: 'SVI',
  setName: 'Scarlet & Violet',
  number: '025/198',
  normalizedNumber: '25',
  rarity: 'Common',
  artist: 'Test',
  imagePath: 'https://example.invalid/sv1-025.webp',
  expansionId: 'sv1',
  hasNormal: true,
  hasHolo: true,
  hasReverse: true,
);

void main() {
  testWidgets(
    'locked variant renders CardBack + lock + name only (no card data)',
    (tester) async {
      await tester.pumpWidget(
        CupertinoApp(
          home: CupertinoPageScaffold(
            child: Center(
              child: SizedBox(
                width: 96,
                child: VariantTile(
                  variant: CardVariant.holo,
                  ownedCard: null, // locked: no CardModel enters the tile
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(CardBack), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.lock_fill), findsOneWidget);
      expect(find.text('Holofoil'), findsOneWidget);
      // Locked tile structurally cannot contain the card or its image.
      expect(find.byType(CardFace), findsNothing);
      // No metadata: no name/rarity/artwork text, no price text.
      expect(find.text('Pikachu'), findsNothing);
      expect(find.textContaining('\$'), findsNothing);
    },
  );

  testWidgets('owned variant renders CardFace + name', (tester) async {
    await tester.pumpWidget(
      CupertinoApp(
        home: CupertinoPageScaffold(
          child: Center(
            child: SizedBox(
              width: 96,
              child: VariantTile(
                variant: CardVariant.normal,
                ownedCard: _card(),
                onTap: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(CardFace), findsOneWidget);
    expect(find.text('Standard'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.lock_fill), findsNothing);
  });
}
