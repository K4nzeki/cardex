import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    if (dart.library.html) '../../database/database_factory_stub.dart'
    as ffi_factory;

/// The bundled read-only catalog: `assets/database/card_catalog.db` plus
/// `assets/database/card_catalog.version` (see `tools/build_card_catalog.py`).
///
/// On first launch — or whenever the bundled `.version` stamp changes —
/// the asset DB is copied into the app's databases folder and opened
/// read-only. Queries go through this class and
/// `card_catalog_matcher.dart`; user data (the collection) lives in the
/// separate writable store owned by `DatabaseService`.
class CardCatalogDatabase {
  CardCatalogDatabase._();

  static final CardCatalogDatabase instance = CardCatalogDatabase._();

  static const String assetDbPath = 'assets/database/card_catalog.db';
  static const String assetVersionPath = 'assets/database/card_catalog.version';
  static const String dbFileName = 'card_catalog.db';

  /// Test seam: unit/widget tests inject an FFI factory opened on a
  /// fixture file (or `inMemoryDatabasePath` populated by the test)
  /// instead of the bundled asset.
  static DatabaseFactory? debugDatabaseFactory;

  /// Test seam: when set, [database] opens this exact path. Used with a
  /// fixture DB built by `tools/build_card_catalog.py`-equivalent SQL in
  /// tests, bypassing the asset copy.
  static String? debugDatabasePath;

  Database? _db;
  Future<Database>? _opening;

  Future<Database> get database {
    final cached = _db;
    if (cached != null) return Future.value(cached);
    return _opening ??= _open().then((db) {
      _db = db;
      return db;
    });
  }

  static bool get _useFfiFactory =>
      !kIsWeb && (Platform.isAndroid || _isDesktop);

  static bool get _isDesktop =>
      !kIsWeb && (Platform.isLinux || Platform.isMacOS || Platform.isWindows);

  static DatabaseFactory _ffiFactory() => ffi_factory.databaseFactoryFfi;

  Future<Database> _open() async {
    final debugFactory = debugDatabaseFactory;
    final debugPath = debugDatabasePath;
    if (debugFactory != null || debugPath != null) {
      final factory = debugFactory ?? _ffiFactory();
      return factory.openDatabase(
        debugPath ?? inMemoryDatabasePath,
        options: OpenDatabaseOptions(readOnly: true),
      );
    }

    final databasesDir = await getDatabasesPath();
    final path = p.join(databasesDir, dbFileName);
    await _copyAssetIfStale(databasesDir, path);
    final options = OpenDatabaseOptions(readOnly: true);
    if (_useFfiFactory) {
      return _ffiFactory().openDatabase(path, options: options);
    }
    return openDatabase(path, options: options);
  }

  /// Copies the bundled DB into place when it is missing or the bundled
  /// `.version` stamp differs from the stamp recorded next to the copy.
  Future<void> _copyAssetIfStale(String databasesDir, String path) async {
    final stampPath = p.join(databasesDir, '$dbFileName.version');
    final bundledVersion = (await _loadAssetVersion()).trim();
    final copiedVersion = await File(stampPath)
        .readAsString()
        .catchError((_) => '');
    final target = File(path);
    if (bundledVersion.isNotEmpty &&
        bundledVersion == copiedVersion.trim() &&
        await target.exists()) {
      return;
    }
    final data = await rootBundle.load(assetDbPath);
    await Directory(databasesDir).create(recursive: true);
    final tmp = File('$path.tmp');
    await tmp.writeAsBytes(data.buffer.asUint8List(), flush: true);
    await tmp.rename(path);
    await File(stampPath).writeAsString(bundledVersion, flush: true);
  }

  Future<String> _loadAssetVersion() async {
    try {
      return await rootBundle.loadString(assetVersionPath);
    } catch (_) {
      return '';
    }
  }

  /// Returns the `image_url` for a card given its ID, or null if unknown.
  Future<String?> imageUrlForCardId(String id) async {
    final db = await database;
    final row = await db.query(
      'cards',
      columns: ['image_url'],
      where: 'id = ?',
      whereArgs: [id],
    );
    if (row.isEmpty) return null;
    return row.first['image_url'] as String?;
  }

  /// Closes and forgets the cached handle (tests).
  Future<void> close() async {
    await _db?.close();
    _db = null;
    _opening = null;
  }
}
