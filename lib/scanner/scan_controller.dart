import 'dart:math' as math;

import 'fingerprint.dart';
import 'scanner_config.dart';

/// A normalized point (0..1 in frame coordinates).
class NormPoint {
  final double x;
  final double y;
  const NormPoint(this.x, this.y);

  double distanceTo(NormPoint o) {
    final dx = x - o.x;
    final dy = y - o.y;
    return math.sqrt(dx * dx + dy * dy);
  }
}

/// One analyzed live frame (pure Dart — no camera/OpenCV types).
class CardObservation {
  /// 4 corners ordered TL, TR, BR, BL (normalized 0..1).
  final List<NormPoint> quad;

  /// Individual gate results (false = gate failed).
  final bool passesGates;
  final bool gateSharpness;
  final bool gateExposure;
  final bool gateGlare;
  final bool gateSize;
  final bool gateInFrame;
  final bool gateShape;

  /// phash+dhash packed preview fingerprint, nullable.
  final Fingerprint? previewFingerprint;

  const CardObservation({
    required this.quad,
    required this.passesGates,
    this.gateSharpness = true,
    this.gateExposure = true,
    this.gateGlare = true,
    this.gateSize = true,
    this.gateInFrame = true,
    this.gateShape = true,
    this.previewFingerprint,
  });

  /// Max corner movement vs [prev] as fraction of frame diagonal.
  double maxJitterVs(CardObservation prev) {
    const diag = 1.41421356; // sqrt(2) for unit frame
    var m = 0.0;
    for (var i = 0; i < quad.length && i < prev.quad.length; i++) {
      final d = quad[i].distanceTo(prev.quad[i]) / diag;
      if (d > m) m = d;
    }
    return m;
  }

  /// First failing gate name for UI hints, or null.
  String? firstFailingGate() {
    if (!gateInFrame) return 'Fit the whole card';
    if (!gateSize) return 'Move closer';
    if (!gateSharpness) return 'Hold steady';
    if (!gateGlare) return 'Too much glare';
    if (!gateExposure) return 'Too dark';
    if (!gateShape) return 'Hold the card flat';
    return null;
  }
}

/// Events fed into [ScanController].
sealed class ScanEvent {
  const ScanEvent();
}

class FrameAnalyzed extends ScanEvent {
  final CardObservation? observation; // null = no card found this frame
  const FrameAnalyzed(this.observation);
}

class CaptureDone extends ScanEvent {
  const CaptureDone();
}

class StillCheckFailed extends ScanEvent {
  const StillCheckFailed();
}

class RecognitionDone extends ScanEvent {
  final bool lowConfidence;
  const RecognitionDone({required this.lowConfidence});
}

class ResultDismissed extends ScanEvent {
  const ResultDismissed();
}

class ScanAgainRequested extends ScanEvent {
  const ScanAgainRequested();
}

/// Commands emitted by the controller for the UI/worker layer.
enum ScanCommand { none, capture }

enum ScanState {
  searching,
  locking,
  capturing,
  recognizing,
  showingResult,
  waitingForNewCard,
}

/// Pure-Dart scan state machine (JOB 5 — no camera/OpenCV imports).
///
/// Rules:
/// - Searching → Locking on a gate-passing frame.
/// - Locking needs [ScannerConfig.kStableFrames] consecutive passing
///   frames with corner jitter ≤ [ScannerConfig.kMaxCornerJitter];
///   any failure/jump resets the counter. [progress] is 0..1.
/// - Locking complete → emit `capture` exactly once → Capturing →
///   Recognizing (frames ignored) → ShowingResult (frames ignored).
/// - Result dismissed → WaitingForNewCard: re-arm only on (a) card
///   absent for [ScannerConfig.kAbsentFramesToRearm] frames, or
///   (b) a stable visible card whose preview fingerprint differs
///   from the last accepted card by ≥ [ScannerConfig.kNewCardHashDistance].
/// - Low-confidence + ScanAgain → Searching immediately.
/// - Still-check failures retry up to [ScannerConfig.kMaxStillRetries],
///   then return to Searching with [showSteadyHint] true.
class ScanController {
  ScanState _state = ScanState.searching;
  int _stableCount = 0;
  CardObservation? _lastLockingFrame;
  Fingerprint? _lastAcceptedFingerprint;
  int _absentCount = 0;
  int _stillRetries = 0;
  bool _lowConfidence = false;

  /// Set when still retries are exhausted: UI shows "Hold steady".
  bool showSteadyHint = false;

  ScanState get state => _state;
  bool get isLowConfidence => _lowConfidence;

