import 'dart:io';

import 'package:cardex/data/db/card_art_database.dart';
import 'package:cardex/data/db/card_catalog_database.dart';
import 'package:cardex/scanner/card_candidate_resolver.dart';
import 'package:cardex/scanner/card_recognizer.dart';
import 'package:cardex/scanner/card_text_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SV079 is indexed and exact OCR resolves it', () async {
    bool existsIn(String dir, String name) => File('$dir/$name').existsSync();
    final screenshotsExist =
        (existsIn('prompt/bugs', '79917.jpg') ||
            existsIn('prompt/done', '79917.jpg')) &&
        (existsIn('prompt/bugs', '79919.jpg') ||
            existsIn('prompt/done', '79919.jpg'));
    if (!screenshotsExist) {
      markTestSkipped('scanner-fix screenshots are absent');
      return;
    }

    sqfliteFfiInit();
    CardCatalogDatabase.debugDatabaseFactory = databaseFactoryFfi;
    CardCatalogDatabase.debugDatabasePath = File(
      'assets/database/card_catalog.db',
    ).absolute.path;
    CardArtDatabase.debugDatabaseFactory = databaseFactoryFfi;
    CardArtDatabase.debugDatabasePath = File('assets/database/card_art.db')
        .absolute
        .path;
    try {
      final catalogDb = await CardCatalogDatabase.instance.database;
      final artDb = await CardArtDatabase.instance.database;
      expect(artDb, isNotNull);
      final artRows = await artDb!.query(
        'art',
        columns: ['card_id', 'layout'],
        where: 'card_id = ?',
        whereArgs: ['swsh4.5sv-SV079'],
      );
      expect(artRows, hasLength(1));
      expect(artRows.single['layout'], 2);

      final parsed = const ParsedCardText(
        number: '79',
        printedTotal: 122,
        nameGuess: 'galarian linoone',
      );
      final candidates = await CardCandidateResolver.resolveOn(
        catalogDb,
        parsed,
      );
      expect(candidates.map((card) => card.id), ['swsh4.5sv-SV079']);

      final exact = ScanCombiner.exactOcrResult(
        parsed: parsed,
        ocrCandidates: candidates,
        fingerprintCards: const [],
      );
      expect(exact?.confidence, ScanConfidence.high);
      expect(exact?.best?.id, 'swsh4.5sv-SV079');
    } finally {
      await CardCatalogDatabase.instance.close();
      await CardArtDatabase.instance.close();
      CardCatalogDatabase.debugDatabaseFactory = null;
      CardCatalogDatabase.debugDatabasePath = null;
      CardArtDatabase.debugDatabaseFactory = null;
      CardArtDatabase.debugDatabasePath = null;
    }
  });
}
