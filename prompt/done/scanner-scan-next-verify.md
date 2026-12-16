# TASK PROMPT: Cardex scanner — verify card after scan, preview on add, fix "Scan next"

You are working in the Flutter project **Cardex** (repo root = the folder with `pubspec.yaml`, Android only).
Do the jobs **in order**. After every job run its "Done when" check. After every Dart change run `flutter analyze`.
Do not refactor unrelated code. Do not commit anything. Do not ask questions; follow the decisions below.

## IMPORTANT: part of this feature already exists

An earlier pass already built a first version. **Do not rebuild it from scratch.** Read it, then fix only what is missing or wrong. What exists today:

- `lib/screens/scanner_screen.dart` — state fields `_panelMarketUsd`, `_panelPriceLoading`, `_scanNextSaving`, `_scanNextSaved`, `_capturedRectifiedBytes`; methods `_loadPanelPrice`, `_scanNext`, `_dismissResult`, `_showResultSheet`; the panel is built around line 1055 with `ScannerMatchPanel`.
- `lib/screens/scanner_widgets.dart` — `ScannerMatchPanel` (props `saving`, `saved`, `marketUsd`, `priceLoading`, `capturedPhoto`, `onAdd`, `onScanNext`).
- `lib/screens/add_card_screen.dart` — `AddCardScreen(initialCard: ...)` already shows the card image via `CardFace` and uses `CardAccessContext.addFlow`.
- `lib/core/card_access_policy.dart` — the ONE place that decides if a card may be shown. `browse` and `detail` are locked for unowned cards; `addFlow` and `scannerConfirm` always reveal.
- `lib/database/database_service.dart` — `DatabaseService.instance.addCopies(cardId, variant, count)` writes the collection row and calls `OwnershipService.onAdded` (which also triggers the automatic image download).
- `lib/services/pricing_service.dart` — `PricingService.instance.fetchPriceForCard(card, variant)` returns a `CardPrice?` (`.usd`).
- `lib/widgets/card_face.dart` — `CardFace(card:, variant:, foilIntensity:, offlineOnly:)`. With `offlineOnly: true` an image that is not stored on the phone is replaced by the card-back placeholder.

## Goal (the three changes)

1. **Post-scan verification.** After a successful scan, the result panel shows the card's **market value** and the **photo** so the user can visually check it is the exact card they scanned (their captured photo next to the matched catalog image).
2. **Preview on add, browse stays locked.** Browse and card detail stay locked for cards the user does not own. The user may still see the card in the scanner result panel, the scanner alternatives list, and the Add-Card screen, so they can be sure they add the right card. No other screen may reveal unowned cards.
3. **"Scan next" works.** Tapping it **saves the current card first, then resets the scanner** for the next card.

## Bugs I found in the current code — fix these (this is the real work)

**B1. "Saved" feedback is never visible.** In `_scanNext`, `_scanNextSaved` is set to `true` and then `_dismissResult()` runs immediately, which sets it back to `false` and hides the panel. The user never sees a saved confirmation. Fix: after a successful save, show a short confirmation that survives the panel closing (see Job 2).

**B2. Save failure is silent.** The `catch (_)` in `_scanNext` only resets the flag. The user gets no message and does not know the card was not saved. Fix: show an error message, keep the panel open, allow retry.

**B3. Double-tap guard is not airtight.** The guard checks `_scanNextSaving` but the flag is only set via `setState` after the first `if`. Two taps in the same frame can both pass. Fix: use a plain (non-state) `bool _saveInFlight` that is set **synchronously on the first line**, before any `await` or `setState`, and cleared in `finally`. Also: while saving, the **Add to collection** button and the **swipe-down gesture** must be blocked (they currently only check `saving` from the widget; verify they cannot start a second save or navigate during a save).

**B4. Price can arrive for the wrong card.** `_loadPanelPrice(card)` writes `_panelMarketUsd` whenever it finishes, even if the user already moved on to a new scan. Fix: remember the card id the request was for, and ignore the result if the currently shown card id is different. Also add an overall timeout of 8 seconds so "loading…" can never spin forever.

**B5. The verification photo is too small and can fail.** "Your scan" is a 44-px thumbnail under the text, which is too small to compare. The captured image uses `Image.memory` with no `errorBuilder`. Fix: show the **captured photo and the matched catalog image side by side**, each about 96–110 px wide, with small labels "Your scan" and "Matched". Add `gaplessPlayback: true` and an `errorBuilder` to `Image.memory`.

**B6. Alternatives sheet hides images.** In `_showResultSheet`, the `CardFace` widgets use `offlineOnly: true`. For a card the user does not own and has not downloaded, that shows only the card-back placeholder, so the user cannot see which card they are choosing. This sheet is a `scannerConfirm` exception, so images must be allowed from the network: set `offlineOnly: false` for every `CardFace` in that sheet (the 110-px preview and the 42-px alternatives). Also read the "Scan next" action in that sheet (around line 823): it only closes the sheet. There is no scanned card to save in that case, so it must **not** claim to have saved anything. Rename the label to "Scan again" if it does not save, or make it clearly a dismiss. Do not make it add a card.

