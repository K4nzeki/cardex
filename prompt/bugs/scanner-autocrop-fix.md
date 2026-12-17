# ROLE
You are a senior Flutter/Dart engineer with computer-vision experience (OpenCV via the `opencv_dart` package). You make small, safe, well-tested changes. You never refactor unrelated code.

# TASK
In the Flutter project `cardex-main` (a Pokémon TCG card scanner that works offline), fix TWO problems in the scanner pipeline WITHOUT adding any external AI service, cloud API, or new package:
  (1) Auto-crop must capture the ENTIRE physical card.
  (2) The matched card must appear FAST after a scan.
Then add tests and verify with `flutter analyze` and `flutter test`.

# WORK RULES (read first)
- Work in phases. Finish one phase, state what you changed, then go to the next.
- Before editing any file, open it and read it. Do not guess function names. Only use names that exist in the code.
- Make minimal edits. Do not rename public APIs unless you update every caller.
- Every cv.Mat you create must be .dispose()d (use try/finally).
- No magic numbers: new constants go in `lib/scanner/scanner_config.dart` with a comment explaining the value.
- Keep log lines using the existing prefix `[CardexScan]`.
- If skimming helps, read `prompt/done/rule.md` for repo conventions.
- If you are unsure about something, say "UNSURE:" and explain. Do not invent facts.

# FILES YOU WILL TOUCH (all paths relative to repo root)
- lib/scanner/card_detector.dart       (finds the card quad: _findQuad, _findQuadAdaptive, _findQuadFallback, _bestQuadFromEdges, detectCard)
- lib/scanner/card_rectifier.dart      (CardRectifier.rectify, _orderAndMaybeRotate, `shrink` parameter, matToUint8List)
- lib/scanner/art_cropper.dart         (ArtCropper.cropArt uses fractions of the RECTIFIED card)
- lib/scanner/scanner_config.dart      (kRectifyShrink=0.010, kWarpWidth=252, kOcrWarpWidth=600, kLiveAnalysisWidth=320)
- lib/scanner/scanner_worker.dart      (existing long-lived isolate for LIVE frames only)
- lib/scanner/card_recognizer.dart     (recognizeArtwork, _artCandidates, fingerprintRectified)
- lib/screens/scanner_screen.dart      (_captureStill, _recognizeStill, _ocrStrips, _loadPanelPrice, _showMatchPanel)
- test/ (existing: card_detector_test.dart, scanner_calibration_test.dart, art_recognition_calibration_test.dart, scan_replay_test.dart)

# PHASE 0 - MEASURE BEFORE CHANGING
1. Run `flutter analyze` and `flutter test`. Record the result (pass/fail counts). If something already fails, list it as "pre-existing" and do not fix it.
2. Read `_recognizeStill` in scanner_screen.dart. Write a short list of every heavy step in order (imdecode, cvtColor, matToUint8List, detectCard, three rectify calls, imencode, recognizeArtwork, OCR). Note which run on the UI isolate (all of them currently).
3. Save this list in your final report as "BASELINE".

# PHASE 1 - FULL-CARD AUTO-CROP
Problem: the crop must contain all four corners, the full border, title, HP, rules text, and set/collector number, plus a small margin. Currently `CardRectifier.rectify(..., shrink: ScannerConfig.kRectifyShrink)` moves the corners INWARD (shrink 0.010), which clips the card edge, and that shrunk image is also shown as the post-scan thumbnail.

Do these steps:
1. In card_detector.dart, check whether the detected quad can lock onto an INNER rectangle (art frame, yellow/gold border inner edge, sleeve edge) instead of the OUTER card edge. Add a refinement: after the best quad is chosen, look for a slightly larger card-shaped contour (same aspect ratio 1.18-1.65, area within ~1.0-1.25x of the chosen quad, fully containing it); if found and it passes the existing shape/angle checks, prefer it. Keep all existing gates working.
2. In card_rectifier.dart, add a new optional parameter `margin` (outward expansion) next to `shrink`. margin > 0 pushes each corner AWAY from the centroid by that fraction. Clamp the expanded points to the source image bounds so warpPerspective never samples outside the photo. Keep `shrink` working exactly as before so old callers do not change.
3. Add `kFullCardMargin` (suggested 0.02, i.e. 2% - small) to scanner_config.dart.
4. In scanner_screen.dart `_recognizeStill`: use the margin warp for the full-card image that is (a) stored as `_capturedRectifiedBytes` for the verification thumbnail and (b) used for OCR. The output must show the whole card edge.
5. IMPORTANT - do not break matching accuracy: the art-matching thresholds were calibrated on crops defined as fractions of the rectified card in art_cropper.dart. If you warp with a margin, the card shifts inward by the margin. Compensate in ArtCropper.cropArt by remapping each fraction: x' = (x + m) / (1 + 2m) (same for y, using the same margin m), OR keep the art path on the old calibrated warp. Choose ONE approach, and explain why in your report. After this, `art_recognition_calibration_test.dart` and `scanner_recognition_calibration_test.dart` must still pass with wrong_high = 0.
6. Keep upside-down handling (`rotate180`) and landscape handling (`_orderAndMaybeRotate`) working.

Success check for Phase 1: a synthetic test card with a coloured outer border, rectified with the default margin, still shows the border colour on all four sides and all four corner pixels of the card.

# PHASE 2 - FAST POST-SCAN RESULT
Goal: from the moment `takePicture()` returns to the moment the match panel shows, be as fast as possible, with NO work that blocks the UI thread.

