# TASK PROMPT (v2): Cardex — store Pokémon data + cards as a bundled catalog

You are working in the Flutter project **Cardex** (repo root = folder with `pubspec.yaml`). Do the jobs **in order**, verify each, run `flutter analyze` after each. Do not refactor unrelated code.

## How data and cards MUST be stored (copy this existing design, don't invent another)

The project already stores its Pokémon catalog like this. Follow it exactly:

1. **One bundled SQLite file:** `assets/database/card_catalog.db`, plus `assets/database/card_catalog.version` (a plain-text number, written by the build script as `time.time_ns()`). Both are already listed in `pubspec.yaml` via `- assets/database/`.
2. **Built by a script:** `tools/build_card_catalog.py` pulls everything from TCGdex (`https://api.tcgdex.net/v2/en`: `/sets`, `/cards`, `/cards/{id}`), writes to a temp file, then atomically replaces the `.db` and `.version`. Run it with: `python3 tools/build_card_catalog.py --output assets/database/card_catalog.db --workers 8`. Needs `numpy` and `Pillow`.
3. **Schema (already defined in the script's `create_schema`, do not change column names):**
   - `expansions(id, name, series, release_date, card_count_official, symbol_url, logo_url)`
   - `cards(id, name, name_key, set_name, local_id, local_id_key, rarity, variants, image_url, category, sub_types, hp, expansion_id, illustrator, phash, dhash, histogram)`
   - `card_ngrams(card_id, gram)` for typo-tolerant name search
   - `name_key` = normalized name; `local_id` = printed collector number (e.g. `025`); `local_id_key` = number with leading zeros stripped, lowercased (`25`).
4. **Cards (the pictures) are NOT bundled as files.** Each card row stores `image_url` (TCGdex CDN, `.../high.webp`); the app shows it with `Image.network`. Only tiny perceptual fingerprints (`phash`, `dhash`, `histogram`) of each card's art are stored, used by the scanner to match photos.
5. **Loaded at runtime** by `lib/data/db/card_catalog_database.dart`: on first launch (or when `.version` changes) it copies the asset DB into the app's databases folder and opens it **read-only**. Queries go through `CardCatalogDatabase` and `lib/data/db/card_catalog_matcher.dart`.
6. **Git LFS:** `*.db` and `*.onnx` are LFS-tracked (`.gitattributes`). The committed `.db` may be a ~130-byte LFS pointer, not real data. Before building/testing run `git lfs pull --include="assets/database/*.db"`, or regenerate it with the script. Never edit the `.db` by hand.

**Do NOT** create `assets/cards/`, per-card image files, a `cards.json`, or a second database. (The older design used those; it's replaced by the above.)

---

## JOB 1 — Rebuild the catalog so it contains ALL Pokémon cards

1. Run `python3 tools/build_card_catalog.py --output assets/database/card_catalog.db --workers 8`.
   - First test with a quick dry check: confirm TCGdex returns cards (`curl -s https://api.tcgdex.net/v2/en/cards | head -c 300`).
2. The script fails loudly if any card fails; if it fails, re-run (it's all-or-nothing). Don't weaken the failure check.
3. Verify with `sqlite3 assets/database/card_catalog.db`:
   - `SELECT COUNT(*) FROM cards;` should equal the count TCGdex lists (`curl -s https://api.tcgdex.net/v2/en/cards | python3 -c "import sys,json;print(len(json.load(sys.stdin)))"`).
   - `SELECT COUNT(*) FROM cards WHERE image_url='';` should be 0 (report any that aren't).
   - `SELECT COUNT(*) FROM cards WHERE phash IS NULL;` — report this number (cards with no artwork to fingerprint).
   - `SELECT COUNT(*) FROM expansions;` > 0.
4. Confirm `card_catalog.version` changed.

**Add a Pokémon type column** (needed for the theme in Job 3): in `create_schema` add `types TEXT` (JSON list, e.g. `["Fire"]`) to `cards`; in `fetch_card` read `detail.get("types")`; add it to the `INSERT`. Rebuild. Trainer/Energy cards may have NULL types.

**Done when:** counts above check out and `flutter test` still passes.

---

## JOB 2 — Photos connected in browsing

1. Find the screen(s) that call `CardCatalogDatabase.queryCatalogCards` (browse / pokédex — start with `lib/features/pokedex/pokedex_screen.dart`).
2. Every card tile must show its photo from `image_url` with `Image.network`, a loading placeholder, and an `errorBuilder` fallback icon. Use `cacheWidth` (~360) on grid thumbnails so memory stays low.
3. Use paging (`limit`/`offset` already exist). Never load all cards at once.
4. Show on each tile: name, set name, collector number (`local_id`), rarity.

**Done when:** scrolling the browse grid shows real card images from at least 3 different sets, with no crash on an offline/failed image.

---

## JOB 3 — Theme (`AppTheme`) and apply it to browse

This version has no `AppTheme`. Create `lib/core/app_theme.dart` with `abstract final class AppTheme` and these exact values (`#RRGGBB` → `Color(0xFFRRGGBB)`):

- Background `#F8F7F3` (alt `#F5F4F0`); brand primary / buttons / banner `#4138C2`.

| Type | tint | accent |
|---|---|---|
| Lightning / Electric | `#FDF4C8` | `#D89B1E` |
| Grass | `#E1EEDB` | `#4F8A4B` |
| Fire | `#F8E3D5` | `#D66031` |
| Water | `#DFE9FB` | `#3F72AF` |
| Psychic | `#EDE4F8` | `#7E4EAC` |
| Fighting | `#F6DFD7` | `#B84A27` |
| Darkness / Dark | `#E2E4E9` | `#3C4252` |
| Metal / Steel | `#E5EAEF` | `#526475` |
| Dragon | `#F5EBD6` | `#A87928` |
| Fairy | `#FCE4EC` | `#C24B74` |
| Colorless / Normal | `#ECEAE4` | `#68645B` |
| Bug | `#ECF2D8` | `#6C8228` |
| Poison | `#F1E3F5` | `#864399` |
| Ground | `#F5E8D5` | `#A66D29` |
| Rock | `#EDE5DC` | `#7A6248` |
| Ghost | `#E5E3F6` | `#5950A6` |
| Ice | `#DFF3F6` | `#2E8B9A` |
| Flying | `#E6ECFA` | `#4E6BB5` |

Name constants `<type>Tint` / `<type>Accent`. Add `static ({Color tint, Color accent}) typeStyle(String? type)` that lowercases, maps aliases (`electric`→lightning, `dark`→darkness, `steel`→metal, `normal`→colorless), and returns Colorless for null/unknown. Read the first entry of the card's `types` JSON to choose the style.

Apply it in the **browse screen only** (background, buttons/banner, tile tint + accent). Other screens keep their current look unless the user asks.

**Done when:** `test/app_theme_test.dart` asserts 3+ types return the exact hex values, and browse tiles are tinted by type.

---

## JOB 4 — Data accuracy + search by Name, Set code, Collector number

1. Write `tools/verify_catalog.py`: pick ~100 random cards from the `.db` and compare `name`, `set_name`, `local_id`, `rarity`, `expansion_id` with live `GET /cards/{id}`. Print every mismatch. Fix the build script, not the data.
2. **Set code:** the DB has `expansion_id` (e.g. `sv03.5`) but users type codes like `MEW`. If TCGdex gives the set abbreviation (`/sets/{id}` → `abbreviation.official`), add `set_code TEXT` to `expansions`, fill it in the build script, and rebuild. Do not guess codes.
3. Make search in `card_catalog_matcher.dart` / `queryCatalogCards` accept, alone or combined, case- and accent-insensitive:
   - **Name:** `pikachu`, `Pikachu ex`, typo `charzard` (via `card_ngrams`), `flabebe` finds `Flabébé`.
   - **Set code / id:** `MEW`, `sv03.5`, `base1`, or the set name.
   - **Collector number:** `25`, `025`, `025/165` (match on `local_id_key`).
   - **Combined:** `pikachu 025`, `mew 151`, `base1 4`.
4. Add `test/catalog_search_test.dart` that builds a tiny in-memory DB (same schema) with a few known cards and asserts each query above returns the expected card in the top 3.

**Done when:** `flutter test` passes, `verify_catalog.py` reports 0 mismatches (or lists exact ones), `flutter analyze` is clean.

---

## Rules

- Never invent card data; missing API fields become NULL. so if you this project has a invented card data, delete it.
- Don't commit large changes to unrelated files; don't remove the scanner/OCR code.
- If `git lfs` or network is unavailable, STOP and tell the user exactly which command failed instead of faking data.
- Final report: files changed, card count, cards without artwork, `.db` size in MiB, and the commands to rebuild and run.
