# TASK PROMPT: Cardex — match scanned cards by their ARTWORK, fix the wrong-card bug, add scan diagnostics

You are working in the Flutter project **Cardex** (repo root = folder with `pubspec.yaml`, Android only). Do the jobs **in order**. After every job run its "Done when" check. After every Dart change run `flutter analyze`. Do not refactor unrelated code. Do not commit anything.

This prompt **supersedes the approach in `prompt/bugs/scanner-image-match.md`** (whole-card ORB). Keep that file's good rules (offline, native objects disposed, thresholds in config, fallback never crashes) but follow THIS prompt where they differ. Do not delete that file.

## The problem
The scanner detects cards fast but returns a different card than the one scanned. The user wants matching to be driven by the **Pokémon illustration**, not by OCR of the name/number, and wants to be able to see in the logs what the scanner "saw" and why it chose a card.

## Root causes found (verified in the code and the catalog; do not re-derive, but do re-check each one in JOB 0)

**RC1 — The fingerprint is of the WHOLE card, so it mostly measures frame, layout and colour, not artwork.**
`lib/screens/scanner_screen.dart` `_recognizeStill` (~line 427) warps the full card with `CardRectifier.rectify(still, q)` (no shrink). `CardRecognizer._fingerprintOf` (`lib/scanner/card_recognizer.dart`) shrinks that whole card to 32×32 / 9×8 / 64×64. Name bar, HP, attack text box, borders, set symbol and foil all dominate the hash. Any two cards that share a frame colour and layout look nearly identical.

**RC2 — The pHash is degenerate (measured on `assets/database/card_catalog.db`, 22,888 fingerprinted cards).**
`Fingerprint._computePhash` (`lib/scanner/fingerprint.dart` ~line 103) and `fingerprint_bytes` in `tools/build_card_catalog.py` (~line 357) threshold the 8×8 low-frequency DCT block against its mean **including the huge DC term**. Result: **52 of the 64 pHash bits are almost constant** (p<0.1 or p>0.9 across the whole catalog; only the dHash bits are balanced). So the "128-bit" fingerprint is really ~12 informative pHash bits + 64 dHash bits of a whole-card thumbnail.

**RC3 — The distance thresholds cannot separate right from wrong (measured).**
Over a 2,000-card sample, the nearest *different* card has median Hamming distance **12** (p10=7, p90=20); the median card has **18 other cards within distance 16**. But `ScannerConfig.kFpTight = 16` and `kFpLoose = 24` accept anything that close (`scanner_config.dart` comments: correct top-1 is p50=8, p90=14, p99=18; wrong top-1 p50=12). So distance alone is not evidence of identity.

**RC4 — A wrong card can be shown as the answer ("medium" confidence).**
`ScanCombiner.combine` in `card_recognizer.dart`:
- ~line 115: fingerprint top-1 within `kFpLoose` (24) with no margin check → `medium` with `best` set. Given RC3, this is wrong a large share of the time.
- ~line 104: if OCR "agrees" → `medium` with `best = ocrBest` **regardless of how far the fingerprint distance is**. OCR therefore overrides the image.
`scanner_screen.dart` `_showResultSheet` shows `result.best` with an "Add to collection" default action for `medium`, so the user sees one confident-looking wrong card.

**RC5 — OCR is ranked ahead of the image and its "strong" test is too weak.**
- `CardRecognizer.recognize` (~line 274) builds `mergedOcr = [...OCR candidates, ...fingerprint models]`, so OCR candidates always come first; `ocrCandidates.first` is the one tested.
- `_ocrStrong` (~line 148-153) only checks `parsed.printedTotal != null`, **not that the total equals the candidate's set size**, and the number check ignores which set. When OCR returns nothing, `mergedOcr.first` is a *fingerprint* card and the same weak test is applied to it.
- `CardCandidateResolver.resolveOn` matches numbers with `local_id LIKE '%25'` (25, 125, 225…) and the name with `LIKE '%guess%'`; OCR misreads (glare, foil, fonts, `O/0`, `I/1`) therefore produce plausible-looking wrong candidates.
- `_ocrStrips` OCRs 252-px-wide strips upscaled 2× with `INTER_LINEAR` (blur, not detail).