## Decisions already made (follow them, do not ask)

- Save exactly **1 copy** of the **default variant** (`CardVariant.defaultFor(card)`) with `DatabaseService.instance.addCopies(card.id, variant, 1)`. This is the same variant the price is shown for.
- Do not change the catalog DB, any SQL, the scanner recognition code (`card_recognizer`, `art_matcher`, fingerprint, detector), or the policy rules in `card_access_policy.dart`.
- Do not add a new package.
- Reuse `AppTheme` colors, text styles and `Cupertino*` widgets already used in `scanner_widgets.dart`. No new colors, no Material widgets that look different from the rest of the app.
- Saving must never block on the price or the image. Price and image are display-only.
- The existing flow "Add to collection" (opens `AddCardScreen`) stays as it is.

## Rules (do not break these)

1. No screen may add its own "is owned" check. Visibility is decided only in `card_access_policy.dart`.
2. Never use `Opacity`, blur or `Visibility` to hide locked data. Browse is not part of this task; do not touch `browse_screen.dart`, `locked_card_tile.dart` or `card_detail_screen.dart`.
3. Every `await` followed by `setState` must be guarded with `if (!mounted) return;`.
4. Never let an exception escape from a button handler. Use `try/catch/finally`.
5. Respect `MediaQuery.disableAnimations` the same way the existing panel does.
6. If a step is blocked after TWO honest attempts, STOP and report exactly what failed. Do not guess APIs: read the code first.

---

## JOB 0 — Read first, change nothing

Open and read: `lib/screens/scanner_screen.dart` (lines ~60–120, 340–420, 500–520, 595–735, 1040–1100), `lib/screens/scanner_widgets.dart` (`ScannerMatchPanel`), `lib/widgets/card_face.dart`, `lib/screens/add_card_screen.dart` (lines ~225–245 and ~360–400), `test/scanner_widgets_test.dart`, `test/scan_controller_test.dart`.
Print a 10-line summary: which of B1–B6 you confirmed in the code (quote the line), and anything that looks different from this prompt.
**Done when:** the summary is printed.

## JOB 1 — Make the save logic testable and airtight (B3, B2)

1. Create `lib/scanner/scan_save_guard.dart` with a small class `ScanSaveGuard`:
   - `bool get inFlight`
   - `Future<ScanSaveOutcome> run(Future<void> Function() save)` — if a save is already running, return `ScanSaveOutcome.ignored` immediately and do NOT call `save`; otherwise set the flag **synchronously**, `await save()`, return `saved`, or `failed` if it threw; always clear the flag in `finally`.
   - `enum ScanSaveOutcome { saved, failed, ignored }`
2. In `_ScannerScreenState` hold one `final ScanSaveGuard _saveGuard = ScanSaveGuard();`.
3. Rewrite `_scanNext`:
   - Read `final card = _activeArtResult?.result.best;` **first** and keep it in a local variable (do not re-read the field after an `await`).
   - If `card == null` → just `_dismissResult()` and return (nothing to save).
   - Call `_saveGuard.run(() => DatabaseService.instance.addCopies(card.id, CardVariant.defaultFor(card), 1))`.
   - `ignored` → do nothing.
   - `failed` → `setState` to clear the saving state, keep the panel open, show the error feedback from Job 2, and stop.
   - `saved` → show the success feedback from Job 2, then `_dismissResult()`.
4. `_scanNextSaving` stays as the UI flag (set to true before the call, false after), but the guard is the thing that prevents double saves.
5. Make `onAdd` and the swipe-down handler do nothing while `_saveGuard.inFlight` is true.

**Done when:** `test/scan_save_guard_test.dart` passes with these cases: (a) one call saves once; (b) two `run` calls started in the same tick call `save` exactly **once** and the second returns `ignored`; (c) a throwing `save` returns `failed` and a following `run` works again; (d) 20 rapid calls → `save` called once.

## JOB 2 — Saving / saved / error feedback (B1, B2)

1. While saving: the **Scan next** button shows "Saving…" and is disabled (already works in `ScannerMatchPanel`; keep it) and **Add to collection** is disabled too.
2. After a successful save: show a small confirmation **above the camera view, not inside the panel** (because the panel closes). Example: a rounded pill at the top-center of the scanner `Stack` that says `Saved · <card.displayName>` with `CupertinoIcons.check_mark_circled_solid`, visible for about 1.5 seconds, then fades out. Store it in state as `String? _savedToast` plus a `Timer? _toastTimer`; cancel the timer in `dispose()`. Use `AppTheme` colors, the same green as the panel (`_green`) for the icon.
3. After a failed save: show an error pill (same place, 3 seconds) with `Couldn't save — tap Scan next to retry`. The panel stays open and **Scan next** becomes enabled again.
4. The toast must not block taps on the camera or panel (`IgnorePointer`).
5. The next scan must be able to start while the toast is still fading.

**Done when:** a widget test pumps the pill widget (extract it into a small `ScannerToast` widget in `scanner_widgets.dart` so it can be tested) and finds the text `Saved · <name>`; another case finds the error text.

## JOB 3 — Verification panel: market value + photo (B4, B5)

