# TASK PROMPT: Cardex — recognize cards by comparing the PHOTO to the stored card image (feature matching), so OCR is no longer the main signal

You are working in the Flutter project **Cardex** (repo root = folder with `pubspec.yaml`, Android only). Do the jobs **in order**. After every job run its "Done when" check. After every Dart change run `flutter analyze`. Do not refactor unrelated code. Do not commit anything.

## The problem
The scanner has to read the collector number / name with OCR, and OCR keeps failing, so it returns the wrong card or "not sure". The current phash/dhash/histogram fingerprints only say "looks roughly like this card"; they cannot tell reprints apart and drift with glare/foil.

## The idea (this is the whole feature)
Compare the **actual photo of the card** with the **stored reference image of each candidate card**, using local image features, and pick the card whose image really matches.

1. Take the existing fingerprint search (`FingerprintIndex.topK`) to get the **top K candidate cards** (fast, already works, K ≈ 30).
2. For each candidate, compare ORB keypoints of the photo against the candidate's **precomputed ORB keypoints** and verify them geometrically with RANSAC. The number of geometrically consistent matches ("inliers") is the score. The real card gets dozens of inliers; a wrong card gets almost none.
3. If one candidate wins clearly → accept it, **no OCR needed**.
4. If two candidates tie (same artwork, different set) → OCR is used only as a **tiebreak between those candidates**, or the user picks from the short list.

## Facts about this project (verified, do not re-derive)
- Catalog: `assets/database/card_catalog.db`, table `cards` has 23,919 rows; 22,888 have fingerprints; **1,031 are placeholders** (`image_source = 'placeholder'`, no artwork). Columns include `id, name, set_name, local_id, expansion_id, image_url, phash, dhash, histogram, image_source`.
- **Reference card images are NOT inside the APK** (`assets/images` is only a logo and card back). They live on the owner's computer in `tools/out/card_images/` as `<safe id>.webp` (safe id = every char outside `[A-Za-z0-9._-]` replaced by `_`, same rule as `OfflineImageStore.fileNameForCardId`) and are served from the owner's R2 bucket. The app only stores images for cards the user OWNS.
- Therefore the app **cannot** compare against reference images at scan time. We must **precompute compact ORB keypoint data in Python at build time** and ship it as a separate file. Never download images at scan time (the app is offline, and rule "no images for unowned cards" stays).
- The scan pipeline is in `lib/screens/scanner_screen.dart` (`_recognizeStill`) → `lib/scanner/card_rectifier.dart` (warp) → `lib/scanner/card_recognizer.dart` (`CardRecognizer`, `ScanCombiner`). `opencv_dart` (^2.3.3) is already a dependency. Fingerprint code (`lib/scanner/fingerprint.dart`) has a golden test that must keep passing.
- The warped card is portrait with aspect 1 : 1.397 (`CardRectifier.rectify(..., outWidth:)`).
- Python tools use `pip install numpy pillow` today; this task adds `opencv-python` (and `numpy`) for NEW tool scripts only.

## Rules (do not break these)
1. **Everything stays offline at scan time.** No network.
2. **A wrong answer is worse than "not sure".** Only show ONE card as the answer when the result is confident; otherwise show a list of up to 5 candidate cards.
3. Do NOT change the existing catalog DB schema, `tools/build_card_catalog.py`, or the fingerprint algorithm. The new data goes in a NEW separate file `card_features.db`.
4. If `card_features.db` is missing or a card has no features, the scanner must **fall back to the current behavior** and never crash.
5. Every threshold lives in `lib/scanner/scanner_config.dart` (and, for Python, one `FEATURE_CONFIG` block at the top of the tool) as a named constant with a comment saying how it was measured. No magic numbers elsewhere.
6. Never block the UI thread with long work. Do not add work to the live preview loop (detector/state machine stay untouched).
7. **Python and Dart must use the same feature settings.** Put the ORB parameters in one place per language and add a test that checks they are equal (JOB 5).
8. Before using ANY `opencv_dart` API (ORB, BFMatcher/knnMatch, estimateAffinePartial2D, KeyPoint, Mat from bytes), read its source in `~/.pub-cache/hosted/pub.dev/opencv_dart-<version>/` and the repo's existing use in `card_rectifier.dart`. Do not guess names or parameter lists.
9. If a step is blocked after TWO honest fix attempts, STOP and report exactly what failed.
10. Time from "capture" to "result shown" must stay **under about 1.5 s**, and the feature step must add **under ~250 ms**.

