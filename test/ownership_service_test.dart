import 'dart:io';

import 'package:cardex/database/database_service.dart';
import 'package:cardex/models/card_model.dart';
import 'package:cardex/services/offline_image_store.dart';
import 'package:cardex/services/ownership_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(setupCatalogFixture);
  tearDownAll(teardownCatalogFixture);

  setUp(() async {
    final db = DatabaseService.instance;
    // Clear user collection table before each test
    final database = await db.database;
    await database.delete('collection');
    
    // Mock image store for tests to avoid path_provider
    OfflineImageStore.debugDirectory = await Directory.systemTemp.createTemp('ownership_test_images_');
    await OfflineImageStore.instance.init();
    
    await OwnershipService.instance.init();
  });

  tearDown(() async {
    OfflineImageStore.debugDirectory = null;
    await OfflineImageStore.instance.resetForTest();
  });


  test('initial load loads all owned cards into set', () async {
    final db = DatabaseService.instance;
    await db.addCopies('sv03.5-001', CardVariant.normal, 1);
    await db.addCopies('sv03.5-002', CardVariant.holo, 2);

    await OwnershipService.instance.init();
    expect(OwnershipService.instance.isOwned('sv03.5-001'), isTrue);
    expect(OwnershipService.instance.isOwned('sv03.5-002'), isTrue);
    expect(OwnershipService.instance.isOwned('sv03.5-003'), isFalse);
  });

  test('add -> owned and revision increments', () async {
    final db = DatabaseService.instance;
    final service = OwnershipService.instance;
    final initialRev = service.revisionValue;

    expect(service.isOwned('sv03.5-025'), isFalse);

    await db.addCopies('sv03.5-025', CardVariant.normal, 1);
    expect(service.isOwned('sv03.5-025'), isTrue);
    expect(service.revisionValue, greaterThan(initialRev));
  });

  test('add second variant then remove one -> still owned', () async {
    final db = DatabaseService.instance;
    final service = OwnershipService.instance;

    await db.addCopies('sv03.5-025', CardVariant.normal, 1);
    await db.addCopies('sv03.5-025', CardVariant.reverse, 1);
    expect(service.isOwned('sv03.5-025'), isTrue);

    final revBefore = service.revisionValue;
    await db.removeCopy('sv03.5-025', CardVariant.normal);

    // Still owned because reverse holo variant copy remains
    expect(service.isOwned('sv03.5-025'), isTrue);
    // Revision should NOT increment because ownership state did not toggle
    expect(service.revisionValue, equals(revBefore));
  });

  test('remove last -> not owned and revision increments', () async {
    final db = DatabaseService.instance;
    final service = OwnershipService.instance;

    await db.addCopies('sv03.5-025', CardVariant.normal, 1);
    expect(service.isOwned('sv03.5-025'), isTrue);

    final revBefore = service.revisionValue;
    await db.removeCopy('sv03.5-025', CardVariant.normal);

    expect(service.isOwned('sv03.5-025'), isFalse);
    expect(service.revisionValue, greaterThan(revBefore));
  });
}
