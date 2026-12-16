# TASK PROMPT: Cardex — redesign "Add card" + "Scan card" UI and fix unreadable dark mode

You are working in the Flutter project **Cardex** (repo root = folder with `pubspec.yaml`, Android, `cupertino_ui` widgets).
Do the jobs **in order**. After every job run its "Done when" check. After every Dart change run `flutter analyze`.
Do not refactor unrelated code. Do not commit anything. Do not ask questions; follow the decisions below.

## What the owner wants (plain words)

1. The **Add card** screen and the **Scan card** screen look bad. Redesign them so they look like the reference prototype.
2. In **dark mode the letters cannot be seen**. Fix it.
3. **Do NOT touch Browse.** Not one line.

## The reference (LOOK AT IT, do not only read its code)

Reference file: `cardex_pok_vault_apple_ios_18_hig_prototype.html` (an iPhone-style HTML prototype, light + dark).
Three screenshots of it are provided next to this prompt. **Open and look at each image before writing any code:**

- `ref/ref_scanner.png` — the scanner screen (black, yellow corner brackets, blue scan line, one big blue button, "Cancel" link).
- `ref/ref_add_light.png` — the add/confirm sheet in LIGHT mode (card art left, name/price right, "SELECT VARIANT" pills, blue "Add to Vault" + white "Close").
- `ref/ref_add_dark.png` — the same sheet in DARK mode (everything readable: white text on `#1C1C1E`, pills `#2C2C2E`).
- `ref/ref_collection_light.png` — extra context for spacing, large title, and the blue/glass button dock.

If you cannot see images, say so in your report and continue with the token table below.
You may also render the HTML yourself: open it in a browser and use the buttons at the top (moon = dark mode, "Collection" tab → "Scan card" and "+ Add"). If the Tailwind CDN is blocked in your sandbox, run `npm i tailwindcss@3.4.17` and build the CSS with `npx tailwindcss -c tailwind.config.js -i in.css -o out.css` (config: `darkMode:'class'`, content = the HTML file) and inject `out.css` into the page.

### Design tokens taken from the reference (use these exact values)

| Thing | Light | Dark |
|---|---|---|
| Screen background | `#F2F2F7` | `#000000` |
| Card / sheet / group surface | `#FFFFFF` | `#1C1C1E` |
| Elevated surface (pills, secondary buttons, inputs) | `#FFFFFF` on `#F2F2F7` sheet | `#2C2C2E` |
| Primary action blue | `#007AFF` | `#0A84FF` |
| Secondary text / labels | `#8E8E93` | `#8E8E93` |
| Primary text | `#000000` | `#FFFFFF` |
| Hairline divider (0.5 px) | `rgba(60,60,67,0.14)` | `rgba(84,84,88,0.38)` |
| Scanner bracket yellow | `#FFD60A` | `#FFD60A` |
| Scan line blue | `#0A84FF` | `#0A84FF` |
| Success green | `#34C759` | `#30D158` |

Shapes and type (reference):
- Large screen title: 32 px, weight 700, letter-spacing about -0.9 px. Small uppercase eyebrow above it: 11 px, weight 700, letter-spacing about +0.9 px, color `#8E8E93`.
- Section label ("SELECT VARIANT"): 11 px, weight 600, uppercase, letter-spacing about +0.9 px, `#8E8E93`.
- Card name 20 px bold; rarity 13 px `#8E8E93`; price 18 px bold, action blue, tabular figures; dex/set code 11 px monospace `#8E8E93`.
- Primary button: height 48–50, radius 15–16, action-blue fill, white 15 px semibold text. Secondary button: same size, surface fill, primary text. Pills: radius 999, 12.5 px semibold, padding about 12×6; selected = blue fill + white text; unselected = surface fill + primary text.
- Groups/cards radius 14; bottom sheet top radius 28 with a 36×4 grab handle; card art radius 14 with a soft shadow.
- Press feedback: scale to 0.965 for about 200 ms (optional; skip if it needs a new package).

**Decision:** the two redesigned screens use the reference's iOS blue (`#007AFF` / `#0A84FF`) for primary actions, not the app's indigo. Add it as a NEW token (`AppTheme.actionBlue`, dynamic light/dark). Do NOT change `AppTheme.brandIndigo` or any existing token value (Browse depends on them).

