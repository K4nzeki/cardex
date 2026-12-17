import 'dart:async';

import 'package:cardex/database/database_service.dart';
import 'package:cardex/models/card_model.dart';
import 'package:cardex/scanner/scan_save_guard.dart';
import 'package:cardex/services/collection_change_notifier.dart';
import 'package:cardex/services/image_download_service.dart';
import 'package:cardex/services/ownership_service.dart';
import 'package:cardex/services/pricing_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(setupCatalogFixture);
  tearDownAll(teardownCatalogFixture);

  setUp(() async {
    final db = DatabaseService.instance;
    final database = await db.database;
    await database.delete('collection');
    await database.delete('price_cache');
    await OwnershipService.instance.reload();
    PricingService.instance.attachCache(db.priceCacheStore);
    ImageDownloadService.debugUrlResolver = (_) async => null;
  });

  tearDown(() {
    ImageDownloadService.debugUrlResolver = null;
  });

  test(
    'collection revision changes for every copy, variant and removal',
    () async {
      final db = DatabaseService.instance;
      final revision = CollectionChangeNotifier.instance.revision.value;

      await db.addCopies('sv03.5-001', CardVariant.normal, 1);
      await db.addCopies('sv03.5-001', CardVariant.normal, 1);
      await db.addCopies('sv03.5-001', CardVariant.holo, 1);
      expect(CollectionChangeNotifier.instance.revision.value, revision + 3);

      await db.removeCopy('sv03.5-001', CardVariant.normal);
      await db.removeCopy('sv03.5-001', CardVariant.normal);
      expect(CollectionChangeNotifier.instance.revision.value, revision + 5);

      await db.removeCopy('sv03.5-001', CardVariant.normal);
      expect(CollectionChangeNotifier.instance.revision.value, revision + 5);
    },
  );

  test('addCopies does not wait for an image download', () async {
    final pendingImage = Completer<String?>();
    ImageDownloadService.debugUrlResolver = (_) => pendingImage.future;
    try {
      await DatabaseService.instance
          .addCopies('sv03.5-001', CardVariant.normal, 1)
          .timeout(const Duration(seconds: 2));
      expect(await DatabaseService.instance.totalOwnedCopies(), 1);
    } finally {
      if (!pendingImage.isCompleted) pendingImage.complete(null);
    }
  });

  test(
    'variant moves are atomic and preserve counts and custom values',
    () async {
      final db = DatabaseService.instance;
      await db.addCopies('sv03.5-001', CardVariant.holo, 4, customValue: 10);
      await db.addCopies('sv03.5-001', CardVariant.normal, 2, customValue: 20);
      final initialTotal = await db.totalOwnedCopies();
      final initialRevision = CollectionChangeNotifier.instance.revision.value;

      expect(
        await db.moveCopies(
          'sv03.5-001',
          CardVariant.holo,
          CardVariant.holo,
          1,
        ),
        VariantMoveResult.unchanged,
      );
      final unconfirmed = await db.moveCopies(
        'sv03.5-001',
        CardVariant.holo,
        CardVariant.normal,
        1,
      );
      expect(unconfirmed, VariantMoveResult.customValueConflict);
      expect(await db.totalOwnedCopies(), initialTotal);
      expect(CollectionChangeNotifier.instance.revision.value, initialRevision);

      final movedOne = await db.moveCopies(
        'sv03.5-001',
        CardVariant.holo,
        CardVariant.normal,
        1,
        confirmCustomValueDiscard: true,
        confirmedSourceCustomValue: 10,
        confirmedTargetCustomValue: 20,
      );
      expect(movedOne, VariantMoveResult.moved);

      final movedSome = await db.moveCopies(
        'sv03.5-001',
        CardVariant.holo,
        CardVariant.normal,
        2,
        confirmCustomValueDiscard: true,
        confirmedSourceCustomValue: 10,
        confirmedTargetCustomValue: 20,
      );
      expect(movedSome, VariantMoveResult.moved);

      final movedAll = await db.moveCopies(
        'sv03.5-001',
        CardVariant.holo,
        CardVariant.normal,
        1,
        confirmCustomValueDiscard: true,
        confirmedSourceCustomValue: 10,
        confirmedTargetCustomValue: 20,
      );
      expect(movedAll, VariantMoveResult.moved);

      final items = await db.ownedItems();
      expect(items, hasLength(1));
      expect(items.single.$2.variant, CardVariant.normal);
      expect(items.single.$2.count, 6);
      expect(items.single.$2.customValue, 20);
      expect(await db.totalOwnedCopies(), initialTotal);
      expect(
        CollectionChangeNotifier.instance.revision.value,
        initialRevision + 3,
      );
    },
  );

  test(
    'variant move carries source custom value into an empty target',
    () async {
      final db = DatabaseService.instance;
      await db.addCopies('sv03.5-001', CardVariant.holo, 2, customValue: 7.5);

      expect(
        await db.moveCopies(
          'sv03.5-001',
          CardVariant.holo,
          CardVariant.normal,
          1,
        ),
        VariantMoveResult.moved,
      );
      final items = await db.ownedItems();
      final source = items.singleWhere(
        (entry) => entry.$2.variant == CardVariant.holo,
      );
      final target = items.singleWhere(
        (entry) => entry.$2.variant == CardVariant.normal,
      );
      expect(source.$2.count, 1);
      expect(source.$2.customValue, 7.5);
      expect(target.$2.count, 1);
      expect(target.$2.customValue, 7.5);
    },
  );

  test(
    'scanner and manual adds use Normal for regular and holo-only cards',
    () async {
      final db = DatabaseService.instance;
      final regularCard = await db.cardById('sv03.5-001');
      final holoOnlyCard = await db.cardById('base1-4');
      expect(regularCard, isNotNull);
      expect(holoOnlyCard, isNotNull);
      final regular = regularCard!;
      final holoOnly = holoOnlyCard!;
      expect(holoOnly.hasNormal, isFalse);

      final scannerSaveGuard = ScanSaveGuard();
      await scannerSaveGuard.run(
        () => db.addCopies(regular.id, CardVariant.normal, 1),
      );
      await scannerSaveGuard.run(
        () => db.addCopies(holoOnly.id, CardVariant.normal, 1),
      );

      // Mirrors AddCardScreen's direct local write using its initial selection.
      await db.addCopies(regular.id, CardVariant.defaultFor(regular), 1);
      await db.addCopies(holoOnly.id, CardVariant.defaultFor(holoOnly), 1);

      final items = await db.ownedItems();
      for (final card in [regular, holoOnly]) {
        final saved = items.where((entry) => entry.$1.id == card.id).toList();
        expect(saved, hasLength(1));
        expect(saved.single.$2.variant, CardVariant.normal);
        expect(saved.single.$2.count, 2);
      }
    },
  );

  test('scanner and manual writes refresh local items while prices are pending or fail', () async {
    final db = DatabaseService.instance;
    final card = await db.cardById('sv03.5-001');
    expect(card, isNotNull);
    final savedCard = card!;

    final pricePending = Completer<(int, String, Map<String, String>)>();
    PricingService.instance.debugFetchJson = (uri, {apiKey}) =>
        pricePending.future;
    final priceLookup = PricingService.instance.fetchPriceForCard(
      savedCard,
      CardVariant.normal,
    );

    final saveGuard = ScanSaveGuard();
    final save = saveGuard.run(
      () => db.addCopies(savedCard.id, CardVariant.normal, 1),
    );
    final duplicateSave = saveGuard.run(
      () => db.addCopies(savedCard.id, CardVariant.normal, 1),
    );
    final outcomes = await Future.wait([save, duplicateSave]);
    expect(outcomes, [ScanSaveOutcome.saved, ScanSaveOutcome.ignored]);

    var items = await db.ownedItems();
    expect(items, hasLength(1));
    expect(items.single.$1.id, savedCard.id);
    expect(items.single.$2.count, 1);
    expect(pricePending.isCompleted, isFalse);

    // Mirrors AddCardScreen's direct local write path.
    await db.addCopies(savedCard.id, CardVariant.normal, 1);
    items = await db.ownedItems();
    expect(items, hasLength(1));
    expect(items.single.$2.count, 2);

    await db.addCopies(savedCard.id, CardVariant.holo, 1);
    items = await db.ownedItems();
    expect(items, hasLength(2));
    expect(items.map((entry) => entry.$2.variant).toSet(), {
      CardVariant.normal,
      CardVariant.holo,
    });
    expect(items.fold<int>(0, (sum, entry) => sum + entry.$2.count), 3);

    pricePending.complete((500, '', <String, String>{}));
    expect(await priceLookup, isNull);
    items = await db.ownedItems();
    expect(items, hasLength(2));

    PricingService.instance.debugFetchJson = (uri, {apiKey}) async {
      throw const FormatException('offline');
    };
    await db.addCopies(savedCard.id, CardVariant.normal, 1);
    final offlinePrice = await PricingService.instance.fetchPriceForCard(
      savedCard,
      CardVariant.normal,
    );
    expect(offlinePrice, isNull);
    items = await db.ownedItems();
    expect(
      items
          .singleWhere((entry) => entry.$2.variant == CardVariant.normal)
          .$2
          .count,
      3,
    );
  });
}
