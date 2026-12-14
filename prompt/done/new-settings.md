TASK: Update the Cardex Flutter app with the 4 changes below. Do them one
section at a time, in order. After each section run `flutter analyze` and fix
problems before moving on.

BEFORE YOU CODE
1. Search the whole project and list every file related to: add-card flow,
   card variants, card detail screen, pricing (service, models, widgets,
   settings), settings screen, theme, pack download, offline images.
2. Show me that list, then start. Do not guess file names.

=====================================================================
SECTION 1: ADD CARD FLOW - SHOW ALL VARIANTS, LOCK THE UNOWNED ONES
=====================================================================
Variants means everything the catalog/model supports for that card: Normal,
Holo, Reverse Holo, First Edition, and special treatments (Poké Ball, Master
Ball, etc.).

1. When adding a card, show ALL of its available variants as a list/grid of
   tiles.
2. Each variant has two states:
   - OWNED: shows the variant's real image and its variant name.
   - LOCKED (not owned): shows ONLY the shared CardBack widget (or the
     placeholder if CardBack does not exist yet), a lock badge, and the
     variant NAME as a label. Nothing else.
3. For a LOCKED variant, the app must NOT:
   - fetch its image (no network request, no cache read, no precache)
   - fetch or show any price
   - show detailed metadata (artwork, rarity detail, notes, any extra fields)
   This is a data rule, not just a UI rule: the variant's image URL and price
   must not even be loaded into the widget. Check this with the debug log:
   print every network request and confirm none are made for locked variants.
4. Tapping a LOCKED tile opens a confirm dialog: "Add {variantName} to your
   collection?" On confirm, mark it OWNED, save to the database, and only then
   load its image.
5. The user can only select/add/edit variants that are OWNED or just
   unlocked this way.
6. If a card has only one variant, show that single tile as normal.

=====================================================================
SECTION 2: CARD DETAIL SCREEN - REMOVE PRICING
=====================================================================
1. Remove ALL price UI from the card detail screen: market price, price
   breakdown, trend, EUR/USD values, "updated" labels, price lookup buttons
   and loading/error states for prices.
2. Keep: card name, set, number, rarity, image, the variants the user OWNS,
   and collection status.
3. Do not show locked variants' details here (same rule as Section 1).
4. Remove imports and providers that become unused.
5. Do NOT remove pricing from other screens (the scanner result and running
   total). Leave them as they are, and tell me in the final report whether
   they still depend on the pricing service.

=====================================================================
SECTION 3: SETTINGS SCREEN
=====================================================================
A. REMOVE completely (UI, handlers, and unused code):
   - "Download pack"
   - "Delete offline images"
   - Pricing API configuration / pricing settings (API key fields, source
     pickers, etc.)
   If removing a control leaves a service with no callers, delete the dead
   code. If anything else still uses it, keep it and list it in the report.

B. ADD Dark Mode:
   - A switch in Settings: Light / Dark / System (three options preferred;
     minimum is a Light/Dark switch).
   - Apply it through MaterialApp: theme, darkTheme and themeMode.
   - Save the choice locally with the storage the app ALREADY uses
     (SharedPreferences or the SQLite settings table). Do not add a second
     storage system. Load it BEFORE the first frame so the app doesn't flash
     the wrong theme at startup.
   - Check every screen in dark mode: no unreadable text, no hardcoded
     white/black backgrounds. Fix hardcoded colors by using
     Theme.of(context).colorScheme.

C. ADD Profile section/screen:
   - Local only. No login, no account, no server.
   - Fields: display name, optional avatar (pick from gallery, saved in the
     app's own storage), and preferences (e.g. default variant when adding,
     currency display if the app still uses prices).
   - Save locally. Show the display name in Settings as the entry's subtitle.

D. ADD "Legal & Terms" section/screen with these pages:
   1. Unofficial / fan-made notice, exact meaning: "Cardex is an unofficial,
      fan-made companion app. It is not affiliated with, endorsed, sponsored
      or approved by Nintendo, Game Freak, Creatures Inc., or The Pokémon
      Company. Pokémon and all related names, images and marks are trademarks
      of their respective owners."
   2. Terms of Use (short, plain language: provided as-is, no warranty, for
      personal use, card values are indications only, not financial advice).
   3. Privacy Policy. It must be TRUE to how the app works:
      - collection and profile data are stored only on the device
      - no account and no analytics (verify that in the code; if there ARE
        analytics or crash reporting, say so instead)
      - the app contacts the card data service (TCGdex) to load card data and
        images, so those requests go over the internet
      - camera is used only to scan cards; images are processed on-device
        (verify this too)
   4. Open-source & data attribution:
      - TCGdex (card data and images)
      - pokemon-tcg-data (PokemonTCG, fallback data), if the project uses it
      - a button that opens Flutter's showLicensePage() for package licenses
   Write the text in a separate file, lib/legal/legal_texts.dart, as constants,
   so I can edit it later without touching widgets. Add the app version from
   package_info_plus ONLY if that package is already in pubspec.yaml.

=====================================================================
SECTION 4: TESTS AND CLEANUP
=====================================================================
1. Update every existing unit/widget test broken by these changes.
2. Add new tests:
   - locked variant renders CardBack + lock and does NOT call the image or
     price loader (use a fake/mock and assert zero calls)
   - unlocking a variant marks it owned and then loads its image
   - card detail screen has no price widgets
   - settings screen has none of the 3 removed items and has Dark Mode,
     Profile and Legal & Terms
   - dark mode choice persists (set, recreate the app, check it)
   - legal screen contains the "not affiliated" text
3. Run `flutter analyze`: zero new warnings.
4. Run `flutter test`: all pass. If a test fails, fix the cause. Do not
   delete a test just to make it pass, and do not skip tests.
5. Run `./build.sh` and confirm the release APK still builds and opens.

DO NOT
- Do not touch the scanner/OCR code.
- Do not change unrelated screens or layouts.
- Do not add new packages if an existing one can do the job. If you must add
  one, tell me which and why.
- Do not invent legal text beyond what is described above.

WHEN DONE, report:
- every file you changed, added or deleted
- confirmation that no network request is made for locked variants (and how
  you checked)
- whether the scanner result / running total still use the pricing service
- the test results (analyze, test, build)
- anything you could not verify

after this is done, move this file to cardex/prompt/done/