## Root cause of the dark-mode bug (already investigated — do not re-investigate)

`lib/core/app_theme.dart` defines colors such as `AppTheme.surface`, `AppTheme.textPrimary` (= `CupertinoColors.label`), `AppTheme.separator`, `AppTheme.brandIndigoMuted` as **`CupertinoDynamicColor`**. A `CupertinoDynamicColor` only switches to its dark value when it is **resolved with a `BuildContext`**. Flutter does NOT resolve it automatically inside `TextStyle`, `BoxDecoration`, `Icon`, or `Container(color:)`. A repo-wide search finds **zero** uses of `resolveFrom` / `CupertinoDynamicColor.resolve` in `lib/`. So text styled with `AppTheme.title`, `AppTheme.body`, `AppTheme.caption`, `AppTheme.subhead`, `AppTheme.heading`, or `TextStyle(color: AppTheme.textPrimary)` paints with its **light** value (black) even in dark mode. Black text on the black dark background is invisible. Surfaces drawn with `BoxDecoration(color: AppTheme.surface)` stay white in dark mode.

Second cause: `ElementColors` (pastel type tints such as `element.card`) are light-only colors, but text on top of them uses the dynamic primary text color. In dark mode that becomes white text on a pastel background (unreadable).

Third cause: `scanner_widgets.dart` uses fixed pastel fills (`0xFFFFF3C4`, `0xFFDDF7EC`, `0xFFDFF9FC`, `0xFFE2F6EA`) for badges, which clash with dark surfaces.

## Rules (do not break these)

1. **Do NOT edit** `lib/screens/browse_screen.dart`, `lib/widgets/locked_card_tile.dart`, `lib/widgets/variant_tile.dart`, `lib/widgets/skeleton_card.dart`, or any file that only Browse uses. **Do NOT change the value of any existing `AppTheme` color or text style** (that would change Browse). You may ADD new members. Browse must look pixel-identical before and after in light mode (a golden test proves it, see Job 6).
2. Do NOT change behavior. Search, variant choice, quantity, custom value, the add/save logic, scanner recognition, `ScanController`, the detector/art-matcher/fingerprint code, and the Scan next / save flow must work exactly as before. This task changes **layout, styling and colors only**.
3. If a prompt from `prompt/` that touches the scanner panel (for example `scanner-scan-next-verify.md`) was already applied, KEEP its behavior: Saving…/Saved states, the saved toast, the "Your scan" + "Matched" images, market value line. Restyle them; do not remove or rename props of `ScannerMatchPanel`.
4. Never hide data by styling. Keep `CardAccessContext` usage as it is. Add card and the scanner result keep showing the card (they are the allowed exceptions).
5. No new packages. Use `cupertino_ui` widgets already used in these files. No Material widgets.
6. Every color used for text, icons, borders and backgrounds in the files you edit must be resolved for the current brightness (Job 1). No more bare `AppTheme.textPrimary` etc. in those files.
7. If a step is blocked after TWO honest attempts, STOP and report exactly what failed.

---

## JOB 0 — Look first, change nothing

1. View the four reference screenshots. Write 8 lines describing: scanner layout (top to bottom), add sheet layout, and what changes between light and dark.
2. Read: `lib/core/app_theme.dart`, `lib/screens/add_card_screen.dart` (all of it), `lib/screens/scanner_screen.dart` (the `build`, `_previewStack`, error/"Camera unavailable" view), `lib/screens/scanner_widgets.dart` (all of it), `lib/main.dart` (theme setup).
3. List every feature of Add card that must keep working (search box, live preview, variant pills, quantity stepper, custom value, warnings, Add button, anything else you find).
**Done when:** the 8-line description and the feature list are printed.

## JOB 1 — Dark-mode foundation (new files only + additive tokens)

