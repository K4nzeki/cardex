# TASK PROMPT: Cardex — add pokemon-tcg-data as an image fallback and host our own card images

You are working in the Flutter project **Cardex** (repo root = folder with `pubspec.yaml`). Do the jobs **in order**. After each job, run the check listed for it. Do not refactor unrelated code. Do not touch any `.dart` file in this task. Read this whole prompt before starting.

## Why we are doing this
The card images currently load from the TCGdex CDN at runtime (`image_url` = `<base>/high.webp`). The owner is moving to images hosted in their own storage, and the pokemontcg.io image host is expected to shut down in March 2027. So we download every image NOW from the best available source and point `image_url` at our own storage.

## Rules (do not break these)
1. **TCGdex stays the primary source** for all card data and for images. pokemon-tcg-data is ONLY a fallback for images when TCGdex has no usable image.
2. **Fallback chain, exactly this order, nothing more:** (1) TCGdex `high.webp` → (2) pokemon-tcg-data `images.large` (then `images.small` if large fails) → (3) our placeholder image. Do NOT add a 4th source. Do NOT scrape other websites.
3. **Match cards between the two sources on SET + CARD NUMBER. Never match on card ID.** The two sources use different IDs.
4. **Leftovers are expected and are fine.** Some cards (for example Unown `exu-*` letter cards or odd promos) exist in no API. They get the placeholder. Make ONE pass at them, report them, and move on. Do not hunt for them.
5. **An image failure must never fail the build.** The existing rule stays: if TCGdex JSON for a card fails after retries, the whole build fails. Do not weaken that. But a card with no downloadable image is NOT a failure; it falls through the chain.
6. Keep the existing storage design from `plan.md`: one bundled `assets/database/card_catalog.db` + `card_catalog.version`, built by `tools/build_card_catalog.py`. Do NOT put images in `assets/`, do NOT create `assets/cards/`, `cards.json`, or a second database. Images are output files for the owner to upload, kept OUT of git.
7. Never edit the `.db` by hand. Do not change existing column names. The `.db` may be a Git LFS pointer: run `git lfs pull --include="assets/database/*.db"` if needed, or just rebuild it with the script.
8. Do not invent numbers or facts. If something is unclear, print what you found and say so in your final report.

---

## JOB 0 — Look at the fallback data first (do not assume its shape)

1. Shallow-clone it outside git tracking:
   ```
   mkdir -p tools/.cache
   git clone --depth 1 https://github.com/PokemonTCG/pokemon-tcg-data.git tools/.cache/pokemon-tcg-data
   ```
   Add `tools/.cache/` and `tools/out/` to `.gitignore`.
2. Inspect it. Expected layout (CONFIRM it, adapt if different): `sets/en.json` is a list of sets with `id`, `name`, `ptcgoCode`, `printedTotal`, `total`, `releaseDate` (format `YYYY/MM/DD`). `cards/en/<setId>.json` is a list of cards with `id`, `name`, `number`, `images.small`, `images.large`.
3. Print: how many sets, how many cards, and 3 sample cards. Write the real field names you found into a comment at the top of the new code.

**Done when:** you have printed the real structure and counts.

---

## JOB 1 — Matching helpers in `tools/build_card_catalog.py`

Add these functions. Keep them small and testable.

1. `number_key(raw: str) -> str` : lowercase, strip spaces, then remove leading zeros from the FIRST run of digits only. Examples: `"025"→"25"`, `"SV110"→"sv110"`, `"TG01"→"tg1"`, `"A"→"a"`, `"?"→"?"`.
   **Do NOT reuse the existing `local_id_key()` for matching.** It deletes letters (`SV110` becomes `110`) and would match the wrong cards.
2. `load_fallback_index(repo_dir) -> dict`: returns `{ (ptcg_set_id, number_key): card_dict }` plus the list of sets. If two cards in the SAME set have the same `number_key`, drop both from the index and count them as "ambiguous" (they become leftovers).
3. `match_sets(tcgdex_expansions, ptcg_sets) -> dict[tcgdex_set_id, list[ptcg_set_id]]`. Try in this order and stop at the first hit per set:
   a. TCGdex `set_code` (printed abbreviation) equals pokemon-tcg-data `ptcgoCode` (case-insensitive, both non-empty).
   b. Same `normalize_key(name)` AND same release year.
   c. Same `normalize_key(name)` only, if exactly one set has that name.
   d. A hand-written `SET_OVERRIDES = {tcgdex_set_id: [ptcg_set_id, ...]}` dict near the top of the file (starts EMPTY).
   A TCGdex set may map to a LIST because the two sources split subsets differently (for example Shiny Vault or Trainer Gallery cards). Look the number up in each listed set in order.
4. `find_fallback_card(expansion_id, local_id, name, set_map, index)` returns the pokemon-tcg-data card or `None`. Look up `(ptcg_set_id, number_key(local_id))`. **Safety check:** the two names must be similar (equal after `normalize_key`, or one contains the other, or `difflib.SequenceMatcher` ratio ≥ 0.6). If not, return `None` and count it as "name_mismatch". Wrong art is worse than a placeholder.

**Done when:** `python3 -m py_compile tools/build_card_catalog.py` passes and you ran a tiny self-test printing `number_key` for the 5 examples above with correct output.

---

## JOB 2 — Image pipeline in `tools/build_card_catalog.py`

Add CLI flags:
- `--images-dir` (default `tools/out/card_images`)
- `--image-base-url` (REQUIRED, no default; e.g. `https://my-bucket.example.com/cards`)
- `--fallback-repo` (default `tools/.cache/pokemon-tcg-data`)

If the owner has not given you the real base URL yet, use `https://example.invalid/cards` for test runs and **ask the owner for the real value before the final full build.**

