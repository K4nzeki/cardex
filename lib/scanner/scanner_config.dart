/// Every scanner threshold in one place (JOB 5, rule 3: no magic numbers).
///
/// Starting values are the prompt's guesses. JOBs 7–8 replace them
/// with measured numbers and record the basis in each comment.
/// Until then, each constant documents where its guess came from.
abstract final class ScannerConfig {
  // ---- State machine (JOB 5 guesses from the task prompt) ----

  /// Consecutive gate-passing frames required to lock.
  static const int kStableFrames = 4;

  /// Max corner movement between consecutive locking frames, as a
  /// fraction of the frame diagonal.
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

  /// Minimum card area as a fraction of the frame.
  /// 0.08 (8%) allows cards held at comfortable distance to be detected.
  static const double kMinCardAreaFrac = 0.08;

  /// Maximum card area as a fraction of the frame (fully-in-frame gate).
  /// Prompt: 85%.
  static const double kMaxCardAreaFrac = 0.95;

  /// approxPolyDP epsilon as a fraction of contour perimeter. Prompt: 2–3%.
  static const double kApproxPolyEpsilonFrac = 0.025;

  /// Interior angle acceptance range in degrees. Prompt: 78–102°.
  static const double kMinInteriorAngleDeg = 75;
  static const double kMaxInteriorAngleDeg = 105;

  /// Opposite-side ratio acceptance range. Prompt: 0.8–1.25.
  static const double kMinOppositeSideRatio = 0.75;
  static const double kMaxOppositeSideRatio = 1.30;

  /// Long/short side ratio acceptance range (card is 63×88 = 1.397).
  /// Widened to 1.18–1.65 for perspective-shortened full-art/trainer
  /// layouts and held-at-an-angle shots; the still gate remains final.
  static const double kMinSideRatio = 1.18;
  static const double kMaxSideRatio = 1.65;

  /// Full-card margin for auto-crop (outward expansion in fractions).
  static const double kFullCardMargin = 0.04;

  /// Minimum contour area fraction for the min-area-rect fallback.
  /// Used only when no approxPoly quad passes; keeps phone-edge and
  /// non-convex frames from becoming hard misses.
  static const double kFallbackMinAreaFrac = 0.04;

  /// Fully-in-frame margin: every corner at least this fraction of
  /// the analysis (sensor) frame width/height from every edge.
  static const double kEdgeMarginFrac = 0.015;

  // ---- Quality gates on the warped card (normalized 252×352) ----

  /// Minimum variance-of-Laplacian for "sharp".
  /// 250 sits safely under live frame noise while filtering heavy motion blur.
  static const double kMinSharpness = 250;

  /// Mean luma acceptance range (0..255).
  /// 50..235 accommodates normal indoor room lighting.
  static const double kMinExposureMean = 50;
  static const double kMaxExposureMean = 235;

  /// Max fraction of pixels ≥250 (glare).
  /// 0.06 allows holo/foil card shine and glossy sleeves while rejecting direct flash flares.
  static const double kMaxGlareFrac = 0.06;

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

  /// Maximum whole-card fingerprint distance at which an exact OCR
  /// match may still be accepted. Measured (JOB 8): correct matches
  /// reach p99=18/max=19, while wrong top-1 matches overlap at p50=12.
  /// 32 therefore allows a weak-but-plausible fingerprint while
  /// rejecting a strong contradiction (e.g. the SV079 screenshot warp
  /// was distance 47–49 from the true card).
  static const int kFpExactOcrContradiction = 32;

  /// Partial-OCR fusion: name+number (total may be misread) scores
  /// this many points; name+set/total and HP each add theirs. A card
  /// reaching [kOcrBoostThreshold] with a non-contradicting fingerprint
  /// (distance <= [kFpExactOcrContradiction] or absent) may resolve
  /// high even when the printed total was misread.
  static const int kOcrBoostNameNumber = 6;
  static const int kOcrBoostNameSet = 4;
  static const int kOcrBoostNumberSet = 4;
  static const int kOcrBoostHp = 2;
  static const int kOcrBoostThreshold = 8;

  /// Rectified card size for fingerprinting (252×352 ≈ 63×88 at 4px/mm).
  static const int kWarpWidth = 252;

  /// OCR-only rectified width. The calibrated visual matchers stay at
  /// [kWarpWidth]; this wider warp preserves collector-number/name text
  /// for ML Kit instead of relying on upscaling a 252 px strip.
  static const int kOcrWarpWidth = 600;

  /// Minimum encoded OCR strip dimensions preserve the previous ML Kit
  /// preprocessing size when the source crop is narrower than 600 px.
  static const int kOcrStripMinWidth = 600;
  static const int kOcrStripMinHeight = 80;
  static const int kOcrStripUpscale = 2;

  /// Full-resolution still width used only for deferred debug diagnostics.
  static const int kDebugStillPreviewWidth = 640;

  /// Card name and collector-number OCR strip locations on the display warp.
  static const double kOcrNumberStripTop = 0.88;
  static const double kOcrNumberStripHeight = 0.12;
  static const double kOcrNameStripTop = 0.0;
  static const double kOcrNameStripHeight = 0.14;

  /// Worker requests include full-resolution decoding and have a generous
  /// timeout to allow slower Android devices to finish native OpenCV work.
  static const int kStillWorkerTimeoutSeconds = 30;

  /// Live preview analysis width (downscaled Y plane). Prompt: ~320px.
  static const int kLiveAnalysisWidth = 320;

  /// Analyze every Nth camera frame. Prompt: every 2nd–3rd frame.
  static const int kLiveFrameStride = 2;

  // ---- Artwork matching (measured by tools/art_spike.py) ----

  /// Rectified canvas used by the artwork descriptor.
  static const int kArtCanvasWidth = 252;
  static const int kArtCanvasHeight = 352;

  /// Grayscale DCT and dHash sizes.
  static const int kArtPhashSize = 48;
  static const int kArtPhashBlock = 12;
  static const int kArtDhashWidth = 9;
  static const int kArtDhashHeight = 8;

  /// Lab colour-layout dimensions and normalisation.
  static const int kArtColorWidth = 4;
  static const int kArtColorHeight = 4;
  static const double kArtClaheClip = 2.0;
  static const int kArtClaheTile = 8;
  static const int kArtGlareThreshold = 250;
  static const String kArtLabEncoding = 'opencv_8bit_raw';
  static const String kArtEmptyColorBinFill = 'nearest_valid';

  /// Similarity weights. The 48x48 hash is the primary evidence; Lab
  /// colour prevents near-identical layouts from selecting the wrong art.
  static const double kArtHashSimilarityWeight = 0.70;
  static const double kArtColorSimilarityWeight = 0.30;

  /// Conservative gate measured on 500 perturbed real cards:
  /// recall@5=80.2%, wrong_high=0, correct_high=124, ambiguous=35,
  /// low=341. These values intentionally prioritize zero wrong answers
  /// over the unmet 85% direct-answer target.
  static const double kArtMinSimilarity = 0.86;
  static const double kArtMargin = 0.060;
  static const double kArtOrientGap = 0.010;
  static const double kArtTieBand = 0.020;
  static const double kRectifyShrink = 0.0;
  static const int kArtVersion = 2;

  /// Number of art candidates kept for tie resolution/fallback.
  static const int kArtTopK = 30;
}
