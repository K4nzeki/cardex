# Task: Make the Cardex "Visual Art Match" scanner fast and accurate for every card

You are working on **Cardex**, a Flutter Pokémon card scanner (`cardex-main.zip`). It is offline-first and uses `opencv_dart`, ML Kit text recognition, a catalog DB (`assets/database/card_catalog.db`, 23,919 cards) and an art descriptor DB (`assets/database/card_art.db`, 22,888 rows).

## Rules

1. **Every fix must work for the whole catalog.** No card IDs, names, set codes or per-card thresholds in app logic. Do not tune against one test card.
2. Keep recognition offline.
3. Fix one phase at a time, in order. After each phase run `flutter analyze` and `flutter test`, and report the results.
4. Line-level findings below come from reading the code and querying the DBs. Nothing was run on a device. Confirm each one before changing it, and say so if one is wrong.
5. Do not weaken or delete a test to make it pass. If a test encodes buggy behavior, explain why before changing it.
6. Never auto-select a card you are not confident about. A wrong card is worse than "Not sure".
7. Do not invent measurements. If you cannot run something, say "not verified".

## Files to read first

- `lib/scanner/`: `card_detector`, `card_rectifier`, `art_cropper`, `art_descriptor`, `art_index`, `art_matcher`, `card_recognizer`, `scan_controller`, `scanner_worker`, `preview_mapping`, `scanner_config`, `scan_diagnostics`
- `lib/screens/scanner_screen.dart`, `lib/screens/scanner_widgets.dart`
- `lib/data/db/` (catalog matcher, art database)
- `tools/build_card_art.py`, `tools/art_spec.md`, `tools/calibrate_art.py`
- `test/` (scanner, art and calibration tests)

Before editing, write a short report: for each finding below, confirmed or not, and what you will change.

---

## Phase 1: Matching bugs (highest impact)

### 1.1 The color descriptor is destroyed (confirmed in the DB)
OpenCV's 8-bit `BGR2Lab` already returns L, a, b in 0–255. Both `tools/build_card_art.py` and `art_descriptor.dart` then apply `L*255/100`, `a+128`, `b+128` again, so values clip at 255.

In the shipped `card_art.db`: **90% of L bytes, 60% of a bytes and 65% of b bytes equal 255.** Color is 30% of the similarity score, so it barely separates cards and inflates scores.

Fix: store the 8-bit Lab values directly, in both Python and Dart. Update `art_spec.md`.

### 1.2 Layout candidates are filtered too late
`_artCandidates` asks `ArtIndex.topK` for the top 30 across **all** layouts, then discards those whose layout differs from the crop. A correct card can be dropped before it is compared properly (vintage and full-art compete against about 15,700 standard rows).

Fix: filter by layout **inside** the search, then merge the three lists.

### 1.3 Art results are thrown away
- If `|similarity0 - similarity180| < kArtOrientGap`, the result is "fallback" even when one match is excellent.
- A fallback with similarity ≥ 0.86 returns low confidence with no best card.
- A fallback below 0.86 switches to `_legacyFallback` (whole-card fingerprint + OCR) and drops the art candidates, which can produce unrelated suggestions. The calibration note in `scanner_config.dart` reports 341 of 500 samples as low, so this path matters.

Fix: merge both orientations per card (keep the best score). Keep art candidates in every path. Use OCR (collector number, printed total, set code, name, HP) to **re-rank** the art top 30 rather than replace it. Use OCR-only results only when the art search has nothing plausible.

### 1.4 Reference and query preprocessing differ
- Dart inpaints glare before hashing; Python does not.
- The spec says empty color bins take the nearest valid mean; Dart and Python instead throw.
- The query is warped with a 1% inward shrink; references are resized whole.

Fix: make one spec and implement it identically in both. A glare-covered bin must never abort a scan. Add a parity test: the same clean reference image through Python and Dart must give the same descriptor (within a small stated tolerance).

### 1.5 Cards that can never match
1,031 catalog cards have no art row (the same count has no legacy `phash`). Add a script that lists them with the reason (missing download, bad image, rejected crop), rebuild what can be rebuilt, and report the rest. These must stay reachable through OCR and manual search.

### 1.6 Identical artwork
34 groups (69 cards) have identical descriptors, and other reprints will be near-identical. For these, decide by collector number and set. If OCR cannot decide, show the choices; never pick silently.

### Rebuild
Rebuild `card_art.db` with the fixed builder. It needs the reference images in `tools/out/card_images`; if they are not present, stop and ask for them. Bump the version in `ART_VERSION` and `card_art.version` so installed apps replace their old copy. Check the config match in `ArtIndex.load`, which silently disables art matching on a mismatch.

---

## Phase 2: Full-card detection, crop and alignment

Likely causes to verify:
- **Inner boxes pass as cards.** `_sideRatiosOk` accepts long/short 1.18–1.65 in either direction, and a standard artwork window is about 1.58. When the outer edge is broken (finger, glare, low contrast), the art or text box can win.
- `_findOuterContour` only considers contours up to 1.25× the chosen area, too small to get from the art box back to the card.
- Live Y frames may be in sensor (landscape) orientation, but the overlay maps them with `sensorOrientation: 0`. That could draw a portrait card as a wide horizontal slab. Log frame size, sensor orientation and quad on a real device.
- `CameraPreview` sits in a `StackFit.expand` stack while the overlay uses a letterboxed rect, so they may not line up.