**RC6 — Orientation is chosen by the weakest signal.**
`CardRecognizer.fingerprintRectified` picks 0° or 180° by whichever has the smaller *top-1 distance*. With RC2/RC3, the wrong orientation can win by chance. `_ocrStrips` does a separate 180° retry only when no number was found.

**RC7 — Still re-detection is not gated.**
`_recognizeStill` (~line 405-420) accepts any quad from `CardDetector.detectCard` on the full-res still and never checks `det.passesGates`. A table edge, sleeve or the wrong contour is warped and fingerprinted as if it were the card. Also `shrink` is 0, so background and card edge bleed into the hash.

**RC8 — The app has NO reference card images at scan time.**
`assets/images/` contains only `card_back.png` and a logo. Reference images live on the owner's computer in `tools/out/card_images/<safe id>.webp` (safe id = every char outside `[A-Za-z0-9._-]` replaced by `_`, see `safe_image_stem` in `tools/build_card_catalog.py`) and in the owner's R2 bucket. The app only stores images for cards the user OWNS (`OfflineImageStore`). The catalog table holds only hashes. **So the app cannot compare a photo's artwork against reference images unless we precompute artwork-region data at build time and ship it.** (The zip does not contain `tools/out/`; JOB 0 must check whether it exists on this machine.)

## Rules (do not break these)
1. **Everything stays offline at scan time.** No network. Do not download images during a scan. The existing "no images for unowned cards" rule stays.
2. **A wrong answer is worse than "not sure".** Show ONE card as the answer only when the artwork evidence is confident (defined in JOB 5). Otherwise `best == null` and show a list of up to 5 candidates with image, name, set and number per row; tapping a row opens `AddCardScreen(initialCard: card)`.
3. Do NOT change the existing catalog schema, the existing columns `phash`/`dhash`/`histogram`, the existing `Fingerprint` class behaviour, or its golden test (`test/fingerprint_test.dart`, `test/fixtures/fingerprint_goldens.json`). Fix RC2 by adding NEW art data, not by editing the old hash. The old fingerprint stays only as an optional coarse pre-filter/fallback.
4. New art data goes in a NEW separate file `assets/database/card_art.db` (+ `card_art.version`), installed exactly like `card_catalog.db` (read `lib/data/db/card_catalog_database.dart` and mirror it). **Bundling must be optional**: if the file is missing or a card has no art row, the scanner falls back to today's behaviour and never crashes.
5. Every threshold is a named constant in `lib/scanner/scanner_config.dart` (Python: one `ART_CONFIG` dict at the top of the tool) with a comment saying how it was measured. No magic numbers elsewhere.
6. **Python and Dart must compute the art crop and the art hash identically.** One written spec (JOB 1), one config per language, and a golden test that compares Dart output to Python output (JOB 4).
7. Never block the UI thread with long work; do not add work to the live preview loop (detector/state machine stay untouched).
8. Before using any `opencv_dart` API you have not used in this repo, read its source in `~/.pub-cache/hosted/pub.dev/opencv_dart-<version>/` and the existing use in `card_rectifier.dart`. Do not guess names or parameters. Dispose every `Mat`/`VecPoint`/matcher.
9. If a step is blocked after TWO honest attempts, STOP and report exactly what failed.
10. Capture-to-result must stay **under about 1.5 s**; the new art step must add **under ~150 ms**. OCR must no longer be on the critical path (JOB 5).
11. Do not add new OCR packages or extra OCR passes. OCR is only a tiebreak between candidates the artwork already selected.

