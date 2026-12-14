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
  (incl. `types` JSON, `image_url`, perceptual fingerprints),
  `card_ngrams` for typo search. Pictures are NOT bundled — tiles
  load `image_url` (`.../high.webp`) over the network.
- Your copies live in a separate writable store (`collection` table);
  catalog queries go through `CardCatalogDatabase` /
  `CardCatalogMatcher`.

Rebuild / verify the catalog:

```bash
pip install numpy pillow
python3 tools/build_card_catalog.py --output assets/database/card_catalog.db --workers 8
python3 tools/verify_catalog.py   # ~100 random cards vs live TCGdex
git lfs pull --include="assets/database/*.db"   # if the .db is a pointer
```

## Run

```bash
flutter pub get
flutter run
flutter test   # parser/ranking units + FTS5 integration + widget smoke
```

> Card artwork is not bundled: the app loads each card's
> `image_url` (TCGdex CDN) over the network, with a designed
> fallback while/when it is unavailable.
