import 'package:cardex/models/card_model.dart';
import 'package:cardex/widgets/card_face.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

CardModel _card(String id, String name) => CardModel(
      id: id,
      cleanName: name.toLowerCase(),
      displayName: name,
      setCode: 'SWSH',
      setName: 'Sword & Shield',
      number: '080/198',
      normalizedNumber: '80',
      rarity: 'Rare Ultra',
      artist: 'Test',
      imagePath: 'https://example.invalid/$id.webp',
      expansionId: 'swsh1',
    );

void main() {
  testWidgets('CardFace defaults to contain (never crops)', (tester) async {
    final face = CardFace(
      card: _card('swsh1-80', 'Morpeko VMAX'),
      variant: CardVariant.normal,
    );
    expect(face.fit, BoxFit.contain);
  });

  testWidgets('collection-style stage keeps 63:88 with no overflow',
      (tester) async {
    // Mirrors the fixed Collection tile geometry: padded stage,
    // centered 63:88 clipped CardFace(contain), badges over corners.
    await tester.pumpWidget(CupertinoApp(
      home: CupertinoPageScaffold(
        child: SizedBox(
          width: 171,
          height: 239,
          child: Container(
            color: const Color(0xFFF0EFEA),
            padding: const EdgeInsets.all(8),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Center(
                  child: AspectRatio(
                    aspectRatio: 63 / 88,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: CardFace(
                        card: _card('swsh1-80', 'Morpeko VMAX'),
                        variant: CardVariant.normal,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ),
                const Positioned(
                  top: 8,
                  left: 8,
                  child: Text('\$4.50'),
                ),
                const Positioned(
                  top: 8,
                  right: 8,
                  child: Text('×1'),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    final size = tester.getSize(find.byType(CardFace));
    expect(size.width / size.height, closeTo(63 / 88, 0.01));
    expect(find.text('\$4.50'), findsOneWidget);
    expect(find.text('×1'), findsOneWidget);
  });
}
