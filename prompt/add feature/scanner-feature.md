# TASK PROMPT: Cardex — live card scanner (auto-detect, auto-crop, auto-capture, accurate, fast)

You are working in the Flutter project **Cardex** (repo root = folder with `pubspec.yaml`, Android only, no `ios/` folder). The app is a Pokémon TCG binder. Do the jobs **in order**. After every job run its "Done when" check. After every Dart change run `flutter analyze`. Do not refactor unrelated code. Do not commit anything.

## What we are building
A scanner screen. The user holds a physical card in front of the camera. The app:
1. finds the card in the live preview, 2. **auto-crops** it (perspective-correct, so no zooming or aligning is needed), 3. **auto-captures only when the card is clearly visible** (sharp, stable, fully in frame, well lit, no heavy glare), 4. recognizes it **offline**, accurately and fast, 5. shows the result, and 6. **does NOT scan again until the user switches the card.**

## Facts about this project (verified, do not re-derive)
- No scanner/camera/OCR code or packages exist yet. `pubspec.yaml` has `sqflite`, `sqlite3`, `path_provider`, Cupertino UI. The app uses Cupertino widgets and `AppTheme`.
- The catalog DB `assets/database/card_catalog.db` (opened through `lib/data/db/card_catalog_database.dart`, queried via `lib/data/db/card_catalog_matcher.dart`) has table `cards(id, name, name_key, set_name, local_id, local_id_key, rarity, variants, image_url, expansion_id, phash, dhash, histogram, image_source, ...)` and `expansions(id, name, set_code, card_count_official, ...)`.
- Fingerprints are TEXT, computed in `tools/build_card_catalog.py` (function `fingerprint` / `fingerprint_bytes`) from the **whole card image**:
  - **phash**: 64 chars of `0`/`1`. Gray (PIL `convert("L")`) resized to 32×32 → 2-D DCT-II (`basis @ small @ basis.T`, `basis[k][x]=cos(pi*(2x+1)*k/(2*32))`, no normalization) → top-left 8×8 block → bit = `value > mean_of_those_64_values` (the mean INCLUDES the DC term) → flattened row-major.
  - **dhash**: 64 chars. Gray resized to **9 wide × 8 tall** → bit = `pixel[r][c] > pixel[r][c+1]` for c in 0..7, row-major.
  - **histogram**: 128 hex chars = 64 bytes. RGB resized to 64×64 → `q = rgb // 64` per channel → bin = `r*16 + g*4 + b` → count bins → each byte = `round(count * 255 / max_count)`.
  - **READ the Python function yourself and match it exactly.** If this description and the Python disagree, the Python wins and you tell me.
- `local_id_key` strips non-digits (`SV110` → `110`), so keys COLLIDE across sets and promo prefixes. Never treat `local_id_key` alone as a unique card identity.
- Cards with no artwork (about 1,000 placeholders) have NULL fingerprints; OCR-only matching must still work for them.
- The Collection screen adds cards via `AddCardScreen(initialCard: ...)`. Reuse that flow; do not write a new add-card flow.

## Rules (do not break these)
1. **Everything runs offline.** No network calls for recognition.
2. **Accuracy beats auto-accept.** A wrong card is worse than "not sure". Below the confidence threshold, show the top-5 list instead of picking one.
3. **No magic thresholds.** Every threshold lives in ONE file `lib/scanner/scanner_config.dart` as a named constant with a comment saying how it was measured. The starting values below are guesses; you MUST calibrate them (JOBs 7–8) and record the measured numbers in comments.
4. **Never block the UI thread.** Heavy image work runs in a long-lived worker isolate. Drop camera frames while the worker is busy (never queue them).
5. Only analyze the **Y (luma) plane** of the camera stream for live detection. Respect `bytesPerRow` (row stride ≠ width).
6. The scan state machine (JOB 5) must be **pure Dart with no camera/opencv imports** so it can be unit-tested.
7. Before using ANY new package API, read its README / changelog / source in the pub cache (`~/.pub-cache/hosted/pub.dev/<pkg>-<version>/`). Do not guess method names or parameter lists.
8. Do not change the catalog DB, `tools/build_card_catalog.py` fingerprint logic, or existing column names. You may ADD a read-only helper to the matcher.
9. If a step is blocked after TWO honest fix attempts, STOP and report exactly what failed. Do not silently switch approach.