In `scanner_widgets.dart` → `ScannerMatchPanel`:
1. Layout: keep the current header (name, set · number, artist/rarity). Replace the tiny 64-px card + 44-px "Your scan" with a **row of two images**, each about 100 px wide, aspect ratio 0.716, rounded corners 8, labelled under the image in `AppTheme.caption`: left **"Your scan"** (the captured photo), right **"Matched"** (the `CardFace` of the matched card). Keep `foilIntensity: 0`. The matched `CardFace` must use `offlineOnly: false` (scannerConfirm exception).
2. If `capturedPhoto == null` (capture failed): show only the matched image, centered, and no "Your scan" label. Do not leave an empty box.
3. Market value line, three states, same text style as now:
   - loading → `Market value: loading…`
   - value present → `Market value: $12.34` (2 decimals)
   - missing or failed → `Market value: not available`
   None of these states may disable **Add to collection** or **Scan next**.
4. If the matched image fails to load, `CardFace` already falls back to the card-back placeholder; verify this by reading `_networkImage` in `card_face.dart`. If it has no loading/error handling, do NOT redesign it; just confirm and report.
5. Keep the panel's height reasonable on a small phone (360×640). It must not overflow: run the widget test at that size.
6. In `scanner_screen.dart`, fix B4 in `_loadPanelPrice`: capture `final requestedId = card.id;` at the start; after the `await`, `if (!mounted || _activeArtResult?.result.best?.id != requestedId) return;`. Wrap the call in `.timeout(const Duration(seconds: 8))` and treat a timeout like "not available". Also pass `gaplessPlayback: true` and an `errorBuilder` (returns `SizedBox.shrink()` or a small `CardBack`) to the `Image.memory` that builds `capturedPhoto`.

**Done when:** widget tests in `test/scanner_widgets_test.dart` (extend the existing ones, do not delete them) prove: (a) with `priceLoading: true` the text `Market value: loading…` shows and both buttons are enabled; (b) with `marketUsd: 12.5` the text `Market value: $12.50` shows; (c) with `marketUsd: null, priceLoading: false` the text `not available` shows; (d) with a `capturedPhoto` both labels "Your scan" and "Matched" are found; (e) with `capturedPhoto: null` the "Your scan" label is absent; (f) `saving: true` disables both buttons and the button reads `Saving…`; (g) no overflow at 360×640 (test completes without a RenderFlex error).

## JOB 4 — Preview on add, browse stays locked (B6)

1. `_showResultSheet` in `scanner_screen.dart`: set `offlineOnly: false` on all `CardFace` widgets as described in B6, and fix the "Scan next" action there as described in B6.
2. Confirm that `AddCardScreen` with `initialCard` shows the card image and name for an **unowned** card (it uses `CardAccessContext.addFlow`). Do not change it unless it is broken.
3. Confirm that nothing else uses `CardAccessContext.scannerConfirm` or `addFlow` (search the repo and list every use). Do not add new uses outside the scanner result panel, the scanner alternatives sheet, and `AddCardScreen`.
4. Do not edit Browse, `LockedCardTile`, or `card_detail_screen.dart`.

**Done when:** existing tests `locked_card_tile_test.dart` and `ownership_service_test.dart` still pass unchanged, and `grep -rn "scannerConfirm\|addFlow" lib/` shows only the policy file, the scanner files and `add_card_screen.dart`.

## JOB 5 — Final checks

1. `flutter analyze` → no new warnings.
2. `flutter test` → all tests pass; report the total count.
3. Do NOT edit the tests in `scan_controller_test.dart`, `scanner_calibration_test.dart`, `art_recognition_calibration_test.dart`, `scan_replay_test.dart`, `scanner_linoone_regression_test.dart`. If one fails, you broke the recognition path: revert your last change and try again.
4. After everything passes, move this prompt file to `prompt/done/` (that is where earlier prompts live).

## Final report (required)

Reply with: which of B1–B6 were real (and which were already fine), the list of files changed, test counts, the result of the `grep` in Job 4, and anything you did not finish. Then give this manual checklist for the owner to test on a phone:

1. Scan a card → the panel shows name, **Your scan** next to **Matched**, and a market value (or "loading…", then a value or "not available").
2. Turn on airplane mode, scan a card → panel still opens; the value says "not available"; **Scan next** still works.
3. Tap **Scan next** once → the button shows "Saving…", a "Saved · <name>" pill appears, the scanner resets and is ready for the next card. Open the collection: the card is there with **1** copy.
4. Tap **Scan next** many times quickly → the collection shows only **+1** copy.
5. Scan an unowned card that is not downloaded → in the alternatives list, the images are visible (not card backs).
6. Open Browse → unowned cards are still locked tiles; the card you just saved is unlocked.

## Do NOT

- Rebuild the panel or the scanner from scratch, or rename existing public widgets/props.
- Save more than one copy per tap, or save a card the user did not scan.
- Make saving wait for the price or the image.
- Touch Browse, card detail, the catalog DB, SQL, or the recognition code.
- Introduce new colors, new fonts or Material-style widgets.
- Commit anything.
