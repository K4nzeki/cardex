# TASK PROMPT: Cardex — "owned cards only" visibility + automatic image download

You are working in the Flutter project **Cardex** (repo root = folder with `pubspec.yaml`, Android only). Do the jobs **in order**. After every job run its "Done when" check. After every Dart change run `flutter analyze`. Do not refactor unrelated code. Do not commit anything.

## The rule (this is the whole feature)
1. **If the user OWNS a card → its image is downloaded automatically** into app storage, so it works offline.
2. **If the user does NOT own a card → the user cannot view its photo or its data** in the normal app screens (Browse, card detail, search inside Browse).

## What "owned" means
A card id that has at least one row (quantity ≥ 1, if there is a quantity column) in the user's writable collection store (`DatabaseService`). Read that code first. Ownership changes when the user adds a card, removes it, or changes quantity to 0.

## Decisions already made (follow them, do not ask)
- **Locked card tile** (Browse grid, set lists): shows a lock icon and the collector number (`local_id`) ONLY. No name, no image, no rarity, no HP, no types, no price, no illustrator, no set-specific text. Whether the number is shown is one constant `kShowLockedCardNumber = true` in `lib/core/card_access_policy.dart`.
- **Set-level information stays visible** (set name, logo, release date, "owned / total" count). It is not card data.
- **Tapping a locked tile never opens card detail.** It opens a small sheet: "Locked — add or scan this card to unlock it", with two buttons: Scan a card, Add a card.
- **Exceptions (the user must see a card to ADD it):** the Add-Card screen's search results, and the scanner's result/confirmation sheet and its "Not this one" alternatives list. In those places the card (image + name/set/number) IS shown. The moment the user adds it, it becomes owned. Nothing else is an exception.
- **Browse search only searches OWNED cards** (otherwise search results would reveal names of unowned cards). The Add-Card search keeps searching the whole catalog.
- This is **UI-level gating**. The catalog DB stays bundled and unchanged.

## Rules (do not break these)
1. Do NOT change the catalog DB, `tools/build_card_catalog.py`, the matcher's SQL, or existing column names. Gating happens in the presentation layer plus one ownership service.
2. **Unowned data must not reach the widgets.** At the data→UI boundary of Browse/search/detail, replace unowned cards with a `LockedCardStub` (only `id`, `expansionId`, `localId`) so a widget physically cannot render a name or image for it. Do not rely on "hiding" a Text widget.
3. No new network packages unless needed. Use `dart:io` `HttpClient` for downloads (or `http` only if it is already a dependency; read its docs first).
4. Downloads never block the UI and never crash the app on failure. Offline = queue and retry later.
5. Never download images for unowned cards. Never keep images for cards the user no longer owns.
6. One policy file decides visibility: `lib/core/card_access_policy.dart`. No screen may implement its own "is owned" check.
7. Before using any new package API, read its README/source in the pub cache. Do not guess.
8. If a step is blocked after TWO honest fix attempts, STOP and report exactly what failed.

---

## JOB 0 — Read first, change nothing
Print a 12-line summary of: `lib/database/database_service.dart` (the collection table, columns, how rows are added/removed, quantity), `lib/models/card_model.dart`, `lib/screens/browse_screen.dart`, `card_detail_screen.dart`, `collection_screen.dart`, `add_card_screen.dart`, `lib/widgets/card_face.dart`, `lib/data/db/card_catalog_matcher.dart` (public methods used by Browse), and `main.dart` (startup).
Also check whether these files already exist and say yes/no for each: `lib/services/offline_image_store.dart`, `lib/services/image_pack_importer.dart`, `lib/screens/scanner_screen.dart`. Adapt the later jobs to what exists: **reuse** `OfflineImageStore` if it exists (do not duplicate it); create it only if missing.
**Done when:** the summary is printed.

## JOB 1 — Ownership service
Create `lib/services/ownership_service.dart`:
1. Singleton. `Future<void> init()` loads all owned card ids into a `Set<String>` with ONE query at startup (call it before the first screen is built).
2. `bool isOwned(String cardId)`.
3. `ValueNotifier<int> revision` that increments on any change; widgets listen to it.
4. Hook it into the EXISTING add/remove/quantity code paths in `DatabaseService` (call `OwnershipService.onAdded(id)` / `onRemoved(id)` after the database write succeeds; read the code to find every path: manual add, scanner add via `AddCardScreen`, delete, quantity edits). If a collection row is deleted but another row for the same card id remains (different variant), the card stays owned.
5. Never let a failure in the service break a database write.
**Done when:** unit tests (using the existing test DB helpers) cover: initial load, add → owned, add second variant then remove one → still owned, remove last → not owned, revision increments.

## JOB 2 — Access policy and locked UI
1. `lib/core/card_access_policy.dart`: `enum CardAccessContext { collection, browse, detail, addFlow, scannerConfirm }`; `bool canReveal(String cardId, CardAccessContext ctx)` → true for `collection`, `addFlow`, `scannerConfirm`; for `browse`/`detail` true only if owned. Also holds `kShowLockedCardNumber`.
2. `LockedCardStub` class and a function `Object toDisplayItem(CardModel card, CardAccessContext ctx)` returning the full `CardModel` if revealable, else a `LockedCardStub`. Use it at the single place where Browse and detail load cards from the matcher.
3. `LockedCardTile` widget: matches the look of the existing tiles (same aspect ratio, `AppTheme`), shows a lock icon, the number if enabled, nothing else. It must not take a `CardModel`.
4. Browse screens (expansion card grid, any "all cards" lists): map results through `toDisplayItem`, render `LockedCardTile` for stubs, and rebuild when `OwnershipService.revision` changes.
5. **Browse search**: restrict results to owned cards (filter by `OwnershipService` BEFORE building any UI; keep the matcher unchanged). If there are no owned matches show an empty state like "No owned cards match". Do NOT show a count of hidden matches (that would leak information).
6. Card detail: if opened for an unowned card id (deep link, stale state), show the locked sheet instead of data.
7. Show "owned / total" per set where sets are listed. Compute owned counts from `OwnershipService` + `expansion_id`, not from per-card UI data.
**Done when:** widget tests prove: (a) an unowned card renders `LockedCardTile` and the rendered widget tree contains NO text equal to the card's name and no `Image` for it; (b) an owned card renders normally; (c) after `OwnershipService.onAdded(id)` the tile changes to the full card without restarting; (d) Browse search returns only owned cards; (e) the Add-Card search still finds unowned cards.