1. Create `lib/core/app_colors.dart`:
   ```dart
   import 'package:cupertino_ui/cupertino_ui.dart';

   /// Resolves a (possibly dynamic) color for the current brightness.
   extension ResolveColorX on BuildContext {
     Color rc(Color c) => CupertinoDynamicColor.resolve(c, this);
   }

   /// Resolves the color inside a const TextStyle (e.g. AppTheme.title).
   extension ResolveStyleX on TextStyle {
     TextStyle r(BuildContext context) =>
         copyWith(color: CupertinoDynamicColor.maybeResolve(color, context));
   }
   ```
   (Check `CupertinoDynamicColor.maybeResolve` exists in the installed Flutter version; if not, use `color == null ? this : copyWith(color: CupertinoDynamicColor.resolve(color!, context))`. Read the SDK source, do not guess.)
2. In `app_theme.dart` ADD (do not modify existing members): `actionBlue` (`CupertinoDynamicColor.withBrightness(color: 0xFF007AFF, darkColor: 0xFF0A84FF)`), `groupedBackground2`-style tokens only if you really need them: `sheetBackground` (`F2F2F7` / `1C1C1E`), `elevatedSurface` (`FFFFFF` / `2C2C2E`), `hairline` (`0x24 3C3C43`-style light / `0x61 545458` dark), `systemGreenDyn` (`34C759` / `30D158`).
3. Note: `x.withValues(alpha: …)` on a dynamic color can lose the dark value. Always resolve FIRST, then apply alpha: `context.rc(AppTheme.surface).withValues(alpha: .92)`.
**Done when:** `test/app_colors_test.dart` pumps a `CupertinoApp(theme: AppTheme.cupertinoTheme(Brightness.dark))` and proves `context.rc(AppTheme.textPrimary)` is white-ish and `context.rc(AppTheme.surface)` is `0xFF1C1C1E`; in light theme it is black / white. Also proves `AppTheme.title.r(context).color` is the resolved color.

## JOB 2 — Add card screen redesign

File: `lib/screens/add_card_screen.dart` (plus a new `lib/widgets/` helper file if you want to extract small pieces). Keep all logic; rebuild the `build` layout to match `ref_add_light.png` / `ref_add_dark.png`:

1. **Background** `sheetBackground`-style (`F2F2F7` / `000000` for the page). Nav bar: transparent/page color, no border, blue back chevron + "Collection" in `actionBlue`.
2. **Header:** eyebrow `POKÉ VAULT` (11 px uppercase, secondary) + large title "Add card" (32 px / 700). Remove the long explanatory paragraph under the search box; replace it with ONE short line: `Try “Pikachu 025” or “Eevee 133/165”` in secondary text.
3. **Search field:** a single rounded field (radius 12, height 44, fill = elevated surface, hairline border, search icon, placeholder `Name and number, e.g. Pikachu 025`). Text must be readable in dark mode (resolve text, placeholder and icon colors). Keep `_searchController` and `_lookupCard`.
4. **Match preview card** (when a card is matched): a surface card (radius 14, hairline border, NOT the pastel element tint as the background). Left: card art 80×112, radius 14, soft shadow (keep the existing `CardFace` and its `ValueKey('add-preview-${card.id}')`). Right column: `#<number> • <SET CODE>` in 11 px monospace secondary; card name 20 px bold, max 2 lines; rarity 13 px secondary; price 18 px bold `actionBlue` tabular (keep the current price logic and its loading / not-available fallbacks). The element accent color may appear ONLY as a small 8-px dot or a 2-px left accent, never as the background behind text.
5. **Variants:** label `SELECT VARIANT` + wrap of pills exactly as in the reference (selected blue/white, unselected elevated-surface/primary text). Keep `availableVariants` and selection logic.
6. **Quantity / custom value / warnings:** put each in an inset group (surface, radius 14, hairline, 16 px padding, rows separated by 0.5-px dividers). Resolve the yellow warning and blue info boxes (lines with `darkColor`) the right way: `context.rc(...)`. Text on them must pass contrast in both modes.
7. **Bottom action bar:** pinned at the bottom inside `SafeArea`, with a blurred/translucent surface and a hairline top border. Primary button `Add to collection` (blue, 48 px, radius 15, full width minus the secondary), secondary `Cancel` (elevated surface). Disabled state = 40% opacity and no press. Keep the exact current add behavior.
8. Spacing: 16–20 px horizontal page padding, 12 px between groups, 24 px before the first section. No overflow on a 360×640 phone; the list must scroll and the action bar must stay visible with the keyboard open.
**Done when:** (a) widget tests in `test/add_card_screen_ui_test.dart` render the screen in light and dark at 390×844 and 360×640 with and without a matched card, no overflow exceptions; (b) in dark mode, `tester.widget<Text>(find.text('Add card')).style` resolved color is white-ish; (c) existing add tests still pass; (d) you generated golden/screenshot images (`flutter test --update-goldens` into `test/goldens/`) for light + dark and **looked at them** next to the reference screenshot. Describe any difference.

