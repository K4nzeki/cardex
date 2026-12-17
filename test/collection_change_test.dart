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