## JOB 3 — Automatic image download for owned cards
Create (or extend) these:
1. `OfflineImageStore` (reuse if it exists; otherwise a minimal version): directory `getApplicationSupportDirectory()/offline_images/`, a `Set<String>` index of file names loaded once, `File? fileForCardId(String id)`, `Future<void> save(String id, List<int> bytes)`, `Future<void> delete(String id)`, `ValueNotifier<int> revision`.
   **File naming is by CARD ID**, not by the last URL segment (live-fetched cards can have URLs ending in the same `high.webp`): `<id with every char outside [A-Za-z0-9._-] replaced by _>.webp`. This matches the Python safe-name rule used when the images were built.
   Add a test: for 200 random catalog cards whose `image_url` ends with `<name>.webp`, the Dart name for the card id EQUALS that `<name>.webp`. If they differ, report it and do not continue until you understand why.
2. `lib/services/image_download_service.dart`:
   - `Future<void> ensureForOwned()`: owned ids (from `OwnershipService`) that have no local file and are not `image_source = 'placeholder'` (look that up in the catalog; skip placeholders: the shared placeholder is not worth saving).
   - Resolve the URL: the catalog row's `image_url` for that id; if the id is not in the catalog (a card newer than the bundled catalog), use the collection row's stored image path; if neither exists, skip.
   - Download with `HttpClient`, 15 s connect/idle timeout, follow redirects, concurrency **3**, write to `<name>.part` then rename; accept only HTTP 200 with a body ≥ 2 KB that starts with the WebP magic (`RIFF....WEBP`) — otherwise treat as failure and delete the part file.
   - Failures: retry up to 3 times with backoff (2 s, 10 s, 60 s) in memory; after that leave it for the next trigger. Never throw to the caller; log one line per failure.
   - **Triggers:** (1) right after a card is added (`OwnershipService.onAdded`), for that card first; (2) app start (backfill, e.g. after reinstall or restored data); (3) app resume (`WidgetsBindingObserver`), so cards queued while offline get fetched when the phone is online again. No polling timers.
   - Never run two sweeps at once (single-flight lock).
3. **Removal:** when a card leaves ownership (last row deleted), delete its local image file.
4. `ownedCardImage` widget path: the existing `CardFace`/image code shows, in order: **local file → network URL → existing fallback**. Rebuild when `OfflineImageStore.revision` changes so a card flips to local the moment its download finishes. Do not show images for unowned cards anywhere except the two exceptions above.
5. If `image_pack_importer.dart` exists: make the importer SKIP every file whose card id is not owned (compare against the owned file-name set), count them as `skippedNotOwned`, and show that count in the result message. The pack must not be able to store unowned cards.
**Done when:** tests (no real internet; use a local `HttpServer` on `127.0.0.1` inside the test) prove: (a) adding a card triggers one download and the file appears; (b) an unowned card is never downloaded; (c) a failing server (500, or a non-WebP body) leaves no file and no crash; (d) a card already downloaded is not downloaded again; (e) removing the last copy deletes the file, but removing one of two variants keeps it; (f) placeholder-source cards are skipped.

## JOB 4 — Add flows keep working
1. `AddCardScreen`, its search, and the scanner confirmation sheet (if the scanner exists) use `CardAccessContext.addFlow` / `scannerConfirm`, so they still show the card to confirm it. Verify that nothing else uses those contexts.
2. After a card is added from either flow, the card must immediately appear as owned in Browse and begin downloading, with no restart.
3. Do not auto-add cards.
**Done when:** a widget/integration test: search an unowned card in Add-Card → it is visible → add → Browse shows it unlocked → the download service was invoked for that id.

## JOB 5 — README and report
README: add a "Collection visibility & offline images" section: the rule, the exceptions, the locked tile, where the policy lives, what triggers downloads, and an honest note that the gating is in the UI and the catalog data is still bundled in the APK.

## Final report (required)
Reply with: the commands you ran and key output, test counts, which existing files (`offline_image_store`, pack importer, scanner) you found and how you adapted, the result of the file-name consistency test, every screen where you applied gating (list them), any screen you could NOT gate and why, and anything not finished. Include a manual checklist for the owner: (1) fresh install with an empty collection → Browse shows only locked tiles and set counts, (2) search a card name in Browse → "No owned matches", (3) add that card from Add-Card → it unlocks and downloads, (4) airplane mode → it still shows with its image, (5) remove it → it locks again and the file is deleted, (6) add a card while offline → it downloads after reconnecting and reopening the app.

## Do NOT
- Hide data by styling (e.g. `Opacity`, blur, `Visibility`); unowned data must not reach the widget.
- Show or count hidden search matches.
- Download or keep images for unowned cards.
- Implement ownership checks in individual screens; use the policy file.
- Change the catalog DB, matcher SQL, or the build scripts.
- Auto-add scanned cards.
- Commit anything.