For every card, inside `fetch_card`, after the TCGdex detail is loaded:

1. **Our file name** is `<our catalog card id>.webp` (replace any character not in `A-Za-z0-9._-` with `_`). Final path: `<images-dir>/<safe id>.webp`. Public URL: `<image-base-url>/<safe id>.webp`.
2. **Resumable:** if that file already exists and Pillow can open it, skip downloading and keep its recorded source (see step 6). Re-running must not re-download everything.
3. **Source 1, TCGdex:** if the card has an `image` base, download `<image>/high.webp` using the existing `fetch_bytes(..., retries=2)`. Open it with Pillow to prove it decodes and its width ≥ 300 px. If good, save the bytes as-is. `image_source = "tcgdex"`.
4. **Source 2, pokemon-tcg-data:** if step 3 gave nothing, call `find_fallback_card`. If found, download `images.large` (else `images.small`), open with Pillow, convert to RGB, save as WebP quality 90. `image_source = "pokemontcg"`.
5. **Source 3, placeholder:** otherwise `image_url` = `<image-base-url>/placeholder.webp`, `image_source = "placeholder"`, and do not write a per-card file.
6. Add a new column **`image_source TEXT`** to `cards` (values `tcgdex`, `pokemontcg`, `placeholder`) in `create_schema`, `CARD_COLUMNS` and the INSERT. (If a file was skipped in step 2, determine its source by re-running the chain's cheap checks, or store sources in a small `images-dir/sources.json` and read it back.)
7. `image_url` in the DB now ALWAYS points at OUR base URL. Never store a `tcgdex.net` or `pokemontcg.io` URL in `image_url`.
8. **Fingerprints:** refactor `fingerprint()` so the hashing part takes raw image bytes (`fingerprint_bytes(raw)`). Keep the current behavior for TCGdex cards (hash from `low.webp`). For `pokemontcg` cards, hash the downloaded image bytes. For `placeholder` cards leave `phash/dhash/histogram` NULL.
9. Create the placeholder once per run: `<images-dir>/placeholder.webp`, 734×1024, generated with Pillow (neutral grey rounded card shape, text "No image"). Do not use any external art.
10. At the end of the run write `tools/out/image_report.json` with: counts per `image_source`; the list of leftover cards (`id`, `name`, set, number) that got the placeholder; counts of `ambiguous` and `name_mismatch`; the list of TCGdex sets that matched NO pokemon-tcg-data set; the count of images downloaded vs skipped. Also print a short summary.

Keep downloads parallel with the existing `ThreadPoolExecutor` and `--workers`. Add `--limit N` support to still work.

**Done when:** `python3 tools/build_card_catalog.py --output /tmp/test.db --workers 8 --limit 50 --image-base-url https://example.invalid/cards --images-dir /tmp/imgs` finishes, `/tmp/imgs` has webp files, and `tools/out/image_report.json` exists.

---

## JOB 3 — Fix set matching ONE time, then stop

1. Run a FULL set-match report (you do not need to download images for this; add a `--match-report-only` flag if useful). Look at "TCGdex sets that matched no pokemon-tcg-data set" and the biggest leftover sets.
2. For any set with 5 or more leftover cards where the correct pokemon-tcg-data set is obvious, add an entry to `SET_OVERRIDES`. Spot-check 3 cards from each added entry by comparing names. If a set is not obvious after one look, skip it.
3. Make **one** pass. Do not loop on this. Remaining leftovers go to the placeholder. That is the expected, accepted outcome.

**Done when:** you re-ran the report once and the numbers are in your final summary.

---

## JOB 4 — Full build and checks

1. Run the full build (the images step is long; the run is resumable, so if it is interrupted just run it again with the same flags):
   ```
   python3 tools/build_card_catalog.py --output assets/database/card_catalog.db --workers 8 --image-base-url <REAL BASE URL> --images-dir tools/out/card_images
   ```
2. Verify with `sqlite3 assets/database/card_catalog.db`:
   - `SELECT image_source, COUNT(*) FROM cards GROUP BY image_source;` , the three counts must add up to `SELECT COUNT(*) FROM cards;`
   - `SELECT COUNT(*) FROM cards WHERE image_url LIKE '%tcgdex%' OR image_url LIKE '%pokemontcg.io%';` , must be **0**
   - `SELECT COUNT(*) FROM cards WHERE image_url IS NULL OR image_url='';` , must be **0**
3. Count the files: `ls tools/out/card_images/*.webp | wc -l` must equal (cards with source `tcgdex` + `pokemontcg`) + 1 (the placeholder).
4. Confirm `assets/database/card_catalog.version` changed.
5. Run `python3 tools/verify_catalog.py`, `flutter analyze`, `flutter test`. They must pass as before.

---

## JOB 5 — Docs

Update the "Data & offline pack" section and the card artwork note in `README.md`: images now come from the owner's storage via `image_url`; `image_source` exists; how to rerun the builder with the new flags; that `tools/out/card_images/` must be uploaded to the storage at `--image-base-url`; that leftovers use the shared placeholder.

---

## Final report (required)
Reply with: the `image_source` counts, how many cards got the placeholder, the 10 biggest leftover sets, the number of `ambiguous` and `name_mismatch`, the exact command you ran, and anything you did not finish. Also note this known gap: `lib/services/pokemon_api_service.dart` still builds TCGdex image URLs for cards fetched live (you were told not to change Dart in this task).

## Do NOT
- Match cards by ID, or use `local_id_key()` for matching.
- Add sources beyond the 3 in the chain, or search the web for leftover images.
- Store upstream image URLs in `image_url`.
- Commit images, the `.cache` clone, or `tools/out/`.
- Change existing column names, or loosen the "TCGdex card JSON must succeed" rule.
- Keep working on leftovers after one pass.