## JOB 3 — Scan card screen redesign

Files: `lib/screens/scanner_screen.dart` (UI part only: `build`, `_previewStack`, the "Camera unavailable" view) and `lib/screens/scanner_widgets.dart`. The scanner is always a dark, camera-first screen: use fixed white/black text on the camera area, exactly like the reference. Only the bottom result panel follows light/dark (Job 4).

1. **Top bar (replaces `ScannerModePill` placement):** left: a 8-px green pulsing dot + `ART RECOGNITION SCANNER` (12 px, weight 600, uppercase, letter-spacing, white 80%). Right: a 32-px circle close button (white 15% fill, `✕`/`CupertinoIcons.xmark`) that does `Navigator.pop`. Keep the "Mode: Art Recognition (Visual Match)" information but move it into a smaller caption under the top bar or drop it if it duplicates the title (report which).
2. **Viewfinder:** keep the existing `ScannerViewfinderPainter` and the detected-quad logic. Restyle the painter: card-shaped guide with 63:88 ratio and radius 22, thin white 20% border, **four yellow `#FFD60A` L-shaped corner brackets** (3 px stroke, 24 px arms, rounded), and a thin **blue `#0A84FF` scan line with glow** sweeping up/down while searching (reduce motion respected via `disableAnimations`). When the card is locked/recognizing, brackets snap to the detected quad as today.
3. **Hint text** centered inside the guide when no card is detected: small dashed card icon, `Position card in frame` (13 px semibold white), `Match by artwork, set and number` (11 px white 60%). Hide it once a quad is detected.
4. **Status badge** (`ScannerStatusBadge`): a dark frosted capsule (black 55% fill, white 12% border, white 12-px semibold text) with a small colored status dot (cyan = searching, amber = locking, green = capturing/recognizing/result). Remove the pastel fills.
5. **Capture control:** replace the small viewfinder icon button in the bottom-right with the reference's bottom block: a full-width blue button `Capture & Identify Card` (height 50, radius 16, `#0A84FF`, white 15 px semibold, shadow) and under it a `Cancel` text button (13 px, white 60%). The button keeps the same enabled/disabled logic as `ScannerCaptureButton` today (disabled = 40% opacity). Keep `ScannerCaptureButton`'s public constructor working (`onPressed`) so existing tests compile; you may restyle it into the big button.
6. While the result panel is visible, hide the bottom capture block (`AnimatedOpacity` + `IgnorePointer`) so they never overlap.
7. **Artwork callout** (`ScannerArtworkCallout`): same dark frosted style as the badge, with the similarity percent in white and a green check.
8. **Camera unavailable / error view:** black background, a centered icon, white title, secondary message, one blue `Back` button. All text readable.
9. Debug overlay (`_showDebug`) stays as is.
**Done when:** `test/scanner_widgets_test.dart` still passes (update only what is needed for the restyle, never delete a test); new tests render `ScannerStatusBadge` for every `ScanState` and find its text; golden/screenshot of the overlay on a black background was generated and **looked at** next to `ref_scanner.png`; recognition tests (`scan_controller_test`, `scanner_calibration_test`, `art_recognition_calibration_test`, `scan_replay_test`, `scanner_linoone_regression_test`) pass unchanged.

## JOB 4 — Scanner result panel (`ScannerMatchPanel`) in light + dark