Required behavior:
1. Rotate frames to display orientation before checking the shape; then require a portrait card (about 63×88). Still support a card held sideways, but only when the whole outline is found.
2. Generate several candidate quads (Canny, adaptive threshold, hull / line intersection for a missing corner) and score them on edge support, aspect ratio, area, centering and containment. Prefer the outer card over anything nested inside it.
3. Keep **two** outputs:
   - *Matching warp*: exactly the card edges, aligned like the reference images.
   - *Display/OCR warp*: with configurable padding (`ScannerConfig.kFullCardMargin`, start at 3–5%) so borders, name, HP and set number are never clipped.
   Do not add padding to the matching warp, because it shifts the art crop.
4. Low confidence: fall back to the guide-frame region, then to manual 4-corner adjustment. A manual capture must always produce a result or a clear reason. It must not silently retry because a quality gate failed.
5. `kMaxCardAreaFrac = 0.85` can reject a card held close; review it against the real frame.

---

## Phase 3: Speed

First add per-stage timing (detect, warp, descriptor, search, OCR, DB, total) and record a baseline on a real Android device.

Then, as the numbers justify:
- Load both indexes once and show a loading state until ready. Today `_index == null` makes a scan look like a detection failure.
- Run still decode, warp, descriptor and search in a worker isolate.
- Avoid `Mat.toList()` and per-pixel Dart list building in hot paths (`_colorLayout`, `matToUint8List`).
- Keep only the best 30 during search instead of sorting about 22,900 results, three times per orientation.
- Run OCR only when the art result is not clearly confident.

Targets (goals, not promises): confident match under 1.5 s from capture, ambiguous match with OCR under 3 s, release build.

---

## Phase 4: Accuracy measurement and thresholds

All current thresholds were calibrated with the broken color descriptor. Recalibrate them after Phases 1–2.

- Build an evaluation set sampled across **all eras, layouts, rarities and card categories** (at least 500 cards), with perturbations: skew, rotation including 180°, blur, lighting, glare, partial finger cover, background clutter.
- Run it through the **whole** pipeline (detect → warp → match), not only the matcher.
- Also test at least 30 real phone photos from different sets. Ask the user for them if you have none.
- Report top-1, top-5, wrong auto-selects, "Not sure" rate and detection failures, before and after, split by layout.
- Goals: top-5 ≥ 95%, wrong auto-selects ≤ 0.5%.

If the fixed hashes cannot reach the goals, report the numbers and propose a second stage (ORB re-ranking of the top 30, or a small embedding model run through `cv.dnn`), with its effect on app size and speed. Ask before adding it.

Result rules:
- **Strong:** highlight one card; the user still confirms.
- **Ambiguous:** show up to 5 candidates sorted by final score, labelled "Not sure".
- **No plausible match:** say so and offer Scan again and Search manually.

A similarity score is not a probability. Do not show it as "% confidence"; use "Strong match" or "Check this".

---

## Phase 5: Scanner UI

Current problems: a nav bar, a second header, a status badge and an art callout stack up over the viewfinder; "Analyzing Visual Art..." and "Matching artwork pattern..." say the same thing; when there is no best card, the action sheet lists **"Scan again" twice**; the match panel hides most of the scanned card.

Required layout, top to bottom:
1. One compact top bar: close, title, torch, info.
2. A clear, centered viewfinder with a subtle full-card guide (63:88).
3. **One** status bar outside the guide frame, for hints, progress and errors. Remove the callout and the second header.
4. One Capture button below the frame, inside the safe area.

Result sheet:
- Compact and draggable or dismissible, with the scanned card thumbnail always visible.
- Actions: **Confirm match**, **Scan again**, **Search manually** / Cancel. Each appears once.
- Tapping a candidate selects it before Confirm.
- **Scan again must never save.** The current "Scan next" saves a copy first. Saving happens only on Confirm; keep the double-save guard (`ScanSaveGuard`).
- Scan again must work from every confidence level (`ScanController` currently honors it only for low confidence).
- Remove the "ignoring text/names" info line.

Check small screens, large text, light and dark mode.

---

## Tests to add

- Lab descriptor: a red, a blue and a grey patch give clearly different color bytes; channels are not saturated.
- Python/Dart descriptor parity.
- Layout filtering happens before top-k.
- Equal 0°/180° scores do not discard a strong match.
- OCR re-ranks art candidates and never introduces an unrelated card above a strong art match.
- Identical-art group is never auto-selected without a number/set match.
- Detector: inner art box with a broken outer edge is not accepted; rotated, skewed, finger-covered and close-up cards.
- Overlay mapping for sensor orientations 0, 90, 180 and 270.
- Widgets: one status bar, one "Scan again", Scan again does not write to the collection.

## Manual device check (release APK built with `./build.sh`)

Scan at least 20 cards from different eras and layouts, including holo, full-art, trainer, energy, a reprint and a sleeved card. For each, record: crop correct?, top-1 correct?, in top 5?, time. The scanner has previously behaved differently in release than under `flutter run`, so test the release APK.

## Final report

Root cause of each bug, files changed, before/after accuracy and timing tables, test results, cards still without art, and anything not verified.
