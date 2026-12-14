import 'dart:io';

import 'package:cardex/data/db/card_catalog_database.dart';
import 'package:cardex/database/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Copies the real bundled catalog to a temp file for tests, so the
/// read-only catalog can be opened via FFI without touching assets.
///
/// Falls back to skipping (throws) if the DB is missing — run
/// `python3 tools/build_card_catalog.py --output assets/database/card_catalog.db --workers 8`
/// first.
Future<void> setupCatalogFixture() async {
  sqfliteFfiInit();
  DatabaseService.debugDatabaseFactory = databaseFactoryFfi;
  CardCatalogDatabase.debugDatabaseFactory = databaseFactoryFfi;

  final src = File('assets/database/card_catalog.db');
  if (!await src.exists()) {
    throw StateError(
        'assets/database/card_catalog.db not found. Run: python3 tools/build_card_catalog.py --output assets/database/card_catalog.db --workers 8');
  }
  final tmpDir = await Directory.systemTemp.createTemp('cardex_test_catalog_');
  final copy = File('${tmpDir.path}/card_catalog.db');
  await src.copy(copy.path);
  CardCatalogDatabase.debugDatabasePath = copy.path;
}

Future<void> teardownCatalogFixture() async {
  await DatabaseService.instance.close();
  DatabaseService.debugDatabaseFactory = null;
  CardCatalogDatabase.debugDatabaseFactory = null;
  CardCatalogDatabase.debugDatabasePath = null;
}
