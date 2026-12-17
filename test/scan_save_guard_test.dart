import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:cardex/scanner/card_recognizer.dart';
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

    test('high confidence auto-saves only once per held card', () async {
      final guard = ScanSaveGuard();
      var count = 0;
      final first = await guard.autoSave(
        confidence: ScanConfidence.high,
        cardId: 'card-1',
        save: () async => count++,
      );
      final second = await guard.autoSave(
        confidence: ScanConfidence.high,
        cardId: 'card-1',
        save: () async => count++,
      );

      expect(first, ScanSaveOutcome.saved);
      expect(second, ScanSaveOutcome.alreadySaved);
      expect(count, 1);
    });

    test('medium and low confidence wait for manual confirmation', () async {
      final guard = ScanSaveGuard();
      var count = 0;

      for (final confidence in [ScanConfidence.medium, ScanConfidence.low]) {
        expect(
          await guard.autoSave(
            confidence: confidence,
            cardId: confidence.name,
            save: () async => count++,
          ),
          ScanSaveOutcome.requiresConfirmation,
        );
      }

      expect(count, 0);
    });

    test('leaving the frame re-arms auto-save for the same card', () async {
      final guard = ScanSaveGuard();
      var count = 0;
      Future<void> save() async => count++;
      await guard.autoSave(
        confidence: ScanConfidence.high,
        cardId: 'card-1',
        save: save,
      );
      expect(
        await guard.autoSave(
          confidence: ScanConfidence.high,
          cardId: 'card-1',
          save: save,
        ),
        ScanSaveOutcome.alreadySaved,
      );

      guard.cardLeftFrame();

      expect(
        await guard.autoSave(
          confidence: ScanConfidence.high,
          cardId: 'card-1',
          save: save,
        ),
        ScanSaveOutcome.saved,
      );
      expect(count, 2);
    });

    test('a different recognized card can save without a frame exit', () async {
      final guard = ScanSaveGuard();
      var count = 0;
      Future<void> save() async => count++;
      await guard.autoSave(
        confidence: ScanConfidence.high,
        cardId: 'card-1',
        save: save,
      );

      expect(
        await guard.autoSave(
          confidence: ScanConfidence.high,
          cardId: 'card-2',
          save: save,
        ),
        ScanSaveOutcome.saved,
      );
      expect(count, 2);
    });

    test('failed auto-save can be retried from confirmation', () async {
      final guard = ScanSaveGuard();
      var count = 0;
      final failed = await guard.autoSave(
        confidence: ScanConfidence.high,
        cardId: 'card-1',
        save: () async {
          count++;
          throw Exception('database unavailable');
        },
      );
      final retried = await guard.runForCard('card-1', () async {
        count++;
      });

      expect(failed, ScanSaveOutcome.failed);
      expect(retried, ScanSaveOutcome.saved);
      expect(count, 2);
    });
  });
}
