
import 'dart:async';

import 'card_recognizer.dart';

enum ScanSaveOutcome {
  saved,
  failed,
  ignored,
  requiresConfirmation,
  alreadySaved,
}

class ScanSaveGuard {
  bool _inFlight = false;
  String? _lastSavedCardId;
  bool get inFlight => _inFlight;

  bool wasSaved(String cardId) => _lastSavedCardId == cardId;

  void cardLeftFrame() {
    _lastSavedCardId = null;
  }

  Future<ScanSaveOutcome> autoSave({
    required ScanConfidence confidence,
    required String cardId,
    required Future<void> Function() save,
  }) async {
    if (confidence != ScanConfidence.high) {
      return ScanSaveOutcome.requiresConfirmation;
    }
    return runForCard(cardId, save);
  }

  Future<ScanSaveOutcome> runForCard(
    String cardId,
    Future<void> Function() save,
  ) async {
    if (_lastSavedCardId == cardId) return ScanSaveOutcome.alreadySaved;
    final outcome = await run(save);
    if (outcome == ScanSaveOutcome.saved) _lastSavedCardId = cardId;
    return outcome;
  }

  Future<ScanSaveOutcome> run(Future<void> Function() save) async {
    if (_inFlight) return ScanSaveOutcome.ignored;
    _inFlight = true;
    try {
      await save();
      return ScanSaveOutcome.saved;
    } catch (_) {
      return ScanSaveOutcome.failed;
    } finally {
      _inFlight = false;
    }
  }
}