## Decisions already made (follow them)
- Packages: `camera` (official), `google_mlkit_text_recognition` (Latin script), `opencv_dart` (native OpenCV for contours/warp/Laplacian). Pin the versions you install.
- Live detection: camera stream at about 720p, analyzed on a downscaled Y plane (~320 px wide), every 2nd–3rd frame.
- Capture: when the gates pass, stop the stream, call `takePicture()` for a **full-resolution still**, re-detect the card on the still, warp it, recognize from that. (Preview-resolution text is too small to OCR the collector number.)
- Recognition = fingerprints (phash+dhash+histogram) against ALL fingerprinted cards, combined with OCR of the collector number / printed set total / name from the rectified still.

---

## JOB 0 — Read first, change nothing
Print a 12-line summary of: `lib/data/db/card_catalog_database.dart` (how to get the `Database`), `card_catalog_matcher.dart` (public methods, especially `cardById` and the structured/number search), `lib/core/text_normalizer.dart`, `lib/models/card_model.dart` (`CardModel`, `ExpansionModel`), `lib/screens/add_card_screen.dart` (`initialCard`), `lib/screens/collection_screen.dart` (`_openAddCard` and where its buttons are), `lib/widgets/card_face.dart`, `test/catalog_fixture.dart` (how tests get a catalog), `android/app/src/main/AndroidManifest.xml`, and the Python `fingerprint_bytes`.
**Done when:** the summary is printed.

## JOB 1 — Dependencies and a build that works BEFORE any scanner code
1. Add `camera`, `google_mlkit_text_recognition`, `opencv_dart`. Add `<uses-permission android:name="android.permission.CAMERA"/>` and `<uses-feature android:name="android.hardware.camera" android:required="false"/>` to the manifest. If a package needs a higher `minSdk`, set it in `android/app/build.gradle*` and say so.
2. Write a throwaway `lib/scanner/_smoke.dart` that imports all three and creates a tiny OpenCV `Mat` (e.g. 10×10 zeros) and calls one trivial function. Call it from a temporary debug button or `main`.
3. Run `flutter build apk --debug`. Fix errors (max 2 attempts per error, rule 9).
4. Run the Mat smoke test on a real device or emulator if one is available; otherwise say clearly you could not.
5. Delete the smoke file and temporary button.
**Done when:** `flutter build apk --debug` succeeds with all three packages; report APK size before/after.

## JOB 2 — Exact fingerprint port (`lib/scanner/fingerprint.dart`, pure Dart)
1. Implement: `Fingerprint {BigInt-free packed phash, dhash as two 32-bit ints each, Uint8List histogram64}`.
   - `fromArrays({rgb64x64 (Uint8List, 64*64*3, RGB order), gray32 (Uint8List 32*32), gray9x8 (Uint8List 9*8)})` computes the three fingerprints per the exact algorithm above. The caller does the resizing; this function only hashes.
   - `parse(String phash, String dhash, String histHex)` for DB values.
   - `hamming(a, b)` using popcount on the packed ints (do NOT compare strings).
   - `histogramDistance(a, b)` = L1 distance / (64*255), range 0..1.
   - Never use Dart `int` operations that break on sign: pack bits into four unsigned 32-bit halves.
2. Golden test: write `tools/make_fingerprint_goldens.py` that takes 20 images from `tools/out/card_images/` (if the folder is missing, use 20 PNGs you generate with PIL), produces for each the 3 exact input arrays exactly as PIL would resize them, plus the expected phash/dhash/histogram strings by calling the SAME code as the build script (import `fingerprint_bytes` from `build_card_catalog.py`; do not copy the algorithm). Write `test/fixtures/fingerprint_goldens.json`. The Dart test feeds the stored arrays and asserts the output strings are **identical**.
3. Unit tests for `hamming` (known values incl. all-ones, high-bit set, equal inputs = 0) and `histogramDistance`.
**Done when:** golden test passes with 20/20 exact matches; `flutter test` passes.

## JOB 3 — In-memory fingerprint index (`lib/scanner/fingerprint_index.dart`)
1. `FingerprintIndex.load(Database db)`: select `id, expansion_id, name_key, local_id, local_id_key, phash, dhash, histogram FROM cards WHERE phash IS NOT NULL AND dhash IS NOT NULL AND histogram IS NOT NULL`. Store in typed arrays (packed hashes in `Uint32List`, histograms in one `Uint8List`), ids in a `List<String>`. Load lazily when the scanner opens, off the UI thread where possible.
2. `topK(Fingerprint q, {int k = 10})` → list of `(index, score)` sorted ascending. `score = hammingP + hammingD` (0..128), tie-break by `histogramDistance`. Must NOT allocate per card.
3. Test with the catalog fixture: for 200 random cards, querying with the card's own DB fingerprint returns itself top-1 with score 0. Also print the **measured time of one `topK` over the full real catalog** (load `assets/database/card_catalog.db` in a test or script). Target < 20 ms; if worse, optimize before continuing.
**Done when:** tests pass and the timing is printed.