## Decisions already made (follow them, do not ask)
- Detector: **ORB**, binary 32-byte descriptors, Hamming distance. (AKAZE only if JOB 4 shows ORB cannot reach the targets, and then report it before switching.)
- Both reference and photo are compared on the **same rectified canvas**: width `kFeatCanvasW = 320`, height `round(320 * 1.397) = 447`, whole card including border. Reference image → resize to that canvas (INTER_AREA). Photo → `CardRectifier.rectify(still, quad, outWidth: kFeatCanvasW)`.
- Reference side stores the **top N = 80 keypoints by response** per card (positions quantized to 1 byte each: `x/canvasW*255`, `y/canvasH*255`, plus the 32-byte descriptor = 34 bytes/keypoint). Photo side extracts up to **500** keypoints.
- Matching: `knnMatch` k=2 with Lowe ratio test, then `estimateAffinePartial2D` with RANSAC (similarity transform: rotation + scale + shift). Score = **inlier count**.
- Storage file: SQLite `card_features.db`, table `features(card_id TEXT PRIMARY KEY, n INTEGER, kp BLOB, desc BLOB)`, plus table `meta(key TEXT, value TEXT)` with the config used and a version. Only cards with real artwork (not placeholder) get rows.
- The file is installed exactly like the catalog (`card_catalog.db` + `card_catalog.version`): bundled as an asset, copied to app storage on first run / when the version changes. Read `lib/data/db/card_catalog_database.dart` and mirror it. **Make bundling optional** (if the asset is not in `pubspec.yaml` or the file is missing, the app builds and runs without it).

---

## JOB 0 — Read first, change nothing
Print a 12-line summary of: `lib/scanner/card_recognizer.dart`, `lib/scanner/card_rectifier.dart`, `lib/scanner/fingerprint_index.dart` (`topK`, `ids`), `lib/screens/scanner_screen.dart` (`_recognizeStill`, `_showResultSheet`), `lib/scanner/scanner_config.dart`, `lib/data/db/card_catalog_database.dart` (how the DB is copied/opened/versioned), `tools/build_card_catalog.py` (how images are named/located, CLI style), `test/scanner_recognition_calibration_test.dart`, `pubspec.yaml` assets section.
State which of the following exist: `tools/out/card_images/` with images (count them), `opencv-python` installed (`python3 -c "import cv2; print(cv2.__version__)"`), and the `opencv_dart` package in the pub cache (version). **If `tools/out/card_images/` is empty or missing, STOP after JOB 0 and tell the owner to run the catalog builder first; this task cannot be calibrated without reference images.**
**Done when:** the summary is printed.

## JOB 1 — Spike: does ORB actually work here? (Python, throwaway, 1 hour max)
Write `tools/feature_spike.py` (not shipped). Using 200 random reference images:
1. Create perturbed "photo" versions (you may use OpenCV): perspective warp (±6% corner shift), rotation ±5°, scale 0.9–1.0, brightness ×0.7–1.3, Gaussian blur σ 0–1.5, a white glare blob covering 2–5% of the card, a diagonal low-contrast rainbow gradient overlay (fake holo), JPEG quality 60–90. Re-warp them back to the 320×447 canvas as the app would.
2. Run the whole method (ORB 500 on the photo, ORB top-80 on each reference, ratio test 0.75–0.85, `estimateAffinePartial2D` RANSAC threshold 4–8 px) against (a) the true card, (b) 30 random other cards, (c) the nearest **same-artwork reprint** if you can find one (reference images whose phash distance ≤ 6 but ids differ).
3. Print inlier-count distributions (p5/p50/p95) for true vs wrong, and the time per comparison.
**Done when:** the table is printed. **Go/no-go:** go if true-card p5 inliers is at least 3× the wrong-card p95 inliers. If not, try N=120 keypoints or AKAZE once, report the result, and continue with whichever passes.

