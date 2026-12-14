# Cardex

Offline Pokémon TCG binder for your **physical** cards. Search the whole
catalog in milliseconds with one-handed shorthand, tap a card to see its
real foil finish, and log how many copies you own.

Built per [plan.md](plan.md): SQLite FTS5, smart query parsing, weighted
relevance ranking, dynamic foil rendering from a single base image, and an
iPhone-style (Cupertino) interface.

## Smart search — type like a collector

One search bar, parsed before the database is touched:

| You type | Meaning |
|---|---|
| `Pikachu` | name, prefix match as you type |
| `SVI 198` | set code + number |
| `OBF 125/197` | set code + number + printed total |
| `036/072` | number + denominator (resolves the set) |
| `4/102` | Base Set Charizard, instantly |
| `Pikachu 25` | name + number pins the exact print |
| `BS58` / `SVI198` | glued set code + number |
| `chariz ex` | partial name + form |
| `Flabebe` | accent-insensitive (finds Flabébé) |
| `gyaradoz` | typo-tolerant (≤2 edits → Gyarados) |

Ranking (§3): exact number/name/set first, exact species (Mew, Mew ex)
above substring matches (Mewtwo), rarity prestige, then newest sets.

## Screens

- **Browse** — large-title nav, unified search, finish filter chips
  (Holo / Reverse / 1st Ed. / Poké Ball / Master Ball / Normal), and a
  3-column visual grid with owned-count badges. Results load lazily:
  ranked pages of 36 append as you scroll (infinite list), with
  pulsing skeleton card tiles until each page/image arrives.
- **Card detail** — hero card you can **drag to tilt the foil**, finish
  pills that only appear when that printing actually exists in that
  finish, grouped details, and an owned-copies stepper.
- **Collection** — your physical binder: every (card, finish) you own
  with copy counts.

Foil finishes are rendered live from one base image (§5): rainbow sheen
on the artwork for Holo, frame-only sheen for Reverse Holo, tiled Poké /
Master Ball watermarks for 151-style cards, gold sheen + banner for
1st Edition.

## Data & offline pack

- One bundled SQLite catalog, `assets/database/card_catalog.db`
  (+ `.version`), built from TCGdex by `tools/build_card_catalog.py`.
  Tables: `expansions` (incl. printed `set_code`), `cards`
  (incl. `types` JSON, `image_url`, `image_source`, perceptual
  fingerprints), `card_ngrams` for typo search. Pictures are NOT
  bundled in the app — tiles load `image_url` over the network.
- **Card images now come from the owner's own storage.** The builder
  downloads every card image once (TCGdex `high.webp` first, then the
  `pokemon-tcg-data` fallback `images.large`/`images.small` matched on
  set + card number, then a shared generated placeholder) into
  `tools/out/card_images/<card id>.webp` and stores
  `image_url = <image-base-url>/<card id>.webp` (or
  `<image-base-url>/placeholder.webp` for leftovers) plus
  `image_source` (`tcgdex` / `pokemontcg` / `placeholder`). Leftovers
  (e.g. Unown letter cards, TCG Pocket sets, odd promos with no image
  in either source) share the one `placeholder.webp` — that is expected.
  **`tools/out/card_images/` must be uploaded to the storage at
  `--image-base-url`** (it is git-ignored; never commit it, the fallback
  clone in `tools/.cache/`, or a second image database).
- Your copies live in a separate writable store (`collection` table);
  catalog queries go through `CardCatalogDatabase` /
  `CardCatalogMatcher`.

Rebuild / verify the catalog:

```bash
pip install numpy pillow
# one-time: shallow-clone the image-fallback data (git-ignored)
git clone --depth 1 https://github.com/PokemonTCG/pokemon-tcg-data.git tools/.cache/pokemon-tcg-data
# full build (--image-base-url is REQUIRED: the public URL your uploaded
# images will be served from, e.g. https://my-bucket.example.com/cards;
# test runs may use https://example.invalid/cards). Re-running is resumable:
# images already in --images-dir are reused, not re-downloaded.
python3 tools/build_card_catalog.py --output assets/database/card_catalog.db --workers 8 --image-base-url https://my-bucket.example.com/cards --images-dir tools/out/card_images
# optional: set-match report only (writes tools/out/match_report.json)
python3 tools/build_card_catalog.py --output assets/database/card_catalog.db --match-report-only
python3 tools/verify_catalog.py   # ~100 random cards vs live TCGdex
git lfs pull --include="assets/database/*.db"   # if the .db is a pointer
```

### Going live with images

1. Upload everything in `tools/out/card_images/` (including `placeholder.webp`) to your storage.
2. Point the bundled DB at that storage — no rebuild needed:
   `python3 tools/set_image_base_url.py --new-base-url <real URL>`
3. Verify the upload: `python3 tools/verify_images.py --remote`
   (local-only mode without `--remote` just checks the files exist).
4. Build the app.

Cards newer than the bundled catalog fall back to the TCGdex CDN
(`.../high.webp`) until the next catalog rebuild.

