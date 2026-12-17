import 'dart:typed_data';

import 'package:cardex/scanner/fingerprint.dart';
import 'package:cardex/scanner/scan_controller.dart';
import 'package:flutter_test/flutter_test.dart';

NormPoint _p(double x, double y) => NormPoint(x, y);

CardObservation _obs({
  double jitter = 0,
  bool passes = true,
  int hashSeed = 0,
}) {
  // quad roughly centered, optionally shifted by [jitter] (fraction of width)
  final q = [
    _p(0.2 + jitter, 0.2),
    _p(0.8 + jitter, 0.2),
    _p(0.8 + jitter, 0.8),
    _p(0.2 + jitter, 0.8),
  ];
  // preview fingerprint: all zeros, or seed bits flipped in hi word.
  final hi = hashSeed == 0 ? 0 : (hashSeed << 16) & 0xFFFFFFFF;
  return CardObservation(
    quad: q,
    passesGates: passes,
    previewFingerprint: Fingerprint([hi, 0, 0, 0], Uint8List(64)),
  );
}

ScanController _lockedController({int hashSeed = 0}) {
  final c = ScanController();
  // kStableFrames (4) stable frames -> capture (first: searching->locking)
  expect(c.onEvent(FrameAnalyzed(_obs(hashSeed: hashSeed))), ScanCommand.none);
  for (var i = 0; i < 3; i++) {
    final cmd = c.onEvent(FrameAnalyzed(_obs(hashSeed: hashSeed)));
    if (i < 2) {
      expect(cmd, ScanCommand.none);
    } else {
      expect(cmd, ScanCommand.capture);
    }
  }
  expect(c.state, ScanState.capturing);
  expect(c.onEvent(const CaptureDone()), ScanCommand.none);
  expect(c.state, ScanState.recognizing);
  return c;
}

