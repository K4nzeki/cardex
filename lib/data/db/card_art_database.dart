import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    if (dart.library.html) '../../database/database_factory_stub.dart'
    as ffi_factory;

class CardArtDatabase {
  CardArtDatabase._();

  static final instance = CardArtDatabase._();
  static const assetDbPath = 'assets/database/card_art.db';
  static const assetVersionPath = 'assets/database/card_art.version';
  static const dbFileName = 'card_art.db';

  static DatabaseFactory? debugDatabaseFactory;
  static String? debugDatabasePath;

  Database? _db;
  Future<Database?>? _opening;

  Future<Database?> get database {
    final cached = _db;
    if (cached != null) return Future.value(cached);
    return _opening ??= _open().then((db) {
      _db = db;
      return db;
    });
  }

  Future<Database?> _open() async {
    final debugFactory = debugDatabaseFactory;
    final debugPath = debugDatabasePath;
    if (debugFactory != null || debugPath != null) {
      try {
        final factory = debugFactory ?? ffi_factory.databaseFactoryFfi;
        return await factory.openDatabase(
          debugPath ?? inMemoryDatabasePath,
          options: OpenDatabaseOptions(readOnly: true),
        );
      } catch (error) {
        debugPrint('[CardexScan] debug art database unavailable: $error');
        return null;
      }
    }

    try {
      final databasesDir = await getDatabasesPath();
      final path = p.join(databasesDir, dbFileName);
      await _copyAssetIfStale(databasesDir, path);
      final options = OpenDatabaseOptions(readOnly: true);
      if (!kIsWeb &&
          (Platform.isAndroid ||
              Platform.isLinux ||
              Platform.isMacOS ||
              Platform.isWindows)) {
        return await ffi_factory.databaseFactoryFfi.openDatabase(
          path,
          options: options,
        );
      }
      return await openDatabase(path, options: options);
    } catch (_) {
      return null;
    }
  }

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

  Future<void> close() async {
    await _db?.close();
    _db = null;
    _opening = null;
  }
}
