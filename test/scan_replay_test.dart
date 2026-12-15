// ignore_for_file: avoid_print
import 'dart:io';

import 'package:cardex/data/db/card_art_database.dart';
import 'package:cardex/scanner/art_cropper.dart';
import 'package:cardex/scanner/art_descriptor.dart';
import 'package:cardex/scanner/art_index.dart';
import 'package:cardex/scanner/art_matcher.dart';
import 'package:cardex/scanner/card_rectifier.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('replay saved rectified scan', () async {
    final path = Platform.environment['REPLAY_RECTIFIED'];
    if (path == null || path.isEmpty) {
      markTestSkipped('set REPLAY_RECTIFIED to replay a debug scan');
      return;
    }
    sqfliteFfiInit();
    CardArtDatabase.debugDatabaseFactory = databaseFactoryFfi;
    CardArtDatabase.debugDatabasePath = File(
      Platform.environment['REPLAY_ART_DB'] ?? 'assets/database/card_art.db',
    ).absolute.path;
    final database = await CardArtDatabase.instance.database;
    expect(database, isNotNull);
    expect(await database!.query('art', limit: 1), isNotEmpty);
    final index = await ArtIndex.load();
    expect(index.isAvailable, isTrue);
    final image = cv.imdecode(File(path).readAsBytesSync(), cv.IMREAD_COLOR);
    try {
      final candidates0 = _candidates(image, index);
      final rotated = CardRectifier.rotate180(image);
      try {
        final candidates180 = _candidates(rotated, index);
        final evaluation = ArtMatcher.evaluate(
          candidates0: candidates0,
          candidates180: candidates180,
        );
        print('decision=${evaluation.decision.name}');
        print('orientation=${evaluation.orientation}');
        print(
          'similarity0=${evaluation.similarity0.toStringAsFixed(4)} '
          'similarity180=${evaluation.similarity180.toStringAsFixed(4)} '
          'margin=${evaluation.margin.toStringAsFixed(4)}',
        );
        for (var i = 0; i < evaluation.candidates.length && i < 10; i++) {
          final candidate = evaluation.candidates[i];
          print(
            '${i + 1}. ${candidate.cardId} '
            'score=${candidate.similarity.toStringAsFixed(4)} '
            'p=${candidate.pHashDist} d=${candidate.dHashDist} '
            'c=${candidate.colorDist.toStringAsFixed(4)}',
          );
        }
      } finally {
        rotated.dispose();
      }
    } finally {
      image.dispose();
      await CardArtDatabase.instance.close();
      CardArtDatabase.debugDatabaseFactory = null;
      CardArtDatabase.debugDatabasePath = null;
    }
  });
}

List<ArtCandidate> _candidates(cv.Mat image, ArtIndex index) {
  final byId = <String, ArtCandidate>{};
  for (final layout in ArtLayout.values) {
    final crop = ArtCropper.cropArt(image, layout);
    try {
      final descriptor = ArtDescriptor.fromCrop(crop);
      for (final candidate in index.topK(descriptor, k: 30)) {
        if (candidate.layout != layout) continue;
        final previous = byId[candidate.cardId];
        if (previous == null ||
            candidate.similarity > previous.similarity) {
          byId[candidate.cardId] = candidate;
        }
      }
    } finally {
      crop.dispose();
    }
  }
  return byId.values.toList()
    ..sort((a, b) => b.similarity.compareTo(a.similarity));
}