## Decisions already made (follow them, do not ask)
- **Art region** = the illustration window inside the card, cropped from the *rectified* card. Define it as fractions of the rectified card (`x0,y0,x1,y1`), per **layout class**, and keep a small inset so frame pixels never enter the crop. Start values to VERIFY in JOB 1 on at least 20 sample images per class (these are starting guesses, not facts): standard modern (SV/SWSH/SM/XY) ≈ x 0.07–0.93, y 0.11–0.50; vintage (Base–EX era) ≈ x 0.09–0.91, y 0.10–0.50. **Full-art / illustration-rare / special-art / VMAX-style cards** have artwork behind the text: for those use the whole card minus the top 8% and bottom 8%. Layout class must be derivable at build time from catalog data (rarity / era / set) — read the `cards`/`expansions` columns and write down the rule you chose. If you cannot classify a card, use `standard`.
- **Art descriptor (two parts, both from the art crop only):**
  (a) a **perceptual hash of the art crop** that does not have the RC2 bug: resize the grayscale crop to 32×32 (INTER_AREA), DCT, take the 8×8 low-frequency block, **exclude the DC term** and threshold against the **median**; plus a 64-bit dHash of a 9×8 crop; plus a **colour layout**: the crop resized to 4×4 in HSV or Lab, stored as 48 bytes. Total ≈ 24 bytes per card.
  (b) a **compact keypoint set** (ORB, binary descriptors, top N=48 by response, positions quantized to 1 byte) from the art crop resized to a fixed canvas `kArtCanvasW × kArtCanvasH`, for geometric verification (RANSAC similarity transform; score = inlier count). Only candidates from step (a) are verified.
  If JOB 2's spike shows (b) is not needed to reach the targets, drop (b) and say so; do not ship unused complexity. If the owner prefers an embedding model, that is a separate task — do NOT add TFLite/ONNX models here.
- **Orientation**: choose by art evidence. Compute the art hash for 0° and 180° of the rectified card and keep the orientation whose best candidate has the **higher art similarity AND a clear gap (kOrientGap)**; if the gap is too small treat the scan as ambiguous. Sideways quads are already normalised by `CardRectifier._orderAndMaybeRotate`.
- **Colour space**: keep BGR→RGB handling consistent; compute the hash on luminance (grayscale) and the colour layout in Lab or HSV. Document the choice in the config comment. Reference images are decoded with PIL (RGB) in Python, the photo with `cv.imdecode` (BGR): convert explicitly.
- **Photo normalisation before hashing**: after cropping, apply CLAHE or a simple per-crop contrast normalisation (same in Python and Dart), and mask out near-saturated pixels (glare, ≥ 250) when computing the colour layout. Reference images get the same treatment.
- **Ranking uses art similarity only.** Name/number OCR never raises a card above one with better art similarity. OCR may only (1) break an exact tie between candidates with the same artwork (different set reprints), or (2) be used for the fallback path when the art file is missing.
- **Hard gate before recognition**: in `_recognizeStill`, if `det == null` OR `!det.passesGates`, return null (re-detect failure) instead of recognising a bad quad. Apply a small `shrink` (`kRectifyShrink`, measure it in JOB 3) when warping for the art path.

## JOB 0 — Read first, change nothing
Print a 12-line summary of: `lib/scanner/card_recognizer.dart`, `card_rectifier.dart`, `fingerprint.dart`, `fingerprint_index.dart`, `scanner_config.dart`, `lib/screens/scanner_screen.dart` (`_recognizeStill`, `_ocrStrips`, `_showResultSheet`), `lib/data/db/card_catalog_database.dart` (copy/open/version), `tools/build_card_catalog.py` (`fingerprint_bytes`, `safe_image_stem`, image paths), `test/scanner_recognition_calibration_test.dart`, `pubspec.yaml` assets.
Then re-verify RC1–RC8 in one line each (confirmed / not confirmed + file:line). Run these checks and print the numbers:
1. `ls tools/out/card_images | wc -l` (do reference images exist on this machine?).
2. `python3 -c "import cv2, numpy, PIL; print(cv2.__version__)"` and the `opencv_dart` version in the pub cache.
3. The pHash bit-balance check: for the 64 pHash bits in the catalog, how many have p<0.1 or p>0.9? (expect ~52).
4. The nearest-neighbour check on 2,000 random cards: median distance to the nearest different card, and the median count of other cards within distance 16 (expect 12 and ~18).
**If `tools/out/card_images/` is empty or missing, STOP after JOB 0** and tell the owner to run the catalog builder first; the art file cannot be built or calibrated without reference images.
**Done when:** the summary and the four numbers are printed.

