import 'dart:io';

import 'package:cardex/data/db/card_catalog_database.dart';
import 'package:cardex/data/db/card_catalog_matcher.dart';
import 'package:cardex/database/database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// JOB 4.4: tiny in-memory catalog (same schema as the bundled DB,
/// including `expansions.set_code`) with a few known cards. Asserts
/// name / set code / set id / set name / collector number / combined
/// queries return the expected card in the top 3.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;

  setUpAll(() async {
    sqfliteFfiInit();
    DatabaseService.debugDatabaseFactory = databaseFactoryFfi;
    CardCatalogDatabase.debugDatabaseFactory = databaseFactoryFfi;

    tmpDir = await Directory.systemTemp.createTemp('cardex_catalog_search_');
    final path = '${tmpDir.path}/fixture.db';
    final db = await databaseFactoryFfi.openDatabase(path);

    await db.execute('''
      CREATE TABLE expansions (
        id TEXT PRIMARY KEY, name TEXT, series TEXT, release_date TEXT,
        card_count_official INTEGER, symbol_url TEXT, logo_url TEXT,
        set_code TEXT
      )''');
    await db.execute('''
      CREATE TABLE cards (
        id TEXT PRIMARY KEY, name TEXT, name_key TEXT, set_name TEXT,
        local_id TEXT, local_id_key TEXT, rarity TEXT, variants TEXT,
        image_url TEXT, category TEXT, sub_types TEXT, hp INTEGER,
        expansion_id TEXT, illustrator TEXT, phash TEXT, dhash TEXT,
        histogram TEXT, types TEXT
      )''');
    await db.execute('CREATE TABLE card_ngrams (card_id TEXT, gram TEXT)');

    // Known sets: sv03.5 = Pokémon 151 (MEW), base1 = Base Set (BS).
    for (final e in [
      ['sv03.5', '151', 'Scarlet & Violet', '2023-09-22', 165, 'MEW'],
      ['base1', 'Base Set', 'Base', '1999-01-09', 102, 'BS'],
    ]) {
      await db.insert('expansions', {
        'id': e[0],
        'name': e[1],
        'series': e[2],
        'release_date': e[3],
        'card_count_official': e[4],
        'set_code': e[5],
      });
    }

    Future<void> addCard(
      String id,
      String name,
      String nameKey,
      String setName,
      String localId,
      String rarity,
      String expansionId,
      String typesJson, {
      String variantsJson = '{"normal":true,"holo":false,"reverse":true,"firstEdition":false,"wPromo":false}',
    }) async {
      final localIdKey =
          localId.replaceFirst(RegExp(r'^0+'), '').toLowerCase();
      final key = localIdKey.isEmpty ? '0' : localIdKey;
      await db.insert('cards', {
        'id': id,
        'name': name,
        'name_key': nameKey,
        'set_name': setName,
        'local_id': localId,
        'local_id_key': key,
        'rarity': rarity,
        'variants': variantsJson,
        'image_url': 'https://assets.tcgdex.net/en/test/$id/high.webp',
        'category': 'Pokemon',
        'hp': 60,
        'expansion_id': expansionId,
        'illustrator': 'Test',
        'types': typesJson,
      });
      final compact = nameKey.replaceAll(' ', '');
      final grams = <String>{
        for (var i = 0; i + 3 <= compact.length; i++)
          compact.substring(i, i + 3),
      };
      for (final g in grams) {
        await db.insert('card_ngrams', {'card_id': id, 'gram': g});
      }
    }

    await addCard('sv03.5-025', 'Pikachu', 'pikachu', '151', '025',
        'Common', 'sv03.5', '["Lightning"]');
    await addCard('sv03.5-151', 'Mew ex', 'mew ex', '151', '151',
        'Double rare', 'sv03.5', '["Psychic"]',
        variantsJson:
            '{"normal":false,"holo":true,"reverse":false,"firstEdition":false,"wPromo":false}');
    await addCard('base1-4', 'Charizard', 'charizard', 'Base Set', '4',
        'Rare', 'base1', '["Fire"]',
        variantsJson:
            '{"normal":false,"holo":true,"reverse":false,"firstEdition":true,"wPromo":false}');
    await addCard('base1-10', 'Mewtwo', 'mewtwo', 'Base Set', '10',
        'Rare', 'base1', '["Psychic"]');
    await addCard('A1a-036', 'Flabébé', 'flabebe', 'Mythical Island',
        '036', 'One Diamond', 'A1a', '["Fairy"]');

    await db.close();
    CardCatalogDatabase.debugDatabasePath = path;
  });

  tearDownAll(() async {
    await DatabaseService.instance.close();
    DatabaseService.debugDatabaseFactory = null;
    CardCatalogDatabase.debugDatabaseFactory = null;
    CardCatalogDatabase.debugDatabasePath = null;
    if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
  });

  Future<List<String>> ids(String query, {int limit = 10}) async {
    final page = await CardCatalogMatcher.instance
        .queryCatalogCards(query, limit: limit);
    return page.items.map((c) => c.id).toList();
  }

  void expectTop3(String query, String expectedId) {
    test('"$query" -> $expectedId in top 3', () async {
      final found = await ids(query);
      expect(found.take(3), contains(expectedId),
          reason: 'query "$query" returned $found');
    });
  }

  group('JOB4 name search', () {
    expectTop3('pikachu', 'sv03.5-025');
    expectTop3('Pikachu ex', 'sv03.5-025'); // no ex Pikachu here -> name terms still find Pikachu family first
    expectTop3('charzard', 'base1-4'); // typo via card_ngrams
    expectTop3('flabebe', 'A1a-036'); // accent-insensitive
    expectTop3('Flabébé', 'A1a-036');
  });

  group('JOB4 set code / id / name', () {
    expectTop3('MEW', 'sv03.5-025');
    expectTop3('sv03.5', 'sv03.5-025');
    expectTop3('base1', 'base1-4');
    expectTop3('BS', 'base1-4');
    expectTop3('151', 'sv03.5-151'); // collector #151 wins for the bare number
    expectTop3('MEW 025', 'sv03.5-025'); // set code + number
    expectTop3('Base Set', 'base1-4');
  });

  group('JOB4 collector number', () {
    expectTop3('25', 'sv03.5-025');
    expectTop3('025', 'sv03.5-025');
    expectTop3('025/165', 'sv03.5-025');
    expectTop3('4/102', 'base1-4');
  });

  group('JOB4 combined', () {
    expectTop3('pikachu 025', 'sv03.5-025');
    expectTop3('mew 151', 'sv03.5-151');
    expectTop3('base1 4', 'base1-4');
    expectTop3('MEW 151', 'sv03.5-151');
  });
}
