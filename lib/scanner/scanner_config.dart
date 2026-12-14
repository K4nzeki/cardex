/// Every scanner threshold in one place (JOB 5, rule 3: no magic numbers).
///
/// Starting values are the prompt's guesses. JOBs 7–8 replace them
/// with measured numbers and record the basis in each comment.
/// Until then, each constant documents where its guess came from.
abstract final class ScannerConfig {
  // ---- State machine (JOB 5 guesses from the task prompt) ----

  /// Consecutive gate-passing frames required to lock.
  /// Measured on-device (RMX3760, 2026-12-14): analyzed results
  /// arrive every ~70ms (detect 15-60ms at 320px). Owner target:
  /// capture within 1-3s of a steady hold. 4 frames ~= 0.3s of
  /// stability evidence once gates pass; motion safety comes from
  /// the sharpness gate + jitter check, not frame count.
  static const int kStableFrames = 4;

  /// Max corner movement between consecutive locking frames, as a
  /// fraction of the frame diagonal.
  /// Measured on-device: hand-held drift routinely exceeds the
  /// original 1.2% between frames (lock reset every frame before
  /// this change, even with all other gates passing). 2.5% still
  /// rejects deliberate fast movement (which jumps >>5%) while
  /// tolerating natural hand drift at ~14 analyzed fps.
  static const double kMaxCornerJitter = 0.025;

  /// Consecutive no-card frames in WaitingForNewCard before re-arm.
  /// Prompt guess: 6.
  static const int kAbsentFramesToRearm = 6;

  /// Preview-fingerprint Hamming distance (0..128) that counts as a
  /// *different* card for re-arm path (b). Prompt guess: 24 — JOB 8
  /// calibrates from same-card vs different-card distributions.
  static const int kNewCardHashDistance = 24;

  /// Still-photo re-check failures tolerated before showing a hint.
  /// Prompt: max 2 retries.
  static const int kMaxStillRetries = 2;

  // ---- Detection (JOB 6 guesses) ----

  /// Minimum card area as a fraction of the frame. Prompt: 25%.
  static const double kMinCardAreaFrac = 0.25;

  /// Maximum card area as a fraction of the frame (fully-in-frame gate).
  /// Prompt: 85%.
  static const double kMaxCardAreaFrac = 0.85;

  /// approxPolyDP epsilon as a fraction of contour perimeter. Prompt: 2–3%.
  static const double kApproxPolyEpsilonFrac = 0.025;

  /// Interior angle acceptance range in degrees. Prompt: 78–102°.
  static const double kMinInteriorAngleDeg = 78;
  static const double kMaxInteriorAngleDeg = 102;

  /// Opposite-side ratio acceptance range. Prompt: 0.8–1.25.
  static const double kMinOppositeSideRatio = 0.8;
  static const double kMaxOppositeSideRatio = 1.25;

  /// Long/short side ratio acceptance range (card is 63×88 = 1.397).
  /// Prompt: 1.30–1.50.
  static const double kMinSideRatio = 1.30;
  static const double kMaxSideRatio = 1.50;

  /// Fully-in-frame margin: every corner at least this fraction of
  /// the analysis (sensor) frame width/height from every edge.
  /// Measured on-device (RMX3760): a fully visible held card showed
  /// min margins X=9.4% Y=3.9% — comfortable at 2%, failing at the
  /// original 3% on the Y axis. The still-photo re-detection on the
  /// same sensor frame is the final cut-off check.
  static const double kEdgeMarginFrac = 0.02;

  // ---- Quality gates on the warped card (normalized 252×352) ----
  // Measured in JOB 7 (`test/scanner_calibration_test.dart`, synthetic
  // scenes on the dev host; re-measure on a real phone per README):
  //   clean            sharp=4672 luma=200 glare=0.0000  -> PASS 10/10
  //   box-blur x1      sharp=603                          -> PASS 10/10
  //   box-blur x2      sharp=433                          -> must FAIL
  //   box-blur x6      sharp=156                          -> must FAIL
  //   bright x1.4      luma=242 glare=0.83                -> FAIL (E+G)
  //   dark x0.6        luma=120                           -> PASS 10/10
  //   dark x0.35       luma=70                            -> must FAIL
  //   glare blob 2%    glare=0.0202                       -> must FAIL
  //   glare blob 5%    glare=0.0526                       -> FAIL
  //   edge-cut 40%     no quad detected                   -> FAIL
  //   small card 12%   no quad detected                   -> FAIL

  /// Minimum variance-of-Laplacian for "sharp".
  /// Measured: clean 4672, 1-pass box blur 603, 2-pass 433, 6-pass 156.
  /// 500 sits between 1-pass (still readable) and 2-pass (soft).
  static const double kMinSharpness = 500;

  /// Mean luma acceptance range (0..255).
  /// Measured: clean 200, x0.6 dark 120 (pass), x0.35 70 (fail),
  /// x1.4 bright 242 (fail via glare too). Range 90..235.
  static const double kMinExposureMean = 90;
  static const double kMaxExposureMean = 235;

  /// Max fraction of pixels ≥250 (glare).
  /// Measured: clean 0.0000, 2% blob 0.0202, 5% blob 0.0526.
  /// 0.015 rejects a 2% blob with a wide margin under clean cards.
  static const double kMaxGlareFrac = 0.015;

  // ---- Recognition (JOB 8 guesses, calibrated there) ----

  /// Fingerprint distance (0..128) for "tight" top-1 acceptance.
  /// Measured (JOB 8, 300 perturbed renders, 224 detected):
  /// correct top-1 p50=8 p90=14 p99=18 max=19; wrong top-1
  /// overlaps (p50=12), so distance ALONE cannot separate them.
  /// Joint rule (dist<=TIGHT & margin>=4): tight=16 gives
  /// 0 wrong accepts / 126 accepted with 65.3% correct recall.
  static const int kFpTight = 16;

  /// Fingerprint distance for "loose" agreement with an OCR candidate.
  /// Measured: correct matches reach p99=18/max=19 under perturbation;
  /// 24 covers those while the OCR number+total+name agreement
  /// provides the discrimination (JOB 8 sweep).
  static const int kFpLoose = 24;

  /// Required margin between top-1 and best different card for the
  /// fingerprint-only high-confidence path.
  /// Measured (JOB 8 joint sweep): margin>=4 -> 0 wrong accepts at
  /// every tightness tested (6..20); margin=0 -> up to 13.8% wrong.
  /// Margin is the discriminating signal; 4 is the smallest value
  /// with 0/126..0/224 wrong accepts, keeping recall maximal.
  static const int kFpMargin = 4;

  /// Rectified card size for fingerprinting (252×352 ≈ 63×88 at 4px/mm).
  static const int kWarpWidth = 252;

  /// Live preview analysis width (downscaled Y plane). Prompt: ~320px.
  static const int kLiveAnalysisWidth = 320;

  /// Analyze every Nth camera frame. Prompt: every 2nd–3rd frame.
  static const int kLiveFrameStride = 2;
}
