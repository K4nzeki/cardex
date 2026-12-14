# TASK PROMPT: Cardex — show a card BACK on locked Browse tiles

You are working in the Flutter project **Cardex** (repo root = folder with `pubspec.yaml`, Android only). Do the jobs **in order**. After every job run its "Done when" check. After every Dart change run `flutter analyze`. Do not refactor unrelated code. Do not commit anything.

## What we are building
In the Browse tab, cards the user does NOT own are "locked". Today a locked card shows a lock icon and the collector number. Change it: **a locked card shows the BACK of that card**, with a small lock badge and (optionally) the collector number. Owned cards are unchanged. Which back to show depends on the card's set (and in a few cases on the single card).

## Prerequisite (check first)
The "owned cards only in Browse" feature must already exist: `lib/core/card_access_policy.dart`, `LockedCardStub`, `LockedCardTile`, `lib/services/ownership_service.dart`. If any of these is missing, STOP and report; do not rebuild them.

## Owner's notes about backs (NOT verified; do not assume they are correct)
- International back: every English (and most Western-language) card since Base Set (January 1999) uses the same navy-blue Poké Ball back, unchanged today.
- Japanese backs: Japan used a "Pocket Monsters Card Game" back, then switched to a different design around July 2001; the Japanese back is a separate design from the international one.
- Exceptions with unique backs: Trainer Deck A/B, Ancient Mew, and the yearly World Championship Decks.
- TCG Pocket (the mobile game) cards also have their own back design.
The mapping must be **data-driven and checked against the real catalog** (JOB 1). Do not hard-code assumptions that the catalog does not support.

## Decisions already made (follow them)
- **Default back = `international`.**
- Back keys: `international`, `japanese`, `pocket`, `trainer_deck`, `ancient_mew`, `worlds_deck`. Add other keys only if the catalog data clearly needs one, and report it.
- Mapping rules live in ONE file `lib/core/card_back_rules.dart`, evaluated in this order, first match wins: (1) card-id overrides, (2) expansion-id rules, (3) series/name rules, (4) default.
- **Back images are supplied by the owner** as files in `assets/card_backs/<key>.webp` (about 245×342 px, portrait 63:88, each under 60 KB). **You must NOT download card-back images from the internet and must NOT invent or fabricate image files.** Until the owner adds them, the app draws a simple **vector placeholder back** per key in code (distinct colors, e.g. navy for `international`) so everything works now.
- Backs are **bundled assets, never downloaded**. They do not depend on the network or on the user's ownership.
- A back image carries NO card-specific data (same image for every card in the group). The tile still must not contain the card's name, image, rarity, HP, types, price or illustrator.
- Tapping a locked tile keeps the existing behavior (the "Locked — add or scan this card to unlock it" sheet). Show the back image in that sheet's header too.

## Rules (do not break these)
1. Do NOT change the catalog DB, `tools/build_card_catalog.py`, the matcher's SQL, existing column names, or the visibility policy.
2. `LockedCardTile` still must not accept a `CardModel`. It takes a `LockedCardStub` (id, expansionId, localId) and a resolved back key.
3. Back lookup must be **synchronous at build time** (a `Map<expansionId, backKey>` built once at startup from the expansions list plus a small `Map<cardId, backKey>` of overrides). No per-tile database query.
4. A missing asset or a decode error must NEVER crash or show an empty box: fall back to the vector placeholder for that key.
5. Performance: Browse grids show many tiles. Load each back asset ONCE and reuse it (precache or a shared `ImageProvider`), use `cacheWidth` appropriate for the tile size, and `gaplessPlayback: true`. Do not decode the same asset per tile.
6. Before using any Flutter API you are unsure of (for example listing assets / `AssetManifest`), read the Flutter docs or SDK source. Do not guess method names.
7. If a step is blocked after TWO honest fix attempts, STOP and report exactly what failed.

---

## JOB 0 — Read first, change nothing
Print a 10-line summary of: `card_access_policy.dart`, `LockedCardStub`, `LockedCardTile` (where it is built and its size/aspect), the Browse screens that build tiles, the locked sheet, `ExpansionModel` and the matcher's `expansions()`, `pubspec.yaml` assets section, and `AppTheme`. State yes/no that all prerequisites exist.
**Done when:** the summary is printed.

## JOB 1 — Inspect the catalog and decide the mapping (report, then implement)
Write a throwaway script `tools/list_expansions.py` (read-only, sqlite3) that prints every expansion: `id`, `name`, `series`, `set_code`, `release_date`, `card_count_official`, and the number of cards. Save the output to `tools/out/expansions.txt` (git-ignored).
Then search the catalog and print what you find for each of these questions (use plain SQL `LIKE` on names and series; show the matching expansion ids and names):
1. Which expansions are **TCG Pocket** sets (series or id pattern)? List them all.
2. Which expansions or cards look like **World Championship decks** (names containing "World Championship", "Worlds", "WCD", or similar)?
3. Which expansions look like **Trainer Deck A/B** (names containing "Trainer Deck")?
4. Which card(s) are **Ancient Mew**? Print id, name, expansion.
5. Does the catalog contain any **Japan-exclusive** expansions (anything marked Japanese, or an id/name pattern that clearly is not the English release)? If the catalog is English-only, say so.
Print a proposed mapping table (expansion or card → back key). **Do not guess:** if a question has no matches, say "no matches" and leave that rule empty but present. Do not invent matches.
**Done when:** the printed report exists and your proposed mapping is shown with the evidence for each rule.

