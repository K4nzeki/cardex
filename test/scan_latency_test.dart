// ignore_for_file: avoid_print
import 'dart:typed_data';
import 'dart:io';

import 'package:cardex/data/db/card_art_database.dart';
import 'package:cardex/scanner/art_cropper.dart';
import 'package:cardex/scanner/art_descriptor.dart';
import 'package:cardex/scanner/art_index.dart';
import 'package:cardex/scanner/card_detector.dart';
import 'package:cardex/scanner/card_rectifier.dart';
import 'package:cardex/scanner/scanner_config.dart';
import 'package:cardex/scanner/scanner_worker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'still worker is faster than full-resolution detection baseline',
    () async {
      const width = 4000;
      const height = 3000;
      final scene = cv.Mat.zeros(height, width, cv.MatType.CV_8UC3);
      cv.rectangle(
        scene,
        cv.Rect(1450, 765, 1100, 1470),
        cv.Scalar(225, 225, 225, 255),
        thickness: -1,
      );
      cv.rectangle(
        scene,
        cv.Rect(1480, 795, 1040, 1410),
        cv.Scalar(25, 55, 190, 255),
        thickness: -1,
      );
      cv.rectangle(
        scene,
        cv.Rect(1530, 850, 940, 620),
        cv.Scalar(35, 155, 75, 255),
        thickness: -1,
      );
      final (_, encoded) = cv.imencode('.jpg', scene);
      scene.dispose();
      final jpeg = Uint8List.fromList(encoded);

      final oldWatch = Stopwatch()..start();
      final decoded = cv.imdecode(jpeg, cv.IMREAD_COLOR);
      final gray = cv.cvtColor(decoded, cv.COLOR_BGR2GRAY);
      final fullResolutionY = CardRectifier.matToUint8List(gray);
      final oldDetection = CardDetector.detectCard(
        fullResolutionY,
        gray.width,
        gray.height,
        gray.width,
      );
      final oldPathMs = oldWatch.elapsedMilliseconds;
      gray.dispose();
      decoded.dispose();

      final worker = await ScannerWorker.spawn();
      expect(worker, isNotNull);
      try {
        final workerWatch = Stopwatch()..start();
        final processed = await worker!.processStillPhoto(
          jpeg,
          includeDescriptors: false,
        );
        final workerPathMs = workerWatch.elapsedMilliseconds;
        expect(processed['detected'], isTrue);
        expect(processed['matchJpeg'], isA<Uint8List>());
        expect(processed['displayJpeg'], isA<Uint8List>());
        expect(workerPathMs, lessThan(500));
        expect(workerPathMs, lessThanOrEqualTo(oldPathMs));
        expect(oldDetection, isNotNull);

        final productionWatch = Stopwatch()..start();
        final production = await worker.processStillPhoto(jpeg);
        final productionMs = productionWatch.elapsedMilliseconds;
        expect(production['descriptors0'], isA<List>());
        print(
          '[CardexScan] synthetic full still CV: '
          'decodeDetectWarpDescriptor=${productionMs}ms '
          'stages=${production['timings']}',
        );

        final upsideDownDescriptors = await worker.processArt180Cached();
        expect(upsideDownDescriptors, hasLength(3));
        final ocrStrips = await worker.processOcrStrips(upsideDown: false);
        expect(ocrStrips.keys, containsAll(['bottom', 'top']));
        expect(ocrStrips['bottom'], isNotEmpty);
        await worker.releaseStill();

        print(
          '[CardexScan] synthetic latency: '
          'oldFullResolution=${oldPathMs}ms '
          'workerDecodeDetectWarp=${workerPathMs}ms '
          'workerStages=${processed['timings']}',
        );
      } finally {
        worker?.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'main-isolate top-K cost is measured on the shipped art index',
    () async {
      sqfliteFfiInit();
      CardArtDatabase.debugDatabaseFactory = databaseFactoryFfi;
      CardArtDatabase.debugDatabasePath = File('assets/database/card_art.db')
          .absolute
          .path;
      try {
        final index = await ArtIndex.load();
        expect(index.isAvailable, isTrue);
        final query = ArtDescriptor(
          phash: Uint8List(8),
          dhash: Uint8List(8),
          color: Uint8List(48),
        );
        final watch = Stopwatch()..start();
        var candidatesReturned = 0;
        for (var orientation = 0; orientation < 2; orientation++) {
          for (final layout in ArtLayout.values) {
            candidatesReturned += index
                .topK(query, k: ScannerConfig.kArtTopK, layout: layout)
                .length;
          }
        }
        print(
          '[CardexScan] art index search: rows=${index.length} '
          'sixLayoutSearches=${watch.elapsedMilliseconds}ms '
          'candidates=$candidatesReturned',
        );
        expect(candidatesReturned, greaterThan(0));
      } finally {
        await CardArtDatabase.instance.close();
        CardArtDatabase.debugDatabaseFactory = null;
        CardArtDatabase.debugDatabasePath = null;
      }
    },
  );
}
