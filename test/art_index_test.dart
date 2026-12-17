import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cardex/data/db/card_art_database.dart';
import 'package:cardex/scanner/art_cropper.dart';
import 'package:cardex/scanner/art_descriptor.dart';
import 'package:cardex/scanner/art_index.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('layout restriction is applied before top-K selection', () {
    final query = _descriptor();
    final descriptors = [
      for (var i = 0; i < 40; i++) _descriptor(),
      _descriptor(phash: Uint8List.fromList([128, 0, 0, 0, 0, 0, 0, 0])),
    ];
    final layouts = [
      for (var i = 0; i < 40; i++) ArtLayout.standard,
      ArtLayout.vintage,
    ];
    final ids = [for (var i = 0; i < 40; i++) 'standard-$i', 'vintage-target'];
    final index = ArtIndex.fromDescriptors(ids, layouts, descriptors);

    expect(
      index.topK(query, k: 1, layout: ArtLayout.vintage).single.cardId,
      'vintage-target',
    );
    expect(index.topK(query, k: 1).single.cardId, 'standard-0');
  });

  test('bounded top-K preserves deterministic tie ordering', () {
    final index = ArtIndex.fromDescriptors(
      ['z-card', 'a-card', 'm-card'],
      [ArtLayout.standard, ArtLayout.standard, ArtLayout.standard],
      List.generate(3, (_) => _descriptor()),
    );
    final results = index.topK(_descriptor(), k: 2);

    expect(results.map((candidate) => candidate.cardId), ['a-card', 'm-card']);
  });

  test('database version and full config must match the app', () async {
    sqfliteFfiInit();
    final temporaryDirectory = await Directory.systemTemp.createTemp(
      'card-art-version-test-',
    );
    final fixture = jsonDecode(
      File('test/fixtures/art_goldens.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final config = Map<String, Object?>.from(
      fixture['config'] as Map<String, dynamic>,
    );
    try {
      Future<bool> load({
        required String version,
        required Map<String, Object?> artConfig,
      }) async {
        await CardArtDatabase.instance.close();
        final path =
            '${temporaryDirectory.path}/$version-${artConfig.hashCode}.db';
        final database = await databaseFactoryFfi.openDatabase(path);
        await database.execute(
          'CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
        );
        await database.execute(
          'CREATE TABLE art (card_id TEXT PRIMARY KEY, layout INTEGER NOT NULL, '
          'phash BLOB NOT NULL, dhash BLOB NOT NULL, color BLOB NOT NULL, '
          'kp BLOB NOT NULL, desc BLOB NOT NULL)',
        );
        await database.insert('meta', {'key': 'version', 'value': version});
        await database.insert('meta', {
          'key': 'art_config',
          'value': jsonEncode(artConfig),
        });
        await database.insert('art', {
          'card_id': 'sample',
          'layout': 0,
          'phash': Uint8List(8),
          'dhash': Uint8List(8),
          'color': Uint8List(48),
          'kp': Uint8List(0),
          'desc': Uint8List(0),
        });
        await database.close();
        CardArtDatabase.debugDatabaseFactory = databaseFactoryFfi;
        CardArtDatabase.debugDatabasePath = path;
        final index = await ArtIndex.load();
        await CardArtDatabase.instance.close();
        return index.isAvailable;
      }

      expect(await load(version: '1', artConfig: config), isFalse);
      expect(await load(version: '2', artConfig: config), isTrue);
      expect(
        await load(version: '2', artConfig: {...config, 'artMargin': 0.5}),
        isFalse,
      );
    } finally {
      await CardArtDatabase.instance.close();
      CardArtDatabase.debugDatabaseFactory = null;
      CardArtDatabase.debugDatabasePath = null;
      await temporaryDirectory.delete(recursive: true);
    }
  });
}

ArtDescriptor _descriptor({Uint8List? phash}) => ArtDescriptor(
  phash: phash ?? Uint8List(8),
  dhash: Uint8List(8),
  color: Uint8List(48),
);
