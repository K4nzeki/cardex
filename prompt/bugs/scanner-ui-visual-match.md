# TASK PROMPT: Cardex — redesign the scanner UI to the "Visual Art Match" reference (UI + scan flow only)

You are working in the Flutter project **Cardex** (repo root = folder with `pubspec.yaml`, Android only). Do the jobs **in order**. After every job run its "Done when" check. After every Dart change run `flutter analyze`. Do not refactor unrelated code. Do not commit anything.

Reference: the screenshot `prompt/bugs/f55e2426-c2a1-4a36-8828-c626a9b8a8d3.webp` (phone showing "Card Scanner - Visual Art Match"). Open it and match its layout. Colors/typography come from `AppTheme`; do not invent a new theme.

## Goal
Make `ScannerScreen` look and flow like the reference, **keeping the local database matching exactly as it is** (fingerprint index + art index + `CardCatalogMatcher` + `CardRecognizer.recognizeArtwork`). This is a presentation change. All card facts shown (title, set, number, artist, rarity, thumbnail) must come from the local catalog via `CardModel`; nothing is fetched from the network for the panel.

## Rules (do not break these)
1. Do NOT change: `lib/scanner/*` matching logic, `scanner_config.dart` thresholds, the catalog/art DBs, `tools/*`, `CardModel` columns. Small **additive** changes (a new field, a new getter, a new file) are allowed only where a job says so.
2. The scan state machine (`ScanController`, `ScanState`, `ScanCommand`, events) keeps its behavior. The UI only reads `_scan.state` / `_scan.progress`.
3. Never show a made-up number. The confidence % is the real art similarity from `ArtRecognitionResult` (see JOB 2). If there is no similarity (e.g. OCR/fingerprint fallback), hide the pill instead of faking it.
4. Never crash if `artist` / `rarity` are empty: omit that part.
5. Footer text must be honest: the app does search by illustration, but OCR may still run as a fallback. Use exactly the reference wording (JOB 3) and do not claim OCR never runs.
6. Use `AppTheme` colors, `CupertinoIcons`, existing widgets (`CardFace` with `offlineOnly: true`). No new packages.
7. Keep the debug overlay (long-press on the title toggles `_showDebug`) and `ScanDiagnostics` writes working.
8. If a job is blocked after TWO honest fix attempts, STOP and report exactly what failed.

---

## JOB 0 — Read first, change nothing
Read and print a 10-line summary of: `lib/screens/scanner_screen.dart` (build, `_previewStack`, `_QuadPainter`, `_showResultSheet`, `_recognizeStill`, `_captureStill`), `lib/scanner/scan_controller.dart` (`ScanState`), `lib/scanner/card_recognizer.dart` (`ScanResult`, `ArtRecognitionResult`), `lib/scanner/art_matcher.dart` (`ArtCandidate.similarity`, `ArtDecision`), `lib/models/card_model.dart` (`displayName`, `setName`, `number`, `artist`, `rarity`, `imageUrl`), `lib/core/app_theme.dart`, `lib/widgets/card_face.dart`. Also open the reference screenshot.
**Done when:** summary printed and you can list which `ScanState` values map to which UI states (JOB 1 table).