  /// Locking progress 0..1 for the UI ring.
  double get progress => _state == ScanState.locking
      ? (_stableCount / ScannerConfig.kStableFrames).clamp(0.0, 1.0)
      : (_state == ScanState.searching ? 0.0 : 1.0);

  /// Feed [event]; returns the command to execute (usually none).
  ScanCommand onEvent(ScanEvent event) {
    switch (event) {
      case FrameAnalyzed(:final observation):
        return _onFrame(observation);
      case CaptureDone():
        if (_state == ScanState.capturing) {
          _state = ScanState.recognizing;
        }
        return ScanCommand.none;
      case StillCheckFailed():
        return _onStillFailed();
      case RecognitionDone(:final lowConfidence):
        if (_state == ScanState.recognizing || _state == ScanState.capturing) {
          _lowConfidence = lowConfidence;
          _state = ScanState.showingResult;
        }
        return ScanCommand.none;
      case ResultDismissed():
        if (_state == ScanState.showingResult) {
          _absentCount = 0;
          _stableCount = 0;
          _lastLockingFrame = null;
          _state = ScanState.waitingForNewCard;
        }
        return ScanCommand.none;
      case ScanAgainRequested():
        if (_state == ScanState.showingResult && _lowConfidence) {
          _resetToSearching();
        }
        return ScanCommand.none;
    }
  }

  void _resetToSearching() {
    _state = ScanState.searching;
    _stableCount = 0;
    _lastLockingFrame = null;
    _absentCount = 0;
    _lowConfidence = false;
  }

  ScanCommand _onStillFailed() {
    if (_state != ScanState.capturing && _state != ScanState.recognizing) {
      return ScanCommand.none;
    }
    _stillRetries++;
    if (_stillRetries > ScannerConfig.kMaxStillRetries) {
      showSteadyHint = true;
      _stillRetries = 0;
      _resetToSearching();
    } else {
      // Retry the capture/lock cycle for the still-visible card.
      _state = ScanState.searching;
      _stableCount = 0;
      _lastLockingFrame = null;
    }
    return ScanCommand.none;
  }

  ScanCommand _onFrame(CardObservation? obs) {
    switch (_state) {
      case ScanState.searching:
        if (obs != null && obs.passesGates) {
          _state = ScanState.locking;
          _stableCount = 1;
          _lastLockingFrame = obs;
          showSteadyHint = false;
        }
        return ScanCommand.none;

      case ScanState.locking:
        if (obs == null || !obs.passesGates) {
          _state = ScanState.searching;
          _stableCount = 0;
          _lastLockingFrame = null;
          return ScanCommand.none;
        }
        final prev = _lastLockingFrame;
        if (prev != null &&
            obs.maxJitterVs(prev) > ScannerConfig.kMaxCornerJitter) {
          // Jitter reset: restart the stable sequence with this frame.
          _stableCount = 1;
          _lastLockingFrame = obs;
          return ScanCommand.none;
        }
        _stableCount++;
        _lastLockingFrame = obs;
        if (_stableCount >= ScannerConfig.kStableFrames) {
          _state = ScanState.capturing;
          _lastAcceptedFingerprint = obs.previewFingerprint;
          return ScanCommand.capture;
        }
        return ScanCommand.none;

      case ScanState.capturing:
      case ScanState.recognizing:
      case ScanState.showingResult:
        // Paused: frames are ignored entirely.
        return ScanCommand.none;

      case ScanState.waitingForNewCard:
        return _onFrameWhileWaiting(obs);
    }
  }

  ScanCommand _onFrameWhileWaiting(CardObservation? obs) {
    // (a) Card gone for N consecutive analyzed frames → re-arm.
    if (obs == null || obs.quad.isEmpty) {
      _absentCount++;
      if (_absentCount >= ScannerConfig.kAbsentFramesToRearm) {
        _resetToSearching();
      }
      return ScanCommand.none;
    }
    _absentCount = 0;

    // (b) A *different* stable card: fingerprint far from the last
    // accepted card. Re-arm into Locking with this frame counted.
    final last = _lastAcceptedFingerprint;
    final cur = obs.previewFingerprint;
    if (last != null && cur != null && obs.passesGates) {
      final dist = Fingerprint.hamming(last, cur);
      if (dist >= ScannerConfig.kNewCardHashDistance) {
        _state = ScanState.locking;
        _stableCount = 1;
        _lastLockingFrame = obs;
        return ScanCommand.none;
      }
    }
    return ScanCommand.none;
  }
}