## JOB 2 — Build the feature file (Python)
Create `tools/build_card_features.py`:
1. Args: `--catalog assets/database/card_catalog.db`, `--images-dir tools/out/card_images`, `--output assets/database/card_features.db`, `--workers 4`, `--limit 0`.
2. For every non-placeholder card id: load `<safe id>.webp` (PIL) → RGB → resize to 320×447 (INTER_AREA via OpenCV) → ORB (config below) → keep top-80 by response → quantize positions → write one row. Skip cards with fewer than 15 keypoints and list them in `tools/out/features_report.txt` together with missing images.
3. Put the ORB parameters in one `FEATURE_CONFIG` dict (`canvas_w`, `canvas_h`, `n_store`, `n_features_extract`, `scale_factor`, `n_levels`, `fast_threshold`, `edge_threshold`, `patch_size`) and write it into `meta` as JSON.
4. Print at the end: row count, total file size in MB, MB per 1,000 cards, and cards without features.
**Done when:** it runs with `--limit 200`, prints the size line, and a re-run is deterministic (same bytes for the same card). Then run it on everything and report the **file size**.
**Size check:** if the full file is over **70 MB**, lower `n_store` (try 64 then 48), re-run the JOB 1 numbers, and report the size/accuracy trade-off. Do not ship something over 70 MB without telling the owner.

