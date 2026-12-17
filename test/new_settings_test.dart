import 'package:cardex/models/card_model.dart';
import 'package:cardex/screens/add_card_screen.dart';
import 'package:cardex/screens/settings_screen.dart';
import 'package:cardex/services/appearance_service.dart';
import 'package:cardex/services/pricing_service.dart';
import 'package:cardex/widgets/card_face.dart';
import 'package:cardex/widgets/variant_tile.dart';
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
  imagePath: 'https://example.invalid/base1-58.webp',
  expansionId: 'base1',
  hasNormal: true,
  hasHolo: true,
  hasReverse: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(setupCatalogFixture);
  tearDownAll(teardownCatalogFixture);

  testWidgets(
    'locked variants make zero price/image-loader calls; unlock loads',
    (tester) async {
      var priceCalls = 0;
      PricingService.instance.debugFetchJson = (uri, {apiKey}) async {
        priceCalls++;
        return (200, '{}', <String, String>{});
      };

      await tester.pumpWidget(
        CupertinoApp(home: AddCardScreen(initialCard: _card())),
      );
      await tester.pump();
      // Let real FFI DB counts load (fake-async pumps don't complete IO).
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // All variants of the matched card are shown as tiles.
      expect(find.byType(VariantTile), findsWidgets);

      // Normal is selectable for every card and may load its fallback
      // printing price. Other unowned variants remain locked and price-free.
      final normalPriceCalls = priceCalls;
      expect(
        find.byKey(const ValueKey('variant-tile-normal-available')),
        findsOneWidget,
      );

      // Tap a locked tile -> confirm dialog with the variant name.
      final lockedHolo = find.byKey(const ValueKey('variant-tile-holo-locked'));
      expect(lockedHolo, findsOneWidget);
      await tester.tap(lockedHolo);
      await tester.pumpAndSettle();
      expect(find.text('Add Holofoil to your collection?'), findsOneWidget);

      // Cancel: still locked, still no calls.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('variant-tile-holo-locked')),
        findsOneWidget,
      );
      expect(priceCalls, normalPriceCalls);

      // Confirm: now owned, image may load and price fetch allowed.
      await tester.ensureVisible(lockedHolo);
      await tester.pump();
      await tester.tap(lockedHolo);
      await tester.pumpAndSettle();
      expect(find.text('Add Holofoil to your collection?'), findsOneWidget);
      await tester.tap(find.widgetWithText(CupertinoDialogAction, 'Add'));
      await tester.pumpAndSettle();
      // Dialog must be gone: the confirm handler has resumed and the
      // DB write (sqflite-ffi, real async IO) is now in flight.
      expect(find.text('Add Holofoil to your collection?'), findsNothing);

      // Interleave real-async windows (DB IO completes there) with
      // frame pumps (setState/rebuild happens there) until the tile
      // flips to owned.
      final ownedKeyProbe = const ValueKey('variant-tile-holo-owned');
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        });
        await tester.pump();
        if (find.byKey(ownedKeyProbe).evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();

      // Verify: locked key removed, owned key appeared (its CardFace
      // image may now load) and selecting the owned variant loads
      // its price. The load is async IO: wait for the stub to fire.
      final ownedKey = const ValueKey('variant-tile-holo-owned');
      final lockedKey = const ValueKey('variant-tile-holo-locked');
      expect(find.byKey(lockedKey), findsNothing);
      expect(find.byKey(ownedKey), findsOneWidget);
      final ownedTile = find.byKey(ownedKey);
      expect(
        find.descendant(of: ownedTile, matching: find.byType(CardFace)),
        findsOneWidget,
      );
      await tester.tap(ownedTile);
      for (var i = 0; i < 12 && priceCalls == 0; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        });
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(
        priceCalls,
        greaterThan(0),
        reason: 'price loads only after unlock',
      );
      // Drain the price fetch's timeout timers before teardown.
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'settings has Dark Mode/Profile/Legal and none of the removed items',
    (tester) async {
      await tester.pumpWidget(const CupertinoApp(home: SettingsScreen()));
      await tester.pump();

      // Removed items must be absent.
      expect(find.text('Download pack'), findsNothing);
      expect(find.text('Delete offline images'), findsNothing);
      expect(find.text('PokéWallet API Key'), findsNothing);
      expect(find.text('PRICING API'), findsNothing);
      expect(find.text('Import from file'), findsNothing);
      expect(find.textContaining('Download pack'), findsNothing);
      expect(find.textContaining('Delete offline images'), findsNothing);

      // New sections present.
      expect(find.text('Dark Mode'), findsOneWidget);
      expect(find.text('Light'), findsWidgets);
      expect(find.text('Dark'), findsWidgets);
      expect(find.text('System'), findsWidgets);
      expect(find.text('Profile'), findsOneWidget);
      expect(find.text('Display name'), findsOneWidget);
      expect(find.text('Legal & Terms'), findsOneWidget);
    },
  );

  testWidgets('dark mode choice persists across recreate', (tester) async {
    AppearanceService.instance.debugSetMode(AppearanceMode.dark);
    expect(AppearanceService.instance.mode, AppearanceMode.dark);

    await tester.pumpWidget(const CupertinoApp(home: SizedBox.shrink()));
    await tester.pump();
    expect(AppearanceService.instance.mode, AppearanceMode.dark);

    AppearanceService.instance.debugSetMode(AppearanceMode.light);
    await tester.pumpWidget(const CupertinoApp(home: SizedBox.shrink()));
    await tester.pump();
    expect(AppearanceService.instance.mode, AppearanceMode.light);
  });
}