## JOB 4 — OCR text parsing and candidate lookup (pure Dart, testable)
Create `lib/scanner/card_text_parser.dart`:
1. Input: raw OCR text of the BOTTOM strip and of the TOP strip (strings). Output `ParsedCardText {String? number, String? printedTotal, String? setCode, String? nameGuess}`.
2. Collector number patterns to support (write unit tests for ALL of these, at least 20 cases including OCR mistakes like `O`↔`0`, `l`/`I`↔`1`, stray spaces, and text on multiple lines):
   `025/165`, `25 / 165`, `151/165 ★`, `SV110/SV122`, `TG05/TG30`, `GG12/GG70`, `H12/H32`, `SWSH123`, `SVP 045`, `001/078`.
   Modern cards also print a set code near the number (e.g. `SVI`, `PAF`); extract 2–4 uppercase letters near it as `setCode` when present.
3. `nameGuess` = the longest letters-only line in the top strip, normalized with the existing text normalizer. Strip stage words like BASIC, STAGE 1, STAGE 2, and HP numbers.
4. Candidate lookup (`CardCandidateResolver`): given `ParsedCardText`, return cards from the catalog:
   - by number (digits compared on `local_id`, and `local_id_key` ONLY as a weak match) restricted to expansions whose `card_count_official` equals `printedTotal` when given, and/or `set_code` equals `setCode` when given;
   - if a name guess exists, keep candidates whose `name_key` equals or is within Levenshtein distance 2 of it (use the existing `levenshtein`).
   Reuse the matcher's existing queries where possible. Cap the result at 25 cards.
**Done when:** parser tests pass; resolver test works against the fixture catalog.

## JOB 5 — Scan state machine (`lib/scanner/scan_controller.dart`, pure Dart)
Define events: `FrameAnalyzed(CardObservation? obs)` where `CardObservation` has `quad` (4 normalized corners), `passesGates` (bool) plus the individual gate booleans, `previewFingerprint` (phash+dhash from the live frame, nullable); `CaptureDone`, `RecognitionDone(ScanResult)`, `ResultDismissed`, `ScanAgainRequested`.
States and rules:
1. **Searching**: no stable card. Move to **Locking** when a frame passes all gates.
2. **Locking**: need `kStableFrames` (start: 5) consecutive analyzed frames that pass ALL gates AND whose corners moved ≤ `kMaxCornerJitter` (start: 1.2% of frame diagonal) between consecutive frames. Any failed gate or jump resets the counter. Expose `progress` 0..1 for the UI ring.
3. **Capturing** → emit command `capture` exactly once → **Recognizing** (ignore all frames).
4. **ShowingResult**: scanning is PAUSED. Frames are ignored.
5. **WaitingForNewCard** (entered after the user dismisses the result, or taps "Scan next"): re-arm ONLY when one of these happens:
   (a) the card has been absent (no valid quad) for `kAbsentFramesToRearm` consecutive analyzed frames (start: 6), OR
   (b) a stable card is visible whose preview fingerprint differs from the last accepted card by at least `kNewCardHashDistance` (start: 24 of 128; calibrate in JOB 8).
   A card that merely stays in view must NEVER trigger another capture.
6. A **low-confidence** result goes to ShowingResult too, but "Scan again" on that sheet re-arms immediately (the user is retrying the same card).
7. If the still-photo re-check fails (no quad or too blurry on the still), silently go back to Searching (max 2 retries, then show a hint "Hold the card steady").
**Done when:** unit tests with fake frames prove ALL of these: (1) a stable card triggers exactly one capture; (2) the same card staying in view after a result never triggers another capture; (3) removing the card for 6 frames re-arms; (4) a different card placed directly (large hash distance) re-arms without a gap; (5) blurry/unstable/edge-cut frames never reach capture; (6) a jittering card resets the counter; (7) "Scan again" on a low-confidence result re-arms immediately.

## JOB 6 — Card detection and rectification with OpenCV (`lib/scanner/card_detector.dart`, `card_rectifier.dart`)
1. `detectCard(Uint8List yPlane, int width, int height, int rowStride)` → `CardObservation`-ready data (or null). Algorithm (adjust only if measured results say so):
   Gaussian blur → Canny (use adaptive thresholds from the median) → dilate → `findContours` (external) → for contours with area ≥ `kMinCardAreaFrac` (25%) of the frame: `approxPolyDP` with epsilon 2–3% of perimeter → keep convex 4-point polygons. Reject by: interior angles outside 78–102°; opposite side ratios outside 0.8–1.25; long/short side ratio outside 1.30–1.50 (the card is 63×88 mm = 1.397; allow perspective). Choose the candidate with the best (area × rectangularity) score. Order corners TL,TR,BR,BL.
   If no contour qualifies, try a second pass with a different threshold approach (e.g. adaptive threshold) before giving up. Keep total cost per analyzed frame small (target < 30 ms on a mid-range phone; measure).