### Offline image pack

To enable completely offline image loading, import a pre-built image pack (zip file) in the app settings:

1. **Build the pack:**
   ```bash
   # Build a zip pack from tools/out/card_images/ (default)
   python3 tools/make_image_pack.py --out-dir tools/out/packs
   ```
2. **Distribute:** Upload the generated zip(s) to a GitHub Release or similar.
3. **Import:** In the app, go to Settings → "Offline images" → "Import from file" (file picker) or "Download pack" (paste URL).

> Note: Offline image files are stored in app-specific storage. Importing large zips (~2GB) requires enough free device space and takes time to extract; if interrupted, no partial files are kept.


### Offline image pack

Card data is offline, but network images need connectivity. An optional
**offline image pack** (a zip of `.webp` files) can be imported on-device;
after import, card photos load from local disk first (local file →
network URL → fallback), so the app works fully offline.

Build the pack (stored uncompressed, split at ≤1.8 GiB per part):

```bash
python3 tools/make_image_pack.py          # tools/out/packs/cardex-images-v1*.zip + SHA256SUMS.txt
python3 tools/make_image_pack.py --max-files 50   # small test pack
```


## Collection visibility & offline images

The app implements "owned-only" visibility for card data and images to enforce ownership gating:

1. **Rule:** If the user OWNS a card (at least one copy in the collection), it is visible and its image is automatically downloaded into app storage for offline access. If the user does NOT own a card, they cannot view its photo or data in normal app screens.
2. **Locked Tiles:** Browse grid and set lists show the card **back** (see "Card backs" below) with a small lock badge and, when enabled, the collector number only. Tapping them opens a locked sheet; they cannot be opened as card details.
3. **Exceptions:** Cards are visible in the Add-Card search and scanner confirmation sheet to allow the user to find/add them.
4. **Policy:** All visibility logic is centralized in `lib/core/card_access_policy.dart`.
5. **Downloads:** Triggered automatically upon adding a card, at app startup, and upon app resume. Never downloads unowned card images.
6. **Important Note:** This gating is implemented at the UI layer. The underlying catalog database remains bundled and unchanged in the application package.

Upload the parts to a **GitHub Release** (2 GiB per-asset limit; the
full v1 pack is a single ~1.75 GiB zip at current counts). In the app:
**Settings → Offline images → Import from file** (file picker, one part
at a time — import *all* parts) or **Download pack** (paste the release
URL; redirects are followed, the zip is deleted after import). Needs
free space about twice the pack size while importing.

> A **private** repo's release assets cannot be downloaded in-app
> without authentication (GitHub requires a token) — use the file
> picker for private releases; in-app download works for public URLs.

## Card backs

A locked Browse tile shows the **back** of the card instead of a
plain lock icon. Which back depends on the card's set (and, for a
few cards, on the single card). The mapping is data-driven and
lives in one place — `lib/core/card_back_rules.dart`, resolved
synchronously by `lib/core/card_back_resolver.dart` at startup from
the expansions list (never per tile, never from the network):

| Back key | When it is used |
|---|---|
| `international` (default) | every card no other rule matches |
| `pocket` | TCG Pocket sets (`series = 'Pokémon TCG Pocket'`) |
| `ancient_mew` | the single Ancient Mew card (`miscp-001`) |
| `worlds_deck` | World Championship deck sets (none in the current catalog) |
| `trainer_deck` | Trainer Deck A/B sets (none in the current catalog) |
| `japanese` | Japan-exclusive sets (none — the catalog is English-only) |

**Supplying the photos.** Back photos are bundled assets, supplied
by the project owner — the app never downloads them. Drop WebP
files into `assets/card_backs/` with these exact names:

```
international.webp   japanese.webp   pocket.webp
trainer_deck.webp    ancient_mew.webp  worlds_deck.webp
```

Guidance: about **245×342 px**, portrait (63:88), WebP, **under
60 KB each**. Until a file exists, the app draws a simple vector
placeholder in that key's colour (navy for `international`) so
locked tiles still look like card backs. A back photo carries no
card-specific data, and locked tiles must never show a card's name,
artwork, rarity, HP, types, price or illustrator.

**Changing the mapping.** Edit `lib/core/card_back_rules.dart`
(card-id overrides, expansion-id rules, then ordered series/name
pattern rules; first match wins). To see what the catalog actually
contains, run `python3 tools/list_expansions.py` (read-only; writes
`tools/out/expansions.txt`).

**Honest note.** Because some cards have their own unique back, a
locked tile for such a card reveals which kind of card it is (e.g.
the `ancient_mew` back identifies that one card). That is
unavoidable when showing real backs.

## Run

```bash
flutter pub get
flutter run
flutter test   # parser/ranking units + FTS5 integration + widget smoke
```

> Card artwork is not bundled: the app loads each card's
> `image_url` (the owner's storage, e.g. `.../<card id>.webp`) over
> the network, with a designed fallback while/when it is unavailable.
