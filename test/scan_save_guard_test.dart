import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:cardex/scanner/scan_save_guard.dart';

void main() {
  group('ScanSaveGuard', () {
    test('(a) one call saves once', () async {
      final guard = ScanSaveGuard();
      var count = 0;
      final outcome = await guard.run(() async {
        count++;
      });
      expect(outcome, ScanSaveOutcome.saved);
      expect(count, 1);
      expect(guard.inFlight, false);
    });

    test('(b) two run calls started in the same tick call save exactly once and second returns ignored', () async {
      final guard = ScanSaveGuard();
      var count = 0;
      final completer = Completer<void>();

      final f1 = guard.run(() async {
        count++;
        await completer.future;
      });
      final f2 = guard.run(() async {
        count++;
      });

      expect(guard.inFlight, true);
      completer.complete();

      final results = await Future.wait([f1, f2]);
      expect(results[0], ScanSaveOutcome.saved);
      expect(results[1], ScanSaveOutcome.ignored);
      expect(count, 1);
      expect(guard.inFlight, false);
    });

    test('(c) a throwing save returns failed and a following run works again', () async {
      final guard = ScanSaveGuard();
      var count = 0;
      final outcome1 = await guard.run(() async {
        count++;
        throw Exception('network error');
      });
      expect(outcome1, ScanSaveOutcome.failed);
      expect(count, 1);
      expect(guard.inFlight, false);

      final outcome2 = await guard.run(() async {
        count++;
      });
      expect(outcome2, ScanSaveOutcome.saved);
      expect(count, 2);
      expect(guard.inFlight, false);
    });

    test('(d) 20 rapid calls -> save called once', () async {
      final guard = ScanSaveGuard();
      var count = 0;
      final completer = Completer<void>();

      final futures = <Future<ScanSaveOutcome>>[];
      for (var i = 0; i < 20; i++) {
        futures.add(guard.run(() async {
          count++;
          await completer.future;
        }));
      }

      completer.complete();
      final results = await Future.wait(futures);

      expect(count, 1);
      expect(results.first, ScanSaveOutcome.saved);
      for (var i = 1; i < 20; i++) {
        expect(results[i], ScanSaveOutcome.ignored);
      }
      expect(guard.inFlight, false);
    });
  });
}