2. Quality gates (all computed on the warped card, normalized to 252×352 so values don't depend on distance): **sharpness** (variance of the Laplacian), **exposure** (mean luma in a range), **glare** (fraction of pixels ≥ 250), **size** (card area 25–85% of frame), **fully in frame** (all corners ≥ 3% from every frame edge), **tilt/shape** (the angle and ratio checks above). Return each gate separately so the UI and logs can say why a frame was rejected.
3. `rectify(Mat source, quad, {int outWidth})` → `warpPerspective` to a portrait card (width × width·1.397). If the quad is landscape (wider than tall), rotate 90°. Add an optional `shrink` (start 0.0–1.5%) because DB fingerprints are of full-card scans.
4. **Orientation:** the card may be upside-down. For fingerprinting compute BOTH the 0° and 180° versions and keep the one with the smaller best distance; for OCR try 0° first, and if no collector-number pattern is found, 180°.
5. Resizing for fingerprints must use OpenCV `INTER_AREA`; grayscale via `cvtColor` (BGR→GRAY uses the same 0.299/0.587/0.114 weights as PIL).
6. Tests: generate synthetic scenes (a real card image from `tools/out/card_images/` warped with a random perspective onto a noisy background, plus a few decoys: a plain rectangle that is NOT card-shaped, a phone-like 16:9 rectangle). Assert the card quad is found with corner error < 2% of the frame, and decoys are rejected. If OpenCV cannot load under `flutter test`, put these as `integration_test` tests run with `flutter test integration_test -d <device>` and say so; do not skip them.
**Done when:** detection tests pass; you print mean and 95th-percentile detection time per frame.

## JOB 7 — Calibrate the clarity gates (measure, don't guess)
1. Add a hidden debug overlay on the scanner screen (long-press the title) that shows per-gate values live: sharpness, mean luma, glare %, area %, corner margin %, angles, jitter %, detect ms.
2. Using JOB 6's synthetic scenes (add blur sigma 0–4, brightness ±40%, glare blobs, edge-cut crops), measure the gate values for "should pass" vs "should fail" images and set the thresholds in `scanner_config.dart` so that: all deliberately blurred (σ ≥ 2), dark, glared, or edge-cut images FAIL, and ≥ 90% of clean images PASS. Write the measured numbers in the comments.
3. Add a one-paragraph "how to re-tune on a real phone" note to the README.
**Done when:** the table of measured pass/fail rates is printed and the config is filled with measured values.

## JOB 8 — Recognizer and calibration (`lib/scanner/card_recognizer.dart`)
Pipeline on the rectified full-resolution still (run in the worker isolate; OCR itself runs via the ML Kit plugin on a temp PNG/JPEG file or `InputImage.fromBytes` — read the plugin docs; ML Kit calls cannot run inside a background isolate unless the docs say so, so OCR may need to run on the main isolate while the rest stays in the worker):
1. Fingerprint the card (both orientations) → `FingerprintIndex.topK(k: 10)`.
2. OCR the bottom ~12% strip and the top ~14% strip (crop from the rectified card; upscale small crops ×2 if needed) → `CardTextParser` → `CardCandidateResolver`.
3. Combine into `ScanResult { Confidence high|medium|low, CardModel? best, List<CardModel> alternatives (≤5), ParsedCardText parsed, timings }` using these starting rules (calibrate the numbers):
   - **high**: a resolver candidate (number + printed total or set code, plus name match when a name was read) is also within `kFpLoose` of the card's fingerprint distance, OR the fingerprint top-1 is ≤ `kFpTight` with a margin ≥ `kFpMargin` over the best DIFFERENT card.
   - **medium**: only one of the two signals agrees; show the card but with a "Check" label.
   - **low**: otherwise; return the merged top-5, no best card.
   - Cards with NULL fingerprints can only reach **high** via OCR number + printed total + name agreement.
   Reprints (same art, different set) are separated by printed total / set code, never by fingerprint alone.
4. **Calibration harness** `test/scanner_calibration_test.dart` (or a Dart script under `tool/`): take 300 random fingerprinted cards, render each from `tools/out/card_images/` with perturbations (random perspective ±10°, rotation incl. 180°, blur σ 0–1.5, brightness ±25%, Gaussian noise, a 5% glare blob, crop jitter ±1.5%), run detection → rectification → fingerprint-only recognition, and print: top-1 accuracy, top-5 accuracy, and the distance distributions for correct vs incorrect top-1. Set `kFpTight`, `kFpLoose`, `kFpMargin`, `kNewCardHashDistance` so that the **wrong-accept rate on "high" is below 1%** on this set. Write the measured numbers into `scanner_config.dart` comments.
5. Performance target: capture-to-result ≤ 1.5 s on a mid-range phone. Log every stage in ms (detect, warp, fingerprint, topK, OCR, resolve).
**Done when:** the calibration table is printed in your report with top-1/top-5 numbers and the chosen thresholds.

## JOB 9 — Scanner screen (`lib/screens/scanner_screen.dart`) and entry point
1. Full-screen camera preview (portrait locked while open, restored on exit), Cupertino styling with `AppTheme`. Back/close button, torch toggle, and a hint line that reflects the CURRENT failing gate (e.g. "Hold steady", "Too dark", "Too much glare", "Move closer", "Fit the whole card").
2. Overlay: draw the detected quad over the preview. **Map corner coordinates carefully** between the camera's sensor orientation / the Y plane and the on-screen preview (rotation, mirroring, `BoxFit`). Verify on a device or with a unit test of the mapping function; this is a very common bug.
   Colors: searching = white outline; locking = yellow with a progress ring from the controller; captured = green flash + haptic.
3. Stream only the Y plane to the worker isolate via `TransferableTypedData`; skip frames while the worker is busy. Use `ResolutionPreset.high`, `ImageFormatGroup.yuv420`, auto focus and auto exposure; after the quad is stable, set the focus point to the card center once before capture.
4. On the `capture` command: `stopImageStream` → `takePicture` → run the still pipeline → show the **result bottom sheet**: the card image (existing `CardFace` / offline-aware widget), name, set, number, a confidence label, and buttons **Add to collection** (opens `AddCardScreen(initialCard: ...)`), **Not this one** (shows `alternatives`), and **Scan next**. For low confidence show the top-5 list and **Scan again**.
5. After the sheet closes, call the controller so it enters WaitingForNewCard (JOB 5), then restart the stream. Scanning must stay paused until the controller re-arms.
6. Lifecycle: stop the stream and dispose the controller on background and on exit; handle permission denied with a friendly screen and a button to open settings (plain text if you cannot open settings without another package).
7. Entry point: add ONE button to the Collection screen (read the file first; match its style and place it near the existing add-card control). Do not restructure that screen.
**Done when:** `flutter analyze` clean, `flutter test` passes, `flutter build apk --debug` works.

## JOB 10 — Real-device checklist, perf log, README
1. Add a debug-only overlay toggle for timings (detect ms/frame, capture→result ms).
2. README section "Scanner": what it does, how recognition works (fingerprints + OCR), how to re-tune thresholds, known limits (foil/holo glare, sleeved cards, very worn cards, cards with no artwork fall back to OCR only).
3. In your final report include this **manual checklist for the owner** (do not claim you ran it unless you actually ran it on a device):
   (a) hold a card at an angle on a dark desk → quad follows it; (b) move the card quickly → NO capture; (c) hold steady → one auto-capture and a green flash; (d) leave the card in view after the result → NO second scan; (e) remove the card for a second, put the SAME card back → scans again; (f) put a DIFFERENT card in directly → scans; (g) cover half the card, then tilt heavily, then shine a light to cause glare → no capture until clear; (h) hold a card upside-down and one in landscape → still recognized; (i) scan 30 real cards in a mix of old and new sets and log hits/misses; (j) airplane mode → still works.

---

## Final report (required)
Reply with: the packages and versions added and the APK size change; test counts; the printed measurements (detection ms/frame, `topK` ms, capture→result ms, calibration top-1/top-5, chosen thresholds with their measured basis); every place you could not test on a real device; anything not finished; and the exact list of files you created or changed.

## Do NOT
- Add any cloud or network-based recognition.
- Guess package APIs, or silently swap OpenCV for something else (report instead).
- Invent threshold values without recording how you measured them.
- Compare fingerprints as strings at scan time.
- Put camera/opencv imports in the state machine file.
- Change the catalog DB, the Python fingerprint algorithm, or the add-card flow.
- Auto-add scanned cards to the collection without the user's tap.
- Commit anything.

after this is done, move this file to cardex/prompt/done/