## JOB 3 — Desktop calibration harness (Python)
Create `tools/calibrate_features.py`. It re-uses the SAME functions as the builder (import them; do not copy code) and simulates the full app pipeline on 500 random cards with perturbed photos (as in JOB 1):
1. Fingerprint top-K candidates (port the phash/dhash/hamming from `tools/build_card_catalog.py`'s `fingerprint_bytes` — import it — and compare against DB values from the catalog file). Report **recall@K** for K = 10, 20, 30, 40 (is the true card inside the top K?).
2. Feature verification on the top-K: report, for the best and second-best *different* card, inlier counts.
3. Sweep `kMinInliers`, `kInlierRatio`, `kInlierMargin` (see JOB 6) and print a table with: `wrong_high`, `correct_high`, `ambiguous` (top two inside the tie rule), `low`.
4. A **same-artwork reprint group**: 50 pairs with identical/near-identical art. Expect `ambiguous` (not a confident wrong card).
5. Print the chosen values at the end in a form you can paste into `scanner_config.dart`.
**Done when:** table printed. **Targets (on the perturbed set):** recall@30 ≥ 97%, `wrong_high` = **0**, `correct_high` ≥ 85% of non-reprint cards. If recall@K is the bottleneck, raise K (max 60) before touching other thresholds; if still short, report it.

## JOB 4 — Dart: load features + match (pure logic, testable)
Create `lib/scanner/feature_matcher.dart` and `lib/scanner/feature_store.dart`:
1. `FeatureStore`: opens `card_features.db` (same install/copy/version pattern as the catalog DB), reads `meta` and verifies it equals the Dart `ScannerConfig` feature settings (mismatch → log once and **disable** the feature path). `Future<Map<String, CardFeatures>> loadFor(List<String> ids)` with ONE `WHERE card_id IN (...)` query; `CardFeatures { int n; Uint8List kp; Uint8List desc; }`. Returns an empty map if the file is missing.
2. `FeatureMatcher.queryFromRectified(cv.Mat rectifiedBgr320)` → extract ORB (up to 500) once per scan; keep the descriptors Mat + keypoint list; **dispose all native objects** (no leaks).
3. `int inliers(Query q, CardFeatures ref)` → knnMatch(k=2) + ratio test + `estimateAffinePartial2D` RANSAC → inlier count (0 if fewer than 4 good matches). Dequantize reference positions back to canvas pixels.
4. `List<FeatureScore> rank(Query q, Map<String, CardFeatures> refs)` → sorted by inliers desc.
5. Parameters (`kFeatRatio`, `kRansacPx`, `kFeatCanvasW`, `kFeatStoreN`, `kFeatExtractN`, …) go into `scanner_config.dart` with the JOB 3 numbers in the comments.
**Done when:** unit tests pass, including: a golden test with 3 stored `(photo.png, reference blob, expected_inliers)` triples produced by the **Python** tool (`tools/make_feature_goldens.py` → `test/fixtures/feature_goldens.json` + small PNGs). The Dart inlier count must be within **±20%** of Python's for each triple (OpenCV versions differ slightly; if it is far off, the settings differ: find out why before continuing). Also a test that Python and Dart config values are equal (read `meta`).

## JOB 5 — Integrate into the scan pipeline
In `_recognizeStill` / `CardRecognizer`:
1. After the existing warp to 252 px (fingerprints), also warp the **same quad** from the full-res still to `kFeatCanvasW` for features. Dispose all Mats.
2. Get the fingerprint top-K (`kFeatK`, from JOB 3; start 30). Load their features. Rank by inliers.
3. Decide with these rules (constants in config; I1 = best inliers, I2 = best inliers among a *different* card):
   - **high, no OCR needed**: `I1 >= kMinInliers` AND `I1 >= kInlierRatio * I2` AND `I1 - I2 >= kInlierMargin`.
   - **tie (same-art reprints)**: `I1 >= kMinInliers` but not clearly separated. Take every card with inliers ≥ `kTieFrac * I1`. Run OCR **now** (only in this case) and resolve against ONLY those candidates: if the OCR number (and total/set when read) equals exactly ONE tied card → **high**. Otherwise → **low** with the tied cards at the top of the list.
   - **fallback**: `I1 < kMinInliers`, features missing, or the feature path disabled → use the existing recognition path unchanged (OCR + fingerprints).
4. Because OCR is no longer needed on the high path, **skip OCR entirely** in that case (this makes the scan faster). OCR for the tie case must use a high-resolution warp (≥ 600 px wide) of the bottom strip, not the 252 px one, and no 2× blur-upscale.
5. Never return a single `best` card unless the result is `high`. Below that, `best == null` and the list (max 5, de-duplicated by id) is shown. Update `_showResultSheet` so the list shows image, name, set and number per row and tapping a row opens `AddCardScreen(initialCard: card)`.
6. Add a debug-only log line per scan: top-3 candidates with inliers, I1/I2, which rule fired, timings (`warp`, `orb`, `match`, `ocr`, `total`).
**Done when:** unit tests of the decision rules (pure Dart, table-driven) pass for: clear winner → high, no OCR; tie with OCR resolving one → high; tie with no OCR number → low with tied cards first; `I1` too small → fallback path; features file missing → fallback path, no exception.

## JOB 6 — Re-check on the real data and make it fast
1. Extend `test/scanner_recognition_calibration_test.dart` (or add a sibling test) to run the Dart pipeline over 200 perturbed renders of real reference images (skip with a clear message if `tools/out/card_images/` is absent). Print `wrong_high`, `correct_high`, `ambiguous`, `low`, p50/p95 of `orb + match` ms.
2. **Goal: `wrong_high == 0`.** If not, raise `kMinInliers` / `kInlierMargin` (config, with the measured numbers in the comment).
3. **Goal: feature step ≤ ~250 ms p95** on the dev machine; the owner's phone will be slower. If too slow, lower `kFeatK` (but re-check recall) or `kFeatExtractN` (500 → 350). Do not lower accuracy checks to gain speed.
4. If the owner has a test phone connected, measure the debug timing line on 10 real scans and report it; otherwise state clearly that it was not measured on a device.
**Done when:** numbers printed, `flutter test` passes, `flutter analyze` is clean.

## JOB 7 — Packaging and README
1. `pubspec.yaml`: bundle `assets/database/card_features.db` only if the file exists; document how to build it (`python3 tools/build_card_features.py ...`) and that the app works without it.
2. Add `card_features.version` (like the catalog) so a changed file is re-copied on update.
3. README "Scanner" section: the new flow (fingerprint top-K → ORB verify → OCR only for ties), the feature file size and how it is built, the measured numbers, and the fallback behavior.
**Done when:** a release build (`flutter build apk --release`, or `./build.sh` if present) succeeds **with** the features file and **without** it; report APK size both ways.

---

## Final report (required)
Reply with: the JOB 0 summary answers (images present? cv2 version? opencv_dart version), the JOB 1 table and go/no-go, the JOB 2 file size and keypoints per card, the JOB 3 table (recall@K and wrong_high/correct_high/ambiguous/low), the JOB 4 golden-test deltas Python vs Dart, JOB 6 timings, APK size with/without the file, list of files changed, and anything unfinished or not verified on a real phone. Then give the owner a **manual checklist**: (1) scan 10 cards from different sets with the lights normal, count right answers shown directly, (2) scan 3 reprints with the same artwork, expect the right set or a short list, never a confident wrong one, (3) scan a shiny/foil card tilted under a lamp, (4) cover the number with a finger, expect the right card still found without OCR, (5) scan upside-down and sideways, (6) rename the features file and confirm the app still scans using the old method.

## Do NOT
- Download images or call the network during a scan.
- Show a single card as the answer unless the result is `high`.
- Lower thresholds to make more scans "succeed" without the JOB 3/JOB 6 numbers showing `wrong_high == 0`.
- Change `build_card_catalog.py`, the catalog schema, or the fingerprint algorithm.
- Put the features inside `card_catalog.db`.
- Add new OCR packages or extra OCR passes. OCR is only the tiebreak.
- Leak native OpenCV objects (every `Mat`, `KeyPoint` vector, matcher must be disposed).
- Ship a features file over 70 MB without reporting it.
- Commit anything.