## JOB 1 — Write the art-crop and art-hash spec, then a throwaway spike (Python)
1. Create `tools/art_spec.md` (short): layout classes and their crop boxes, canvas sizes, the exact hash steps (resize interpolation, DCT size, DC excluded, median threshold, dHash size, colour layout size/space, CLAHE settings, glare mask), byte layout of one DB row. This file is the single source of truth for Python and Dart.
2. Create `tools/art_spike.py` (not shipped). Using 200 random reference images, **save debug PNGs** of the art crop for 20 of them (one per ~class and era, including full-art and vintage) into `tools/out/art_debug/` and look at them: confirm no frame, no text box, no set symbol sits inside the crop. Adjust the crop boxes until clean and write the final values into `art_spec.md`.
3. Build perturbed "photo" versions (perspective ±6% corner shift, rotation ±5°, scale 0.9–1.0, brightness ×0.7–1.3, blur σ 0–1.5, white glare blob 2–5% of the card, diagonal low-contrast rainbow overlay for holo, JPEG q 60–90, plus a 1.5%-wide background bleed at the card edge). Re-warp to the rectified card as the app does.
4. For each perturbed photo compute the art descriptor and compare to (a) the true card, (b) 200 random other cards, (c) the nearest **same-artwork reprint** (descriptor distance very small but ids differ).
5. Print distance/score distributions (p5/p50/p95) for true vs wrong, and **recall@1 / recall@5 / recall@30** over all 22,888 cards (brute force is fine in Python). Also print the same table for the OLD whole-card fingerprint as the baseline.
**Done when:** the table is printed and `art_spec.md` is final. **Go/no-go:** go if true-card p95 distance is clearly below wrong-card p5 distance (report the gap) and art recall@5 ≥ 97%. If not: try (i) a larger hash (48×48 DCT, 12×12 block), (ii) adding the keypoint stage, (iii) a different crop box — one attempt each, report results, then continue with the best.

## JOB 2 — Build the art file (Python)
Create `tools/build_card_art.py` (do NOT modify `build_card_catalog.py`):
1. Args: `--catalog assets/database/card_catalog.db`, `--images-dir tools/out/card_images`, `--output assets/database/card_art.db`, `--workers 4`, `--limit 0`.
2. For every non-placeholder card: load `<safe id>.webp` (PIL → RGB), classify layout, rectify to the canvas, crop the art box, compute the descriptor exactly as in `art_spec.md`, write one row. Skip cards with unreadable images or too few keypoints and list them (and missing images) in `tools/out/art_report.txt`.
3. SQLite schema: `art(card_id TEXT PRIMARY KEY, layout INTEGER, phash BLOB, dhash BLOB, color BLOB, kp BLOB, desc BLOB)` and `meta(key TEXT, value TEXT)` holding `ART_CONFIG` as JSON plus a version. Also write `assets/database/card_art.version`.
4. Print: row count, file size in MB, MB per 1,000 cards, number of cards without art data.
**Done when:** it runs with `--limit 200`, a re-run is byte-deterministic for the same card, then it runs on everything and reports the file size. **If the full file is over 40 MB**, lower the keypoint count (48 → 32) and re-run the JOB 1 numbers; report the trade-off.

## JOB 3 — Calibration harness (Python)
Create `tools/calibrate_art.py`, importing (not copying) the builder's functions, simulating the full app pipeline on 500 random cards with perturbed photos:
1. Report art **recall@K** for K = 1, 5, 10, 30.
2. For top-1 vs best *different* card report similarity and margin. Sweep `kArtMinSimilarity`, `kArtMargin`, `kOrientGap`, `kRectifyShrink` and print a table: `wrong_high`, `correct_high`, `ambiguous` (same-art reprints), `low`.
3. 50 same-artwork reprint pairs: expect `ambiguous`, never a confident wrong card.
4. Print the chosen values in a form pasteable into `scanner_config.dart`.
**Targets on the perturbed set:** `wrong_high` = **0**; `correct_high` ≥ 85% of non-reprint cards; recall@5 ≥ 97%. If recall is the bottleneck, change the descriptor (JOB 1 options) before touching thresholds. **Never lower thresholds to make more scans succeed.**

