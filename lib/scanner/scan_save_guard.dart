
import 'dart:async';

enum ScanSaveOutcome { saved, failed, ignored }

class ScanSaveGuard {
  bool _inFlight = false;
  bool get inFlight => _inFlight;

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
