# TASK PROMPT (follow-up): Cardex — finish the image move (base URL switch + live-fetch Dart fix)

You are working in the Flutter project **Cardex** (repo root = folder with `pubspec.yaml`). The previous task added the fallback chain (TCGdex → pokemon-tcg-data → placeholder) and built `assets/database/card_catalog.db` with `image_url` pointing at `https://example.invalid/cards/...`. Do the jobs **in order**, verify each, run `flutter analyze` after each Dart change. Do not refactor unrelated code. Do not commit anything.

## Rules (do not break these)
1. Do NOT re-run the full catalog build (`tools/build_card_catalog.py`) in this task. It re-fetches ~24,000 card JSONs and is not needed.
2. Do NOT re-download images. `tools/out/card_images/` is already complete (22,889 files).
3. Do NOT change the fallback chain, the matching code, the placeholder, or existing column names.
4. Never edit the `.db` by hand with ad-hoc SQL. Only the new script in JOB 1 may change it, and it must work on a temp copy and replace atomically, like the build script does.
5. The `.db` may be a Git LFS pointer. If `sqlite3` says "not a database", run `git lfs pull --include="assets/database/*.db"` first.
6. Do not invent a base URL. It comes from the `--image-base-url` flag. If the owner hasn't given you the real one, test with `https://example.invalid/cards` and `https://test.invalid/cards2`, and say in your final report that the real one is still needed.

---

## JOB 1 — Script to switch the image base URL without a rebuild

Create `tools/set_image_base_url.py`:

1. Flags: `--db` (default `assets/database/card_catalog.db`), `--old-base-url` (optional), `--new-base-url` (required).
2. If `--old-base-url` is not given, detect it: read one `image_url` from a card whose `image_source` is `tcgdex` and strip everything from the last `/` onward. Print it.
3. Copy the DB to `<db>.tmp`, then in that copy run ONE update: replace the old prefix with the new prefix in `cards.image_url` (only rows whose `image_url` starts with the old prefix; strip any trailing `/` from both bases before comparing). Placeholder rows are included because they use the same prefix.
4. Safety check before replacing: every `image_url` must now start with the new base; row count must be unchanged; no row may be left with the old base. If any check fails, delete the temp file, print what failed, exit 1, leave the original untouched.
5. Atomically replace the DB with `os.replace`, then write a new `time.time_ns()` into `card_catalog.version` (same as the build script), so the app re-copies the DB.
6. Print how many rows changed.

**Done when:** you ran it on a COPY of the DB (use `--db /tmp/copy.db`) from `https://example.invalid/cards` to `https://test.invalid/cards2` and these return the right numbers:
- `SELECT COUNT(*) FROM cards WHERE image_url LIKE 'https://test.invalid/cards2/%';` equals total cards (23,919)
- `SELECT COUNT(*) FROM cards WHERE image_url LIKE '%example.invalid%';` is 0
Then run it a second time with the same arguments: it must exit cleanly saying 0 rows to change (not crash). Do NOT leave the real DB pointing at `test.invalid`.

---

## JOB 2 — Upload check script

Create `tools/verify_images.py`:

1. Flags: `--db` (default the real one), `--sample` (default 100), `--seed` (default 42), `--dir` (default `tools/out/card_images`).
2. Local check (always): for every card whose `image_source` is not `placeholder`, the file `<dir>/<safe id>.webp` must exist. Use the SAME safe-name rule as the build script (reuse the function, do not rewrite it). Print missing count and the first 20 missing ids.
3. Remote check (only if `--remote` is passed): take `--sample` random cards and send an HTTP `HEAD` to each `image_url` (fall back to `GET` with `Range: bytes=0-0` if HEAD is refused). Count non-200 responses. Also check the placeholder URL once. Use a 15 s timeout, no retries beyond 1.
4. Exit code is non-zero if anything is missing or non-200.

**Done when:** the local check passes on the real DB and folder (0 missing). Run the remote check once against the current `example.invalid` URLs only to prove it reports failures cleanly (it is expected to fail there).

---

## JOB 3 — Live-fetched cards must use our images (Dart)

Problem: `lib/services/pokemon_api_service.dart` (`fetchCardDetail`) builds `imagePath` as `$imageBase/high.png` straight from TCGdex. Cards the app fetches live should use our storage when the card is in the bundled catalog.

1. FIRST read `lib/data/db/card_catalog_database.dart` and `lib/data/db/card_catalog_matcher.dart` and find the EXISTING method that looks up a catalog card by id. Use it. Do not write new SQL if a method already exists. If none exists, add one small read-only method `Future<String?> imageUrlForCardId(String id)` to `CardCatalogDatabase` that returns `image_url` for that id (or null).
2. In `fetchCardDetail`, after the card id is known: ask the catalog for its `image_url`. If it returns a non-empty string, use it as `imagePath`. Otherwise (a card newer than the bundled catalog) use `'$imageBase/high.webp'` (change `.png` to `.webp`), or `''` if there is no `imageBase`. Wrap the catalog lookup so any error falls back to the TCGdex URL; the method must still never throw.
3. Do not change any other field (prices, variants, numbers).
4. Look at how the Collection and Browse screens get their `imagePath` for saved cards (`DatabaseService`, `CardModel.fromMap` / `toMap`). The writable collection store keeps its own `image_path`, which may still hold an old TCGdex URL. Report what you find. Only if the screens read the stored `image_path` instead of the catalog value, make the smallest change so they prefer the catalog `image_url` by card id, falling back to the stored path. If they already prefer the catalog, change nothing.
5. Add or extend ONE unit test (no network): given a fake catalog lookup that returns a URL, the chosen image path is that URL; given null, it is the TCGdex `high.webp` URL. If the service is hard to test, extract the choice into a small pure function `chooseImagePath(catalogUrl, imageBase)` and test that.

**Done when:** `flutter analyze` is clean and `flutter test` passes (62 existing + your new test).

---

## JOB 4 — README

In `README.md` (Data & offline pack section) add a short "Going live with images" list:
1. Upload everything in `tools/out/card_images/` (including `placeholder.webp`) to the storage.
2. Run `python3 tools/set_image_base_url.py --new-base-url <real URL>` (no rebuild needed).
3. Run `python3 tools/verify_images.py --remote`.
4. Build the app.
Also note that cards newer than the bundled catalog fall back to the TCGdex CDN until the next catalog rebuild.

---

## Final report (required)
Reply with: the exact commands you ran and their key output, what you found for JOB 3 step 4 (did collection/browse use stored paths?), the test counts, and anything not finished. State clearly which base URL the real `assets/database/card_catalog.db` currently points to (it should still be `example.invalid` unless the owner gave you the real one).

## Do NOT
- Re-run the full build or re-download images.
- Hard-code any real storage URL in source files.
- Touch matching, placeholder, or fallback-chain code.
- Commit `tools/out/`, `tools/.cache/`, or the DB.