## JOB 1 — Header + mode pill
In `build`:
1. Nav bar title: `Card Scanner - Visual Art Match` (replaces "Scan a card"). Keep the long-press debug toggle on the title.
2. Trailing: keep the torch button, **add an info button** (`CupertinoIcons.info`, 22 px, `AppTheme.brandIndigo`) to the right of it that opens a `showCupertinoDialog` explaining in 2–3 short lines: scans match the card illustration against the on-device database; works offline; hold the card flat and steady. (The reference's left "menu" icon is NOT added — the app already has back navigation.)
3. Under the nav bar, over the top of the camera preview, centered: a **mode pill** reading exactly `Mode: Art Recognition (Visual Match)`. Rounded 999, `AppTheme.surface` at ~0.92 alpha, `AppTheme.caption`/`subhead` text. It is static.
Create the pill and the other new overlay pieces as private widgets in a NEW file `lib/screens/scanner_widgets.dart` (keeps `scanner_screen.dart` from growing): `ScannerModePill`, `ScannerStatusBadge`, `ScannerCaptureButton`, `ScannerMatchPanel` (JOB 3), and the painters.

**UI states (derive from `_scan.state`, `_hint`, `_capturing`):**

| ScanState | Status badge text | Brackets |
|---|---|---|
| searching | `Point the camera at a card` (or `_hint` when it is a gate hint like "Move closer") | white, no highlight box |
| locking | `Hold steady…` | amber, pulsing off (no animation needed) |
| capturing / recognizing | `Analyzing Visual Art...` | green, highlight box + callout |
| showingResult | `Match found` (or `No confident match` when result is low confidence) | green |
| waitingForNewCard | `Remove the card to scan the next` | white |

**Done when:** `flutter analyze` clean; a widget test pumps `ScannerModePill` and finds the exact string `Mode: Art Recognition (Visual Match)`.

## JOB 2 — Viewfinder overlay (brackets, status badge, highlight box, callout, capture control)
Edit `_previewStack` and replace/extend `_QuadPainter` (move painters to `scanner_widgets.dart` if cleaner; keep the `PreviewMapping.previewPointFit` mapping — do not change that math).

1. **Corner alignment brackets.** Draw four L-shaped corner brackets (cyan/teal, e.g. `Color(0xFF29D3E6)`, stroke 3, round caps, ~22 px arms) around the detected card quad when one exists. When no quad exists, draw the same four brackets around a **default centered guide rect** with a card aspect ratio (≈0.716 w/h, ~75 % of the preview width) so the user knows where to aim. Bracket color follows the table in JOB 1 (white / amber / cyan-green). Keep the thin quad outline too (optional, lower alpha).
2. **Top status badge.** `ScannerStatusBadge`: small rounded pill, cyan fill with dark text (as in the reference), centered just above the card/brackets, text from the JOB 1 table. It must always be exactly `Analyzing Visual Art...` while `ScanState` is `capturing` or `recognizing`.
3. **Artwork highlight box.** While capturing/recognizing, draw a translucent cyan rounded rectangle over the **artwork area** of the detected card. Compute it from the quad by bilinear interpolation using the same layout fractions the matcher crops with: read `ArtCropper` / `ArtLayout.standard` for the art rect (as fractions of the rectified card) — **reuse those constants, do not hard-code new ones**. Draw a faint node/line mesh (a few dots + lines, ≤ 20 points, static or very slow shimmer) inside the box to echo the reference; keep it cheap (no per-frame allocations beyond the paint call).
4. **Live pattern/confidence callout.** A small rounded label attached to the top-right of the highlight box:
   - Line 1: `Matching artwork pattern...`
   - Line 2: `<NN>% Confidence` — **only when a real value exists**. While recognizing there is no value yet, so show only line 1 (do not animate fake percentages). After the result arrives, keep the callout visible until the sheet is dismissed and show the real value: `round(similarity * 100)`, where `similarity` = `ArtRecognitionResult.candidates.first.similarity` (0..1).
5. **Capture/scan control.** `ScannerCaptureButton` (small rounded square, bottom-right of the preview, `CupertinoIcons.viewfinder` or `qrcode_viewfinder`, like the reference). Tapping it **manually triggers the same capture path** (`_captureStill(_lastDetection)`), only when `_scan.state` is `searching` or `locking` and `!_capturing`, and not while `_initializing`. It must not bypass gates in `_recognizeStill` (the still re-detect/`ArtMatcher.acceptsStill` still runs). Disabled look (alpha 0.4) otherwise. Auto-capture stays as is.
6. Remove the old bottom hint box. The status badge + mode pill replace it. Gate hints ("Move closer", "Hold steady", "Too much glare"…) now appear in the status badge via `_hint`.

**Done when:** `flutter analyze` clean; widget/golden-less tests: (a) badge text equals `Analyzing Visual Art...` for `ScanState.recognizing`; (b) callout shows no `%` text when similarity is null and shows `98% Confidence` when similarity = 0.98; (c) capture button `onPressed` is null when state is `recognizing`.

## JOB 3 — Bottom match result panel (replaces the Cupertino action sheet for the normal case)
The reference shows a **bottom panel over the camera**, not a modal action sheet. Implement `ScannerMatchPanel` and show it with a `Stack` overlay (animated slide-up, ≤ 250 ms, `Curves.easeOutCubic`; respect `MediaQuery.disableAnimations`) instead of calling `_showResultSheet` for results that have a `best` card.

Panel content, top to bottom (match the reference):
1. Drag-handle bar (decorative).
2. Row: **thumbnail** (`CardFace(card, variant: CardVariant.defaultFor(card), foilIntensity: 0, offlineOnly: true)` ~64 px wide, aspect 0.68) + column:
   - Small green label `MATCH FOUND:` (use `Color(0xFF2E9E5B)` or `AppTheme` green; uppercase exactly as written).
   - Title: `<displayName>` bold, 17–18 pt, max 2 lines.
   - Subtitle: `<number> (<setName>)` — e.g. `SV100/SV122 (Shining Fates: Shiny Vault)`. Use `card.number` and `card.setName` from the DB; if `number` is empty, show only `setName`.
   - Secondary meta (from DB): `Artist: <artist> · Rarity: <rarity>`; omit a half if its field is empty; omit the whole line if both are empty.
   - **Art-match pill:** green check icon + `Art Match: <NN>% (Visual Signature)`, light-green fill. Show only if a real similarity exists (rule 3). For `ScanConfidence.medium` use amber fill and text `Art Match: <NN>% (Check)`; for `low` do not use this panel at all (see below).
3. **Footer note** (blue-tinted rounded box with an info icon), exact text:
   `Searching database by illustration & visual features, ignoring text/names.`
4. Actions row under the footer: primary `Add to collection` (same navigation as today: `AddCardScreen(initialCard: result.best)`), secondary `Scan next` (dismisses the panel; fires `ResultDismissed` then `_startStream()` — same sequence `_captureStill` already runs after the sheet closes). Swiping the panel down or tapping `Scan next` dismisses it.

**Low-confidence / no best card:** keep the existing flow (`best == null`): show the existing `CupertinoActionSheet` path (`Not sure — N possibilities` + alternatives + `Scan again`), unchanged except nothing else. Do not force a wrong "MATCH FOUND" for low confidence.

**Plumbing (additive, minimal):**
- `_recognizeStill` currently returns `ScanResult?`. Change it to return `ArtRecognitionResult?` (it already has `artResult`; return it instead of `artResult.result`). Update `_captureStill` to use `artResult.result` where it used `result`, and keep the print log line.
- Add `double? get topSimilarity => candidates.isEmpty ? null : candidates.first.similarity;` to `ArtRecognitionResult` (additive getter in `card_recognizer.dart`; no logic change). Use it for the callout and the pill.
- Keep `ScanDiagnostics.write` calls exactly as they are.

**Done when:** `flutter analyze` clean; widget tests with a fake `CardModel` (title `Greedent`, number `SV100/SV122`, setName `Shining Fates: Shiny Vault`, artist `Hideki Ishikawa`, rarity `Shiny Rare`) and similarity `0.98` find: `MATCH FOUND:`, `Greedent`, `SV100/SV122 (Shining Fates: Shiny Vault)`, `Artist: Hideki Ishikawa · Rarity: Shiny Rare`, `Art Match: 98% (Visual Signature)`, and the exact footer sentence. A second test with empty artist/rarity finds no `Artist:`/`Rarity:` text. A third with `similarity == null` finds no `Art Match:` text.

## JOB 4 — Regression check (matching untouched)
1. Run `flutter test`. All existing tests must still pass, especially `art_matcher_test.dart`, `scan_controller_test.dart`, `scan_replay_test.dart`, `art_recognition_calibration_test.dart`.
2. Run `git diff --stat` (or list changed files) and confirm **no file under `lib/scanner/` changed except the single additive getter** in `card_recognizer.dart`, and nothing under `assets/`, `tools/`, `lib/data/`.
3. Add one short README note in the scanner section (if there is one): UI shows art-match confidence from local art similarity; panel facts come from the local catalog.
**Done when:** test summary printed; diff scope confirmed.

## Final report (required)
Reply with:
1. **What changed and why**, in plain language, per area (header, viewfinder, result panel, plumbing).
2. **The exact list of files modified/created** (paths), one line each, marked `modified` / `new`.
3. Commands run + key output (`flutter analyze`, `flutter test` counts).
4. Anything not matched to the reference and why (e.g. no left menu icon).
5. Manual checklist for the owner on a real phone: (1) open scanner → header, mode pill, centered guide brackets visible, (2) hold a card → brackets follow the card, badge changes to `Hold steady…`, (3) capture → badge `Analyzing Visual Art...`, highlight box on the artwork, (4) result → bottom panel with thumbnail, `MATCH FOUND:`, title, number (set), artist/rarity, art-match pill, footer note, (5) tap capture button → manual capture works, (6) low-confidence card → old "Not sure" sheet, no fake match, (7) airplane mode → everything still works.

## Do NOT
- Change recognition logic, thresholds, DBs, or the state machine.
- Display a fake or animated confidence number.
- Claim OCR is never used.
- Add network calls or new packages.
- Remove the debug overlay or diagnostics.
- Commit anything.

---

## When everything above is done
After this is done, move this file to `prompt/done/` (from the repo root: `mv prompt/scanner-ui-visual-match.md prompt/done/`) — i.e. `cardex/prompt/done/` in the repo layout.