Do these steps in order:
1. REMOVE redundant full-resolution work in `_recognizeStill`:
   - `CardRectifier.matToUint8List(gray)` converts a full-resolution gray Mat through a Dart List (very slow). Instead, downscale the still to ~`ScannerConfig.kLiveAnalysisWidth` with cv.resize (INTER_AREA) FIRST, run detection on that small image, and scale the normalized quad back to full-res pixels (the quad is already normalized 0..1, so this works). Detection already downsizes internally; just avoid the full-res Dart copy.
   - Make `legacyRectified` and the 600px `ocrRectified` LAZY: only create them when they are actually used (OCR fallback, debug diagnostics). Create `artRectified` first; start the other warps only if the art match is not confidently resolved.
   - In `_artCandidates` / `recognizeArtwork`: evaluate orientation 0 first. If the result is already high-confidence by `ArtMatcher`, skip the 180° pass.
   - Cache: reuse the one decoded still and one detection result. Do not decode or detect the same photo twice.
2. MOVE heavy work OFF the UI thread:
   - Run imdecode, resize, detectCard, rectify (and the art descriptor computation) in a worker isolate. Use `Isolate.run`, `compute`, or extend `lib/scanner/scanner_worker.dart` with a "still" request. Pass image bytes with `TransferableTypedData`. Return only small, sendable data (quad points, a JPEG-encoded thumbnail as Uint8List, descriptor arrays, candidate ids and scores). Never send a cv.Mat across isolates.
   - Inspect `lib/scanner/art_index.dart` and `fingerprint_index.dart` to see how the index is stored. If the index data can be handed to the isolate cheaply (typed-data buffers, sent once at start), do the top-K search in the isolate. If it cannot, keep ONLY the top-K search on the main isolate and measure that it is small; report the number.
   - These MUST stay on the main (root) isolate, because they use platform channels: ML Kit OCR and sqflite database lookups (`CardCatalogMatcher.instance.cardsByIds`). Keep them `async`/`await`, never in a sync loop.
3. SHOW THE RESULT IMMEDIATELY:
   - In `_captureStill`, as soon as a confident match exists (`result.best != null` and confidence high), call `setState` to show the match panel right away.
   - Run everything non-essential AFTER the panel is visible: `_loadPanelPrice` (already `unawaited`; keep it so), debug diagnostics (`ScanDiagnostics.write`, only in debug mode), the debug fingerprint comparison, extra candidate card lookups, and thumbnail encoding if it is not needed for the first frame.
   - Do not call `await _startStream()` or other camera restarts before the panel is shown.
4. Add timing logs: `[CardexScan] timings: decode=Xms detect=Xms warp=Xms match=Xms ocr=Xms toResult=Xms`. `toResult` = takePicture finished -> setState with result.

# PHASE 3 - IDENTIFY AND LOG THE PHYSICAL CARD
Look at the phone screenshot attached to this request. If no screenshot is attached, say "NO SCREENSHOT ATTACHED" and skip this phase. Do not guess. Older screenshots exist in `prompt/done/*.jpg|webp` but they may be a different card, so do not assume.
- IGNORE the app's on-screen results (Pokégear 3.0, Druddigon, Marshtomp, Bunnelby). They are wrong matches and must not influence the identification.
- Identify the PHYSICAL card only from what is printed on it: name, HP, stage/evolution line, attack names, set symbol, collector number (xxx/yyy), regulation mark, rarity.
- Write the result to `docs/scan_card_identification.md` with: card name, set, collector number, confidence (high/medium/low), and a list of fields you could NOT read (glare, blur, cropped). Also print one `[CardexScan] physical card: ...` line in your report.

# PHASE 4 - TESTS (add or update in `test/`)
1. NEW `test/card_rectifier_test.dart`:
   - Build a synthetic 252x352-ish card image with a distinct coloured border, place it in a larger scene with perspective, run the detector + `CardRectifier.rectify` with margin, assert border colour is present on all four edges and the four corners are inside the output.
   - Assert margin output is >= the no-margin card content (card not clipped), and that margin is clamped when the card touches the image edge.
2. UPDATE `test/card_detector_test.dart`: add a scene where an inner frame exists inside the real outer card edge; the detector must return the OUTER quad (corner error < 2%).
3. NEW latency test (e.g. `test/scan_latency_test.dart`): run the new downscale+detect+rectify path on a synthetic 4000x3000 scene and assert it finishes under a generous budget (use 500 ms as the upper bound) AND is not slower than the old full-resolution path measured in the same test. Print the numbers.
4. Make sure existing calibration tests still pass. If a threshold must change, explain exactly why and show before/after numbers.
5. Run:
   flutter analyze
   flutter test
   Both must finish with no new errors or failures compared to BASELINE.

# HARD DO-NOTS
- Do NOT add packages to pubspec.yaml.
- Do NOT call any cloud/AI/vision API.
- Do NOT touch the card database files in `assets/`.
- Do NOT change unrelated screens (browse, collection, settings).
- Do NOT delete or weaken existing tests.
- Do NOT claim a test passed unless you ran it and saw it pass.

# OUTPUT FORMAT
Reply ONLY in this structure:

1. BASELINE: (analyze/test results + heavy-step list)
2. PHASE 1 changes: (files, 1 line each; why margin approach was chosen)
3. PHASE 2 changes: (files, 1 line each; what moved to an isolate; what stays on main and why)
4. PHASE 3: physical card identification (or "NO SCREENSHOT ATTACHED")
5. TESTS added/updated: (file names)
6. FINAL RESULTS: flutter analyze output summary, flutter test pass/fail counts, before/after timings table
7. OPEN ISSUES / UNSURE: (anything not verified)

# FINAL REMINDER
Small edits, read before you edit, dispose every Mat, keep OCR and database calls on the main isolate, keep art-match calibration passing, and never report a result you did not actually run.