## JOB 2 — Rules and resolver (pure Dart)
1. `lib/core/card_back_rules.dart`:
   - `const kDefaultBackKey = 'international';`
   - `cardIdOverrides`: `Map<String, String>` (e.g. the Ancient Mew card id from JOB 1).
   - `expansionIdRules`: `Map<String, String>`.
   - `patternRules`: an ordered list of `(key, RegExp series, RegExp name)` (case-insensitive) for groups like Pocket and World Championship decks.
   Fill them ONLY with what JOB 1 proved. Add a comment above each rule with the evidence (the matching ids/names).
2. `lib/core/card_back_resolver.dart`: `CardBackResolver.init(List<ExpansionModel>)` builds the lookup once; `String backKeyFor({required String cardId, required String expansionId})` is synchronous and never throws; unknown expansion → default key.
3. Unit tests: the default case; each rule type with synthetic expansions; override beats expansion rule; expansion rule beats pattern rule; an unknown expansion id → international; `init` with an empty list → everything international.
**Done when:** tests pass, and a test that loads the REAL catalog expansions prints how many expansions map to each key (the counts must be consistent with the JOB 1 report).

## JOB 3 — Back widget, assets folder, placeholder painter
1. Create `assets/card_backs/.gitkeep` and register `assets/card_backs/` in `pubspec.yaml` (Flutter fails the build if a declared directory is missing; make sure `flutter build apk --debug` still works with only the `.gitkeep`).
2. Create `assets/card_backs/README.txt`... **No**: do NOT put a README in the assets folder (it would be bundled). Put the instructions in the project `README.md` section (JOB 5).
3. `lib/widgets/card_back_face.dart`: `CardBackFace({required String backKey, ...})`.
   - Tries the asset `assets/card_backs/<backKey>.webp` once per key (cache the result in a static map: found / not found). If found, `Image.asset` with `fit: BoxFit.cover`, `gaplessPlayback: true`, a sensible `cacheWidth`.
   - If not found or error, draw `CardBackPlaceholderPainter(backKey)`: rounded rectangle with the same corner radius as the existing card tiles, a color per key (navy for `international`, a distinct colour for each other key), and a simple centered circle motif. It must look like a card back, not an error.
   - Same aspect ratio (63:88) and corner radius as the existing tiles; it must scale to any tile size.
4. Use `ExpansionModel`/resolver data only through `CardBackResolver`; the widget itself takes only a key.
**Done when:** widget tests: (a) with no asset present, the placeholder is drawn with no exception for every key; (b) unknown key → placeholder for the default; (c) the widget has the correct aspect ratio.

## JOB 4 — Use the back in locked tiles
1. In `LockedCardTile`: replace the lock-only face with `CardBackFace(backKey: resolver.backKeyFor(cardId: stub.id, expansionId: stub.expansionId))`. Overlay a small lock badge (bottom corner, semi-transparent circle with a lock icon). If `kShowLockedCardNumber` is true, overlay the collector number in a small pill; otherwise no text at all.
2. The locked sheet shows the same back at a larger size in its header, with the existing text and buttons unchanged.
3. Initialize the resolver at app start, after the expansions are loaded and before the first Browse screen builds. If `init` has not completed, tiles use the default back (never block, never crash).
4. Precache the back assets once at startup (only the keys that appear in the loaded expansions).
**Done when:** widget tests prove: (a) a locked tile renders `CardBackFace`, a lock badge, and (if enabled) the number; (b) the widget tree contains NO text equal to the card's name and no network image; (c) for a card whose expansion maps to `pocket`, the tile uses the `pocket` key; (d) for the Ancient Mew override card (if JOB 1 found it), the tile uses `ancient_mew`; (e) when the user owns the card, the full normal tile is shown instead of the back; (f) after `OwnershipService.onAdded(id)` the tile switches from the back to the full card without a restart.
Also run a performance sanity check: scroll a Browse grid of 200 locked tiles in a widget test with `tester.pumpAndSettle()`; the same back asset/painter must not be rebuilt per tile (count loads or use a simple static counter in a test).

## JOB 5 — README and owner instructions
Add a "Card backs" section to `README.md`:
- Which file names the owner must add under `assets/card_backs/` (`international.webp`, `japanese.webp`, `pocket.webp`, `trainer_deck.webp`, `ancient_mew.webp`, `worlds_deck.webp`), size guidance (about 245×342 px, portrait, under 60 KB each, WebP).
- That until a file exists, a vector placeholder is shown.
- That the app never downloads backs.
- How to change the mapping (edit `card_back_rules.dart`; where to see the catalog's expansions: `tools/list_expansions.py`).
- An honest note: because some cards have their own unique back, a locked tile for such a card reveals which kind of card it is.

## Final report (required)
Reply with: commands run and key output; test counts; the JOB 1 report summary (which rules matched what, which had no matches); how many expansions map to each back key in the real catalog; whether the catalog has any Japan-exclusive sets; which back image files are still missing for the owner to supply; and anything not finished. Include a manual checklist: (1) empty collection → Browse shows backs (navy placeholder for most sets); (2) a TCG Pocket set shows the `pocket` back; (3) add a card from Add Card → its Browse tile switches from the back to the real card; (4) drop a real `international.webp` into `assets/card_backs/`, rebuild → locked tiles use it; (5) scroll a big set quickly → no jank.

## Do NOT
- Download or fabricate card-back images.
- Put any card-specific data (name, art, rarity, price) on a locked tile.
- Change the visibility policy, the ownership service, the catalog DB, or the build scripts.
- Run a database query per tile.
- Bundle a README or any non-image files in `assets/card_backs/` except `.gitkeep`.
- Assume the owner's notes about back designs or dates are correct; follow the catalog data.
- Commit anything.