## JOB 4 — Dart: art crop, art descriptor, art index (pure logic, testable)
Create:
- `lib/scanner/art_cropper.dart`: `cv.Mat cropArt(cv.Mat rectifiedBgr, ArtLayout layout)` using the boxes from the config. Disposes intermediates.
- `lib/scanner/art_descriptor.dart`: computes the same descriptor as `art_spec.md` from the crop (pHash w/o DC + median, dHash, colour layout, optional ORB), plus similarity functions. Do not reuse the old `Fingerprint` class for this.
- `lib/scanner/art_index.dart`: loads `card_art.db` into typed arrays (like `FingerprintIndex`), `topK(descriptor, k)` returning `(cardId, similarity, hashDist, colorDist)` sorted best first, and `verify(...)` for the keypoint stage if kept. Missing file → empty index, `isAvailable == false`, no exception. Verifies `meta` equals the Dart config; mismatch → log once and disable.
**Done when:** unit tests pass, including a **golden test**: 3 reference images + 3 perturbed photos produced by the Python tool (`tools/make_art_goldens.py` → `test/fixtures/art_goldens.json` + small PNGs); Dart crop box, pHash, dHash and colour layout must match Python **bit-for-bit for hashes** and within ±2 per byte for colour layout (OpenCV versions can differ slightly; if worse, the settings differ — find out why before continuing). Also a test that Python and Dart config values are equal. The old `test/fingerprint_test.dart` golden must still pass unchanged.

