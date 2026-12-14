import 'package:cardex/core/card_access_policy.dart';
import 'package:cardex/models/card_model.dart';
import 'package:cardex/services/ownership_service.dart';
import 'package:cardex/widgets/card_back.dart';
import 'package:cardex/widgets/card_face.dart';
import 'package:cardex/widgets/locked_card_tile.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

CardModel _card(String id, String expansionId) => CardModel(
      id: id,
      cleanName: 'secret',
      displayName: 'Secret Name',
      setCode: 'XXX',
      setName: 'Secret Set',
      number: '042/100',
      normalizedNumber: '42',
      rarity: 'Secret Rare',
      artist: 'Secret Artist',
      imagePath: 'https://example.invalid/$id.webp',
      expansionId: expansionId,
    );

Widget _host(Widget child) => CupertinoApp(
      home: CupertinoPageScaffold(
        child: Center(
          child: SizedBox(width: 126, height: 176, child: child),
        ),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => OwnershipService.instance.debugReset());
  tearDown(() => OwnershipService.instance.debugReset());

  testWidgets('(a) locked tile renders CardBack, lock badge, and number',
      (tester) async {
    const stub =
        LockedCardStub(id: 'sv1-042', expansionId: 'sv1', localId: '042/100');
    await tester.pumpWidget(_host(const LockedCardTile(stub: stub)));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(CardBack), findsOneWidget);
    final back = tester.widget<CardBack>(find.byType(CardBack));
    expect(back.locked, isTrue);
    expect(find.byType(LockedBadge), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.lock_fill), findsOneWidget);
    expect(find.text('#042/100'), findsOneWidget);
  });

  testWidgets('(b) tile tree has no card name and no art image', (tester) async {
    final card = _card('sv1-042', 'sv1');
    final item = toDisplayItem(card, CardAccessContext.browse);
    expect(item, isA<LockedCardStub>());
    await tester.pumpWidget(_host(LockedCardTile(stub: item as LockedCardStub)));
    await tester.pump();
    expect(find.text('Secret Name'), findsNothing);
    expect(find.textContaining('Secret', skipOffstage: false), findsNothing);
    expect(find.byType(CardFace), findsNothing);
  });

  testWidgets('(c) every locked expansion uses the same official back',
      (tester) async {
    for (final exp in ['A1', 'sv1', 'miscp']) {
      await tester.pumpWidget(_host(LockedCardTile(
        stub: LockedCardStub(id: 'x-1', expansionId: exp, localId: '001'),
      )));
      await tester.pump();
      expect(find.byType(CardBack), findsOneWidget, reason: exp);
    }
  });

  testWidgets('(e) owned card shows CardFace; back only while loading',
      (tester) async {
    final card = _card('sv1-042', 'sv1');
    OwnershipService.instance.debugSetOwned(card.id, true);
    expect(toDisplayItem(card, CardAccessContext.browse), isA<CardModel>());
    await tester.pumpWidget(_host(
      CardFace(card: card, variant: CardVariant.normal),
    ));
    await tester.pump();
    // Allowed: the official back shows while the real image loads or
    // errors (HTTP is stubbed to 400 in tests). The tile is a
    // CardFace, never a LockedCardTile.
    expect(find.byType(CardFace), findsOneWidget);
    expect(find.byType(LockedCardTile), findsNothing);
    expect(find.byType(LockedBadge), findsNothing);
  });

  testWidgets('(f) onAdded switches tile from back to full card',
      (tester) async {
    final card = _card('sv1-099', 'sv1');
    OwnershipService.instance.debugSetOwned(card.id, false);

    Widget gated() {
      final item = toDisplayItem(card, CardAccessContext.browse);
      if (item is LockedCardStub) return LockedCardTile(stub: item);
      return const Text('FULL-CARD');
    }

    await tester.pumpWidget(_host(
      ValueListenableBuilder<int>(
        valueListenable: OwnershipService.instance.revision,
        builder: (_, _, _) => gated(),
      ),
    ));
    await tester.pump();
    expect(find.byType(CardBack), findsOneWidget);

    OwnershipService.instance.debugSetOwned(card.id, true);
    await tester.pump();
    expect(find.byType(CardBack), findsNothing);
    expect(find.text('FULL-CARD'), findsOneWidget);
  });

  testWidgets('locked sheet keeps text/buttons and shows the back',
      (tester) async {
    await tester.pumpWidget(CupertinoApp(
      home: CupertinoPageScaffold(
        child: Builder(
          builder: (context) => CupertinoButton(
            child: const Text('open'),
            onPressed: () => showLockedCardSheet(context),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Locked — add or scan this card to unlock it'),
        findsOneWidget);
    expect(find.text('Add a card'), findsOneWidget);
    expect(find.text('Scan a card'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.byType(CardBack), findsOneWidget);
  });

  testWidgets('CardFace with no image shows CardBack while loading/error',
      (tester) async {
    final card = CardModel(
      id: 'exu-a',
      cleanName: 'a',
      displayName: 'A',
      setCode: 'EXU',
      setName: 'Unown',
      number: 'A',
      normalizedNumber: 'a',
      rarity: 'Common',
      artist: 'X',
      imagePath: '',
      expansionId: 'exu',
    );
    await tester.pumpWidget(_host(
      CardFace(card: card, variant: CardVariant.normal),
    ));
    await tester.pump();
    expect(find.byType(CardBack), findsOneWidget);
  });
}
