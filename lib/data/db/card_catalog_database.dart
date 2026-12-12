import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
import '../../models/card_query_filter.model.dart';

class CardCatalogDatabase {
  CardCatalogDatabase._();

  static Database? _database;
  static Future<Database>? _opening;

  static Future<Database> get database =>
      _database != null ? Future.value(_database) : _opening ??= _open();

  static Future<Database> _open() async {
    try {
      final version = (await rootBundle.loadString(
        'assets/database/card_catalog.version',
      )).trim();
      final asset = await rootBundle.load('assets/database/card_catalog.db');
      final databaseDirectory = await getDatabasesPath();
      final databasePath = path.join(databaseDirectory, 'card_catalog.db');
      final versionPath = '$databasePath.version';
      final installedVersion = File(versionPath);

      if (!await File(databasePath).exists() ||
          !await installedVersion.exists() ||
          (await installedVersion.readAsString()).trim() != version) {
        final temporaryPath = '$databasePath.tmp';
        await File(temporaryPath).writeAsBytes(
          asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
          flush: true,
        );
        await File(temporaryPath).rename(databasePath);
        await installedVersion.writeAsString(version, flush: true);
      }

      _database = await openDatabase(databasePath, readOnly: true);
      return _database!;
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }

  static Future<List<Map<String, dynamic>>> getAllExpansions() async {
    final db = await database;
    return await db.query('expansions', orderBy: 'release_date DESC');
  }

  static Future<List<String>> getDistinctRarities() async {
    final db = await database;
    final result = await db.rawQuery(
      "SELECT DISTINCT rarity FROM cards WHERE rarity IS NOT NULL AND rarity != '' ORDER BY rarity",
    );
    return result.map((r) => r['rarity'] as String).toList();
  }

  static Future<List<Map<String, dynamic>>> queryCatalogCards({
    required CardQueryFilter filter,
    int limit = 50,
    int offset = 0,
  }) async {
    final db = await database;
    final whereClauses = <String>[];
    final arguments = <Object?>[];

    if (filter.categories.isNotEmpty) {
      final placeholders = List.filled(filter.categories.length, '?').join(',');
      whereClauses.add('category IN ($placeholders)');
      arguments.addAll(filter.categories.map((c) => c.name));
    }

    if (filter.rarities.isNotEmpty) {
      final placeholders = List.filled(filter.rarities.length, '?').join(',');
      whereClauses.add('rarity IN ($placeholders)');
      arguments.addAll(filter.rarities);
    }

    if (filter.expansionIds.isNotEmpty) {
      final placeholders = List.filled(filter.expansionIds.length, '?').join(',');
      whereClauses.add('expansion_id IN ($placeholders)');
      arguments.addAll(filter.expansionIds);
    }

    if (filter.illustrator != null && filter.illustrator!.isNotEmpty) {
      whereClauses.add('illustrator LIKE ?');
      arguments.add('%${filter.illustrator}%');
    }

    // Automatically ignore HP filter if only Trainer or Energy is selected
    final onlyTrainerOrEnergy = filter.categories.isNotEmpty &&
        filter.categories.every((c) => c == CardCategory.trainer || c == CardCategory.energy);

    if (!onlyTrainerOrEnergy) {
      if (filter.minHp != null) {
        whereClauses.add('hp >= ?');
        arguments.add(filter.minHp);
      }
      if (filter.maxHp != null) {
        whereClauses.add('hp <= ?');
        arguments.add(filter.maxHp);
      }
    }

    final whereStr = whereClauses.isNotEmpty ? 'WHERE ${whereClauses.join(' AND ')}' : '';
    final sql = 'SELECT * FROM cards $whereStr ORDER BY name ASC LIMIT ? OFFSET ?';
    arguments.addAll([limit, offset]);

    return await db.rawQuery(sql, arguments);
  }
}
