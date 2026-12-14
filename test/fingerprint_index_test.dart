// ignore_for_file: avoid_print
import 'dart:math';
import 'dart:typed_data';

import 'package:cardex/data/db/card_catalog_database.dart';
import 'package:cardex/scanner/fingerprint.dart';
import 'package:cardex/scanner/fingerprint_index.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(setupCatalogFixture);
  tearDownAll(teardownCatalogFixture);

  test(
    'index loads full catalog; own fingerprint is top-1 score 0 (200 random)',
    () async {
      final db = await CardCatalogDatabase.instance.database;
      final sw = Stopwatch()..start();
      final index = await FingerprintIndex.load(db);
      final loadMs = sw.elapsedMilliseconds;
      print('FingerprintIndex load: ${index.length} cards in ${loadMs}ms');
      expect(index.length, greaterThan(20000));

      final rng = Random(42);
      final picks = <int>{};
      while (picks.length < 200) {
        picks.add(rng.nextInt(index.length));
      }

      var topKMsTotal = 0;
      for (final i in picks) {
        final q = index.fingerprintAt(i);
        final sw2 = Stopwatch()..start();
        final top = index.topK(q, k: 10);
        topKMsTotal += sw2.elapsedMicroseconds;
        expect(top, isNotEmpty);
        expect(top.first.$1, i, reason: 'card ${index.ids[i]} must be top-1');
        expect(top.first.$2, 0);
        // Ascending order.
        for (var j = 1; j < top.length; j++) {
          expect(top[j].$2, greaterThanOrEqualTo(top[j - 1].$2));
        }
      }
      final avgMs = topKMsTotal / 1000 / picks.length;
      print(
        'topK(k=10) over full catalog: avg ${avgMs.toStringAsFixed(3)}ms '
        '(${topKMsTotal}us total for ${picks.length} queries)',
      );
      expect(avgMs, lessThan(20), reason: 'JOB 3 target < 20ms');
    },
  );

  test('topK returns empty for empty index', () {
    final empty = FingerprintIndex.fromFingerprints(const [], const []);
    final q = Fingerprint([0, 0, 0, 0], Uint8List(64));
    expect(empty.topK(q), isEmpty);
  });
}
