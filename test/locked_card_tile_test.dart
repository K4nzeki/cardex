import 'package:cardex/core/card_access_policy.dart';
import 'package:cardex/core/card_back_resolver.dart';
import 'package:cardex/models/card_model.dart';
import 'package:cardex/services/ownership_service.dart';
import 'package:cardex/widgets/card_back_face.dart';
import 'package:cardex/widgets/card_face.dart';
import 'package:cardex/widgets/locked_card_tile.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

CardModel _card(String id, String expansionId,
        {String displayName = 'Secret Name'}) =>
    CardModel(
      id: id,
      cleanName: 'secret',
      displayName: displayName,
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

  setUp(() {
    debugResetCardBackCache();
    for (final key in const [
      'international',
      'japanese',
      'pocket',
      'trainer_deck',
      'ancient_mew',
      'worlds_deck',
    ]) {
      debugSetCardBackAvailable(key, false);
    }
    CardBackResolver.instance.reset();
    OwnershipService.instance.debugReset();
  });

  tearDown(() {
    CardBackResolver.instance.reset();
    OwnershipService.instance.debugReset();
    debugResetCardBackCache();
  });

  testWidgets(
      '(a) locked tile renders CardBackFace, lock badge, and number',
      (tester) async {
    const stub = LockedCardStub(id: 'sv1-042', expansionId: 'sv1', localId: '042/100');
    await tester.pumpWidget(_host(const LockedCardTile(stub: stub)));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(CardBackFace), findsOneWidget);
    expect(find.byType(LockedBadge), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.lock_fill), findsOneWidget);
    expect(find.text('#042/100'), findsOneWidget);
    expect(kShowLockedCardNumber, isTrue);
  });

  testWidgets('(b) tile tree has no card name and no network image',
      (tester) async {
    final card = _card('sv1-042', 'sv1');
    final item = toDisplayItem(card, CardAccessContext.browse);
    expect(item, isA<LockedCardStub>());
    final stub = item as LockedCardStub;
    // Stub physically carries no name/art fields.
    expect(stub.id, 'sv1-042');

    await tester.pumpWidget(_host(LockedCardTile(stub: stub)));
    await tester.pump();
    expect(find.text('Secret Name'), findsNothing);
    expect(find.textContaining('Secret', skipOffstage: false), findsNothing);
    expect(find.byType(Image), findsNothing,
        reason: 'no asset present → placeholder, never a network image');
    expect(find.byType(CardFace), findsNothing);
  });

  testWidgets('(c) Pocket expansion resolves the pocket back key',
      (tester) async {
    CardBackResolver.instance.init(const [
      ExpansionModel(
          id: 'A1', name: 'Genetic Apex', series: 'Pokémon TCG Pocket'),
      ExpansionModel(id: 'sv1', name: 'Scarlet & Violet', series: 'Scarlet & Violet'),
    ]);
    const stub = LockedCardStub(id: 'A1-001', expansionId: 'A1', localId: '001');
    await tester.pumpWidget(_host(const LockedCardTile(stub: stub)));
    await tester.pump();
    final face = tester.widget<CardBackFace>(find.byType(CardBackFace));
    expect(face.backKey, 'pocket');
  });

  testWidgets('(d) Ancient Mew override resolves the ancient_mew key',
      (tester) async {
    CardBackResolver.instance.init(const [
      ExpansionModel(id: 'miscp', name: 'Miscellaneous Promos', series: 'Miscellaneous'),
    ]);
    const stub =
        LockedCardStub(id: 'miscp-001', expansionId: 'miscp', localId: '001');
    await tester.pumpWidget(_host(const LockedCardTile(stub: stub)));
    await tester.pump();
    final face = tester.widget<CardBackFace>(find.byType(CardBackFace));
    expect(face.backKey, 'ancient_mew');
  });

  testWidgets('(e) owned card shows the full normal tile, not the back',
      (tester) async {
    final card = _card('sv1-042', 'sv1');
    OwnershipService.instance.debugSetOwned(card.id, true);
    final item = toDisplayItem(card, CardAccessContext.browse);
    expect(item, isA<CardModel>());
    expect(canReveal(card.id, CardAccessContext.browse), isTrue);

    // The Browse-equivalent branch: owned → CardFace, never a back.
    await tester.pumpWidget(_host(
      CardFace(card: card, variant: CardVariant.normal),
    ));
    await tester.pump();
    expect(find.byType(CardBackFace), findsNothing);
    expect(find.byType(LockedCardTile), findsNothing);
  });

  testWidgets(
      '(f) onAdded switches the tile from back to full card, no restart',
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
    expect(find.byType(CardBackFace), findsOneWidget);
    expect(find.text('FULL-CARD'), findsNothing);

    OwnershipService.instance.debugSetOwned(card.id, true);
    await tester.pump();
    expect(find.byType(CardBackFace), findsNothing);
    expect(find.text('FULL-CARD'), findsOneWidget);
  });

  testWidgets('locked sheet keeps its text/buttons and shows the back',
      (tester) async {
    CardBackResolver.instance.init(const [
      ExpansionModel(
          id: 'A1', name: 'Genetic Apex', series: 'Pokémon TCG Pocket'),
    ]);
    await tester.pumpWidget(CupertinoApp(
      home: CupertinoPageScaffold(
        child: Builder(
          builder: (context) => CupertinoButton(
            child: const Text('open'),
            onPressed: () => showLockedCardSheet(
              context,
              stub: const LockedCardStub(
                  id: 'A1-001', expansionId: 'A1', localId: '001'),
            ),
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
    expect(find.byType(CardBackFace), findsOneWidget);
    expect(tester.widget<CardBackFace>(find.byType(CardBackFace)).backKey,
        'pocket');
  });

  testWidgets('perf sanity: 200 locked tiles share one probe per key',
      (tester) async {
    // Fresh availability cache so resolveCardBacks actually probes.
    debugResetCardBackCache();
    expect(loadCount, 0);

    CardBackResolver.instance.init(const [
      ExpansionModel(
          id: 'A1', name: 'Genetic Apex', series: 'Pokémon TCG Pocket'),
      ExpansionModel(
          id: 'sv1', name: 'Scarlet & Violet', series: 'Scarlet & Violet'),
    ]);

    // Probe once at startup (as main() does), then build 200 tiles.
    await resolveCardBacks(const ['international', 'pocket']);
    final probesAfterStartup = loadCount;
    expect(probesAfterStartup, 2,
        reason: 'one manifest probe per used key');

    await tester.pumpWidget(CupertinoApp(
      home: CupertinoPageScaffold(
        child: GridView.builder(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            childAspectRatio: 0.68,
            crossAxisSpacing: 10,
            mainAxisSpacing: 12,
          ),
          itemCount: 200,
          itemBuilder: (_, i) => LockedCardTile(
            stub: LockedCardStub(
              id: 'c-$i',
              expansionId: i.isEven ? 'A1' : 'sv1',
              localId: '$i',
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Building 200 tiles must not re-probe the bundle per tile.
    expect(loadCount, probesAfterStartup);
    expect(debugCardBackProviderCount, lessThanOrEqualTo(2),
        reason: 'one shared provider per key, not per tile');
  });
}