Restyle only. The panel is the bottom sheet that shows the match.
1. Background `sheetBackground`-style resolved color, top radius 28, 36×4 grab handle (resolved `hairline`/secondary color), soft shadow.
2. Text: name 20 px bold, `setName · #number` 13 px secondary, rarity/artist 12 px secondary, market value 18 px bold `actionBlue` tabular. Every one resolved with `context`.
3. Confidence chip: replace the fixed pastel chip with resolved dynamic colors (light: pale green/amber with dark text; dark: green/amber at 20% alpha with light text). Text must have contrast ≥ 4.5:1 in both modes.
4. Info box ("Searching database by illustration…"): use `elevatedSurface`, resolved text. Keep it short or remove it if the reference-style panel is cleaner without it (report which).
5. Buttons: `Add to collection` = blue primary, `Scan next` = secondary (elevated surface, primary text); disabled/Saving…/Saved states keep working.
**Done when:** widget tests render the panel in light and dark at 360×640 and find: the card name, the market value line, both buttons; no overflow; screenshots looked at.

## JOB 5 — Dark-mode sweep of the OTHER non-Browse screens

The owner reported unreadable letters in dark mode. Fix the same bug in these files only: `lib/screens/collection_screen.dart`, `lib/screens/card_detail_screen.dart`, `lib/screens/settings_screen.dart`, `lib/screens/legal_screen.dart`, `lib/main.dart` (tab bar text/icons).
- Do ONLY a color-resolution fix: wrap bare `AppTheme.x` colors used in `TextStyle`, `Icon`, `BoxDecoration`, `Container(color:)`, `Border` with `context.rc(...)` / `.r(context)`. No layout or behavior changes in these files.
- If a file also draws text on a pastel element tint, give that text a fixed dark color (`#1C1C1E`) when the pastel is shown in dark mode, or swap the pastel for a dark-mode tint (`accent` at 18% alpha over the dark surface).
- `browse_screen.dart`, `locked_card_tile.dart`, `variant_tile.dart`, `skeleton_card.dart` are NOT touched. List in your report any Browse text that is still unreadable in dark mode, so the owner can decide later.
**Done when:** the grep check in Job 6 is clean for every file you edited.

## JOB 6 — Prove it

1. `flutter analyze` → no new warnings.
2. `flutter test` → all pass; report the count.
3. **Grep check** (must print nothing for the edited files): `grep -nE "AppTheme\.(textPrimary|textSecondary|textMuted|surface|surfaceAlt|background|backgroundAlt|separator|brandIndigoMuted|label|secondaryLabel|tertiaryLabel)" <each edited file>` → every hit must be inside `context.rc(...)`, `.r(context)`, or a `CupertinoPageScaffold/CupertinoNavigationBar` `backgroundColor:` (those widgets resolve it themselves). Explain any remaining hit.
4. **Browse unchanged:** run `git diff --stat` and confirm `browse_screen.dart`, `locked_card_tile.dart`, `variant_tile.dart`, `skeleton_card.dart` and every existing value in `app_theme.dart` are untouched (only additions). Existing `locked_card_tile_test.dart` must pass unchanged.
5. Produce 6 screenshots/goldens (light + dark): Add card empty, Add card with a matched card, Scanner overlay, Scanner result panel. **View them.** For each dark one, state whether every letter is readable.

## Final report (required)

Reply with: commands run and key output; test counts; the 6 screenshots you viewed and what you saw; the list of files changed; the result of the grep check and the `git diff --stat`; any Browse text you saw that is still unreadable in dark mode (not fixed on purpose); anything not finished.
Owner's manual checklist (on a phone): (1) Settings → Dark → open Add card → title, search text, card name, price, variants, buttons are all readable; (2) search "Pikachu 025" → preview card readable, Add works exactly as before; (3) open Scan card → black screen with yellow corner brackets, blue line, big blue Capture button; (4) scan a card → the result panel is readable in dark and in light, market value shows, Scan next saves once; (5) switch to Light → both screens still look clean; (6) open Browse → looks exactly as before.

## Do NOT

- Touch Browse files or change any existing `AppTheme` value.
- Change scanner recognition, `ScanController`, the database, search logic, or the add/save logic.
- Use `Opacity`/blur to hide locked data, or add Material widgets or new packages.
- Use bare dynamic colors in edited files (always resolve with `context`).
- Put text on a light pastel background in dark mode without fixing its color.
- Commit anything.
