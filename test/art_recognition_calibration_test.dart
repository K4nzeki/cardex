// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:math' as math;

import 'package:cardex/data/db/card_art_database.dart';
import 'package:cardex/data/db/card_catalog_database.dart';
import 'package:cardex/scanner/art_cropper.dart';
import 'package:cardex/scanner/art_descriptor.dart';
import 'package:cardex/scanner/art_index.dart';
import 'package:cardex/scanner/art_matcher.dart';
import 'package:cardex/scanner/scanner_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Dart artwork calibration on 200 real references', () async {
    final imagesDir = Directory('tools/out/card_images');
    if (!await imagesDir.exists()) {
      markTestSkipped('tools/out/card_images is absent');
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
      final catalog = await CardCatalogDatabase.instance.database;
      final artIndex = await ArtIndex.load();
      expect(artIndex.isAvailable, isTrue);
      final artIds = artIndex.ids.toSet();
      final rows = (await catalog.rawQuery(
        'SELECT c.id, c.rarity, e.release_date, c.phash, c.dhash '
        'FROM cards c LEFT JOIN expansions e ON e.id = c.expansion_id '
        'ORDER BY c.id',
      )).where((row) => artIds.contains(row['id'])).toList();
      final rng = math.Random(20261215);
      final shuffled = [...rows]..shuffle(rng);
      final picked = shuffled.take(200).toList();
      var wrongHigh = 0;
      var correctHigh = 0;
      var ambiguous = 0;
      var low = 0;
      final marginSweep = <double, ({int correct, int wrong})>{
        for (final margin in [0.020, 0.030, 0.040, 0.050, 0.060])
          margin: (correct: 0, wrong: 0),
      };
      final timings = <int>[];
      for (final row in picked) {
        final id = row['id'] as String;
        final file = File('tools/out/card_images/${_safeStem(id)}.webp');
        if (!await file.exists()) continue;
        final source = cv.imdecode(await file.readAsBytes(), cv.IMREAD_COLOR);
        try {
          final canvas = cv.resize(source, (
            ScannerConfig.kArtCanvasWidth,
            ScannerConfig.kArtCanvasHeight,
          ), interpolation: cv.INTER_AREA);
          try {
            final perturbed = _perturb(canvas, rng);
            try {
              final layout = ArtLayoutValue.fromCatalog(
                row['rarity'] as String?,
                row['release_date'] as String?,
              );
              final crop = ArtCropper.cropArt(perturbed, layout);
              try {
                final sw = Stopwatch()..start();
                final descriptor = ArtDescriptor.fromCrop(crop);
                final candidates = artIndex.topK(
                  descriptor,
                  k: ScannerConfig.kArtTopK,
                );
                timings.add(sw.elapsedMilliseconds);
                final evaluation = ArtMatcher.evaluate(
                  candidates0: candidates,
                  candidates180: const [],
                );
                final top = candidates.firstOrNull;
                final margin = marginSweep.keys.toList();
                for (final threshold in margin) {
                  if (top != null &&
                      top.similarity >= ScannerConfig.kArtMinSimilarity &&
                      evaluation.margin >= threshold) {
                    final previous = marginSweep[threshold]!;
                    marginSweep[threshold] = top.cardId == id
                        ? (correct: previous.correct + 1, wrong: previous.wrong)
                        : (
                            correct: previous.correct,
                            wrong: previous.wrong + 1,
                          );
                  }
                }
                switch (evaluation.decision) {
                  case ArtDecision.high:
                    if (top?.cardId == id) {
                      correctHigh++;
                    } else {
                      wrongHigh++;
                    }

                  case ArtDecision.tie:
                    ambiguous++;
                  case ArtDecision.fallback:
                    low++;
                  case ArtDecision.gateFail:
                    low++;
                }
              } finally {
                crop.dispose();
              }
            } finally {
              perturbed.dispose();
            }
          } finally {
            canvas.dispose();
          }
        } finally {
          source.dispose();
        }
      }
      timings.sort();
      int percentile(double fraction) => timings.isEmpty
          ? 0
          : timings[((timings.length - 1) * fraction).round()];
      print(
        'Dart art calibration: wrong_high=$wrongHigh '
        'correct_high=$correctHigh ambiguous=$ambiguous low=$low '
        'p50/p95=${percentile(.50)}/${percentile(.95)}ms',
      );
      for (final entry in marginSweep.entries) {
        print(
          'margin_sweep=${entry.key.toStringAsFixed(3)} '
          'correct_high=${entry.value.correct} wrong_high=${entry.value.wrong}',
        );
      }
      expect(wrongHigh, 0);
    } finally {
      await CardCatalogDatabase.instance.close();
      await CardArtDatabase.instance.close();
      CardCatalogDatabase.debugDatabaseFactory = null;
      CardCatalogDatabase.debugDatabasePath = null;
      CardArtDatabase.debugDatabaseFactory = null;
      CardArtDatabase.debugDatabasePath = null;
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}

cv.Mat _perturb(cv.Mat source, math.Random rng) {
  final center = cv.Point2f(source.width / 2, source.height / 2);
  final matrix = cv.getRotationMatrix2D(
    center,
    rng.nextDouble() * 10 - 5,
    0.9 + rng.nextDouble() * 0.1,
  );
  center.dispose();
  final rotated = cv.warpAffine(
    source,
    matrix,
    (source.width, source.height),
    flags: cv.INTER_CUBIC,
    borderMode: cv.BORDER_REFLECT_101,
  );
  matrix.dispose();
  final bright = cv.convertScaleAbs(
    rotated,
    alpha: 0.7 + rng.nextDouble() * 0.6,
  );
  rotated.dispose();
  final sigma = rng.nextDouble() * 1.5;
  if (sigma == 0) return bright;
  final blurred = cv.gaussianBlur(bright, (0, 0), sigma);
  bright.dispose();
  return blurred;
}

String _safeStem(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

extension<T> on List<T> {
  T? get firstOrNull => length == 0 ? null : elementAt(0);
}