void main() {
  test('(1) stable card triggers exactly one capture', () {
    final c = ScanController();
    var captures = 0;
    // 10 stable frames: capture must fire exactly once (4th frame).
    for (var i = 0; i < 10; i++) {
      if (c.onEvent(FrameAnalyzed(_obs())) == ScanCommand.capture) {
        captures++;
      }
    }
    expect(captures, 1);
    expect(c.state, ScanState.capturing);

    // Further frames in capturing/recognizing are ignored.
    expect(c.onEvent(FrameAnalyzed(_obs())), ScanCommand.none);
    c.onEvent(const CaptureDone());
    expect(c.onEvent(FrameAnalyzed(_obs())), ScanCommand.none);
    expect(captures, 1);
  });

  test('(2) same card staying in view after result never re-captures', () {
    final c = _lockedController();
    c.onEvent(const RecognitionDone(lowConfidence: false));
    expect(c.state, ScanState.showingResult);
    // Frames ignored while showing result.
    c.onEvent(FrameAnalyzed(_obs()));
    c.onEvent(const ResultDismissed());
    expect(c.state, ScanState.waitingForNewCard);

    var captures = 0;
    for (var i = 0; i < 30; i++) {
      if (c.onEvent(FrameAnalyzed(_obs())) == ScanCommand.capture) {
        captures++;
      }
    }
    expect(captures, 0);
    expect(c.state, ScanState.waitingForNewCard);
  });

  test('(3) removing card for 6 frames re-arms', () {
    final c = _lockedController();
    c.onEvent(const RecognitionDone(lowConfidence: false));
    c.onEvent(const ResultDismissed());
    expect(c.state, ScanState.waitingForNewCard);

    for (var i = 0; i < 5; i++) {
      c.onEvent(const FrameAnalyzed(null));
      expect(c.state, ScanState.waitingForNewCard, reason: 'frame $i');
    }
    c.onEvent(const FrameAnalyzed(null)); // 6th absent frame
    expect(c.state, ScanState.searching);
  });

  test('(4) different card directly (large hash distance) re-arms', () {
    final c = _lockedController(hashSeed: 0);
    c.onEvent(const RecognitionDone(lowConfidence: false));
    c.onEvent(const ResultDismissed());
    expect(c.state, ScanState.waitingForNewCard);

    // Same card again: stays waiting.
    c.onEvent(FrameAnalyzed(_obs(hashSeed: 0)));
    expect(c.state, ScanState.waitingForNewCard);

    // Different card: 16 bits flipped (>= 24? no - use bigger seed).
    // hashSeed 0x1F << 16 flips 5 bits only; build a far fingerprint:
    final far = CardObservation(
      quad: _obs().quad,
      passesGates: true,
      previewFingerprint: Fingerprint(
        [0xFFFFFFFF, 0xFFFFFFFF, 0, 0], // 64 bits different
        Uint8List(64),
      ),
    );
    c.onEvent(FrameAnalyzed(far));
    expect(c.state, ScanState.locking);
  });

  test('(5) blurry/unstable/edge-cut frames never capture', () {
    final c = ScanController();
    const blurry = CardObservation(
      quad: [
        NormPoint(0.2, 0.2),
        NormPoint(0.8, 0.2),
        NormPoint(0.8, 0.8),
        NormPoint(0.2, 0.8),
      ],
      passesGates: false,
      gateSharpness: false,
    );
    var captures = 0;
    for (var i = 0; i < 10; i++) {
      if (c.onEvent(const FrameAnalyzed(blurry)) == ScanCommand.capture) {
        captures++;
      }
    }
    expect(captures, 0);
    expect(c.state, ScanState.searching);
    expect(blurry.firstFailingGate(), 'Hold steady');
  });

  test('(6) jittering card resets the counter', () {
    final c = ScanController();
    c.onEvent(FrameAnalyzed(_obs())); // locking, count=1
    expect(c.state, ScanState.locking);
    // Big jump: 0.05 of width >> 2.5% of diagonal... diag=1.414, so
    // threshold in x units is 0.025*1.414 ~= 0.035. 0.05 exceeds it.
    var cmd = c.onEvent(FrameAnalyzed(_obs(jitter: 0.05)));
    expect(cmd, ScanCommand.none);
    expect(c.state, ScanState.locking);
    expect(c.progress, closeTo(1 / 4, 1e-9)); // reset to first frame

    // Now stable at the new position: 3 more frames capture.
    cmd = ScanCommand.none;
    for (var i = 0; i < 3; i++) {
      cmd = c.onEvent(FrameAnalyzed(_obs(jitter: 0.05)));
    }
    expect(cmd, ScanCommand.capture);
  });

  test('(7) Scan again on low-confidence re-arms immediately', () {
    final c = _lockedController();
    c.onEvent(const RecognitionDone(lowConfidence: true));
    expect(c.state, ScanState.showingResult);
    expect(c.isLowConfidence, isTrue);
    c.onEvent(const ScanAgainRequested());
    expect(c.state, ScanState.searching);
    expect(c.isLowConfidence, isFalse);
  });

  test('Scan again re-arms high-confidence results without saving', () {
    final c = _lockedController();
    c.onEvent(const RecognitionDone(lowConfidence: false));
    expect(c.state, ScanState.showingResult);
    c.onEvent(const ScanAgainRequested());
    expect(c.state, ScanState.searching);
  });

  test('still-check failures retry twice then show hint and search', () {
    final c2 = ScanController();
    c2.onEvent(FrameAnalyzed(_obs()));
    for (var i = 0; i < 3; i++) {
      c2.onEvent(FrameAnalyzed(_obs()));
    }
    expect(c2.state, ScanState.capturing);
    c2.onEvent(const StillCheckFailed());
    // retry 1 -> searching (will re-lock on next frames)
    expect(c2.state, ScanState.searching);
    expect(c2.showSteadyHint, isFalse);
    // Re-lock and fail again, twice more -> hint + searching.
    for (var attempt = 0; attempt < 2; attempt++) {
      c2.onEvent(FrameAnalyzed(_obs()));
      for (var i = 0; i < 4; i++) {
        c2.onEvent(FrameAnalyzed(_obs()));
      }
      c2.onEvent(const StillCheckFailed());
    }
    expect(c2.state, ScanState.searching);
    expect(c2.showSteadyHint, isTrue);
  });
}