## JOB 5 — Integrate: artwork decides, OCR only breaks ties
In `lib/screens/scanner_screen.dart` `_recognizeStill` and `lib/scanner/card_recognizer.dart`:
1. **Gate the still** (RC7): return null unless `det != null && det.passesGates`. Warp with `kRectifyShrink` for the art path. Keep the existing 252-px warp for the old fingerprint fallback.
2. **Run art recognition BEFORE OCR.** Crop art → descriptor for 0° and 180° → `ArtIndex.topK` for each → pick the orientation by art evidence (rule above). OCR must NOT run on the high-confidence path.
3. Define, with I1 = best art similarity, I2 = best similarity among a *different* card:
   - **high (no OCR)**: `I1 >= kArtMinSimilarity` AND `I1 - I2 >= kArtMargin` (and, if the keypoint stage exists, inliers ≥ `kArtMinInliers`).
   - **tie (same-art reprints)**: `I1 >= kArtMinSimilarity` but not clearly separated. Take every card with similarity ≥ `I1 - kArtTieBand`. Only now run OCR (high-res strip: warp the bottom strip at ≥ 600 px wide, no 2× blur upscale) and accept ONE card only if the OCR number (and printed total when read, which must EQUAL that card's set total) matches exactly ONE tied card; otherwise result is **low** with the tied cards first.
   - **fallback**: `I1 < kArtMinSimilarity`, art file missing/disabled → current behaviour, **but** with the RC4/RC5 fixes below.
4. **Fix the combiner for the fallback path** in `ScanCombiner.combine`: (a) remove the "fingerprint top-1 within kFpLoose → medium with best" branch; (b) the OCR-only `medium` branch must not return `best` unless the OCR card is also in the fingerprint/art top-K; (c) `_ocrStrong` must require `parsed.printedTotal == candidate's set printed total` (read the expansions table column `card_count_official`) and exact number equality; (d) build the merged list as art/fingerprint candidates FIRST, OCR candidates after; (e) `medium` may show a short list but never a single pre-selected "Add to collection" card.
5. `ScanResult` gets a single `best` only when confidence is `high`. Update `_showResultSheet`: `best == null` → list of ≤ 5 cards (image, name, set, number per row), de-duplicated by id, tap → `AddCardScreen(initialCard: card)`. Keep "Scan again".
6. Keep the old `FingerprintIndex` for the live preview re-arm logic in `scan_controller.dart` (untouched).
**Done when:** table-driven pure-Dart tests pass for: clear art winner → high, OCR not called; tie + OCR resolves exactly one → high; tie + no OCR number → low with tied cards first; OCR number matches but total differs → not accepted; art file missing → fallback path, no exception, no single wrong `best`; `passesGates == false` → null.

## JOB 6 — Diagnostic logging (debug builds only)
Add `lib/scanner/scan_diagnostics.dart` and call it from `_recognizeStill`. Use `kDebugMode` and a runtime toggle (reuse `_showDebug` / long-press on the title in `scanner_screen.dart`) so release builds pay nothing. For every scan write to `getTemporaryDirectory()/scan_debug/<timestamp>/` and print one summary block with the `[CardexScan]` prefix:
1. **Images:** `still.jpg` (downscaled to ≤ 1280 px), `rectified.png`, `art_crop.png` (exact pixels fed to the hash, after normalisation), and `art_crop_180.png`. Print the folder path.
2. **Quad and gates:** detector quad in still pixels, `passesGates`, area fraction, `kRectifyShrink`, chosen layout class, chosen orientation and the 0° vs 180° best similarities.
3. **Descriptor:** the art pHash and dHash as hex, the 48-byte colour layout as hex, keypoint count; for comparison also the OLD whole-card fingerprint hex.
4. **Top candidates:** top 10 rows: rank, card id, name, set, number, art similarity, pHash distance, dHash distance, colour distance, keypoint inliers (if used), old-fingerprint distance. Also the true-vs-wrong margin I1 − I2.
5. **Decision:** which rule fired (`high` / `tie` / `fallback` / `gate-fail`), thresholds used, whether OCR ran, OCR text and parsed result if it ran, final `best` id or "list".
6. **Timings:** `detect`, `warp`, `art`, `index`, `verify`, `ocr`, `total` in ms.
7. A `result.json` in the same folder with all of the above, so a bad scan can be attached and re-run offline. Keep only the last 20 scan folders (delete older ones).
Also add a debug-only dev test or script `tools/replay_scan.dart` (or a test) that takes a `scan_debug/<ts>/rectified.png` and re-runs the art pipeline so you can reproduce a wrong match without the phone.
**Done when:** a debug scan on a connected device or a replay run produces the folder and the printed block; a release build produces no folder and no extra logging.

## JOB 7 — Re-check on real data, make it fast
1. Extend `test/scanner_recognition_calibration_test.dart` (or add a sibling test): 200 perturbed renders of real reference images through the Dart pipeline; print `wrong_high`, `correct_high`, `ambiguous`, `low`, p50/p95 of the art step in ms. Skip with a clear message if `tools/out/card_images/` is absent.
2. Goal: `wrong_high == 0`. If not, raise `kArtMinSimilarity` / `kArtMargin` with the measured numbers in the comment — do not remove the tests.
3. Goal: art step ≤ ~150 ms p95 on the dev machine (the phone will be slower). If too slow: fewer keypoints, then smaller canvas. Do not trade away the accuracy checks.
4. State clearly whether timings were measured on a real phone.
**Done when:** numbers printed, `flutter test` passes, `flutter analyze` is clean.

## JOB 8 — Packaging and README
1. `pubspec.yaml`: bundle `assets/database/card_art.db` and `card_art.version` only if the files exist; the app must build and run without them.
2. README "Scanner" section: new flow (gate → art crop → art match → OCR only for ties), how to build the art file (`python3 tools/build_card_art.py ...`), file size, measured numbers, fallback behaviour, and how to read the `scan_debug` folder.
3. A release build (`./build.sh` if present, else `flutter build apk --release`) succeeds **with** and **without** the art file; report APK size both ways.

## Final report (required)
Reply with: JOB 0 confirmations of RC1–RC8 and the four measured numbers; JOB 1 table (art vs old fingerprint, recall@1/5/30) and go/no-go; JOB 2 file size; JOB 3 table (`wrong_high`/`correct_high`/`ambiguous`/`low`); JOB 4 golden deltas Python vs Dart; JOB 7 timings; APK size with/without; **list of every file added or modified with one line each**; anything unfinished or not verified on a real phone. Then a manual checklist for the owner: (1) scan 10 cards from different sets under normal light, count correct direct answers; (2) scan 3 same-art reprints, expect the right set or a short list, never a confident wrong card; (3) scan a shiny/foil card tilted under a lamp; (4) cover the collector number with a finger, the right card must still be found; (5) scan upside-down and sideways; (6) scan a full-art / illustration-rare card; (7) remove `card_art.db` and confirm the app still scans with the old method and never shows a single wrong pre-selected card; (8) open the latest `scan_debug` folder and check `art_crop.png` contains only the illustration.

## Do NOT
- Download images or call the network during a scan.
- Show a single card as the answer unless the result is `high`.
- Edit `Fingerprint`, the catalog schema, `build_card_catalog.py`, or the old golden test.
- Let OCR override or outrank artwork similarity.
- Lower thresholds to make more scans "succeed" without JOB 3/JOB 7 showing `wrong_high == 0`.
- Add TFLite/ONNX/embedding models in this task.
- Leak native OpenCV objects.
- Leave diagnostics running in release builds.
- Commit anything.



after this is done, move this file to cardex/prompt/done/