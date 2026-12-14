# TASK: Unify Card Pricing (Single USD Price) + Add PokéWallet API Fallback

You are working in the Flutter project **Cardex** (repo root = folder with `pubspec.yaml`, Android only). Do the jobs **in order**. After every Dart change run `flutter analyze` and `flutter test`. Do not commit anything.

## Problems to Solve
1. **Price mismatch across screens (all cards):**
   - `CollectionScreen` (`lib/screens/collection_screen.dart`) currently renders `item.customValue ?? card.priceForVariant(item.variant)`, which falls back to hardcoded mock prices on `CardModel` (`priceStandard = 2.50`, `priceReverseHolo = 4.50`).
   - `CardDetailScreen` (`lib/screens/card_detail_screen.dart`) fetches live/cached prices via `PricingService`, causing every card to display two different prices (e.g., `$4.50` on the collection card vs `$2.14` on card details).
   - **Fix:** `CollectionScreen`, `CardDetailScreen`, `AddCardScreen`, and `DatabaseService.totalPortfolioValue()` must all use the exact same single price pipeline (`PricingService` + `price_cache`, overridden only if `item.customValue != null`). Never fall back to hardcoded `$2.50` / `$4.50` estimates on UI tiles.
2. **User confusion from showing two prices (Market value vs Cardmarket EUR):**
   - Users are confused seeing both "Market value (each)" (USD) and "Cardmarket (EUR)" with different numbers.
   - **Fix:** Display **one single USD price** across the entire app. Remove all Cardmarket EUR UI rows/sub-labels from `CardDetailScreen` and `AddCardScreen`. Keep `eur` nullable in `CardPrice` / `price_cache` only if needed for schema backwards-compatibility, or ignore it in the UI.
3. **Add PokéWallet API (`https://api.pokewallet.io`) as a second pricing API:**
   - Use TCGdex (`https://api.tcgdex.net/v2/en/cards/{setId}-{localId}`) first (no API key required, unlimited).
   - If TCGdex returns 404, times out, or has no USD price (`usd == null`), fall back to **PokéWallet API** (`https://api.pokewallet.io`) using the user's `X-API-Key` (`pk_live_...`) before reading stale cache.
   - Because PokéWallet's free tier is **100 requests/hour and 1,000 requests/day**, rely aggressively on SQLite `price_cache` (increase cache TTL from 6 hours to **24 hours**, since PokéWallet refreshes prices once daily) and deduplicate concurrent in-flight requests for the same `(cardId, variant)`.

---

## Rules (Read First)
1. **Do NOT guess PokéWallet's JSON response shape.** Before writing parser code, test a real request (or inspect `https://api.pokewallet.io/openapi.json` / `GET https://api.pokewallet.io/search?q=charizard` with header `X-API-Key: <key>`), and save a sanitized sample JSON fixture under `docs/pokewallet-pricing-samples.json` and `test/fixtures/pricing/pokewallet_samples.json`.
   - PokéWallet endpoints:
     - Search: `GET https://api.pokewallet.io/search?q={query}` (supports card name, set code + number, or `{set_id} {number}`)
     - Card detail: `GET https://api.pokewallet.io/cards/{id}` (IDs are `pk_` + hex)
     - Header: `X-API-Key: <pk_live_key>`
   - Extract **only TCGPlayer USD prices** (`market_price`, falling back to `mid_price`) matched to the requested `CardVariant` (`normal`, `holo`/`holofoil`, `reverse`/`reverse-holofoil`, `1st-edition`), with the same variant fallback order used for TCGdex. Ignore CardMarket EUR fields.
2. **Never hardcode the PokéWallet API key in source files or git.**
   - Support two ways to provide the key:
     1. Build-time `--dart-define=POKEWALLET_API_KEY=pk_live_...` (optional default).
     2. Runtime user entry in **Settings** (`lib/screens/settings_screen.dart`), stored in `DatabaseService` (or a small `app_settings` table in `cardex_user.db`) so the user can paste/update/clear their `pk_live_...` key on Android without rebuilding the APK.
   - If no PokéWallet API key is configured, skip the PokéWallet call cleanly and go straight to `price_cache` / `null` (`"No price available"`).
3. **Never show `$0.00` or hardcoded `$2.50`/`$4.50` for missing data.** Missing price = `null` = show `"No price available"` (or `"—"` on compact collection badges).

---

## Implementation Steps

### Step 1 — API Key Storage & Settings UI
1. Add a key-value settings store in `DatabaseService` (`CREATE TABLE IF NOT EXISTS app_settings (key TEXT PRIMARY KEY, value TEXT)`) with `getSetting(String key)` / `setSetting(String key, String? value)`.
2. In `SettingsScreen` (`lib/screens/settings_screen.dart`), add a **PRICING API** grouped section below Offline Images:
   - Row showing PokéWallet API Key status (`Configured (pk_live_••••)` or `Not set`) that opens a `CupertinoAlertDialog` with a `CupertinoTextField` to save or clear the `X-API-Key`.
   - Wire `PricingService` to read the saved key (falling back to `const String.fromEnvironment('POKEWALLET_API_KEY')`).

### Step 2 — Extend `PricingService` with PokéWallet Fallback + 24h Cache
1. Update `lib/services/pricing_service.dart`:
   - Keep `CardPrice` focused on a single USD price (`usd`, `variantUsed`, `updatedAt`, `source` = `'TCGplayer'` or `'PokéWallet'`, `fromCache`).
   - Increase `_cacheMaxAge` default to `const Duration(hours: 24)` (both TCGdex and PokéWallet update daily).
   - Add in-flight request deduplication (`Map<String, Future<CardPrice?>> _inFlight`) so opening Collection or scrolling rapid tiles never fires duplicate network calls for the same card+variant.
   - Lookup order in `fetchPriceForCard(CardModel card, CardVariant variant)`:
     1. Check fresh SQLite `price_cache` (`age <= 24h`) first so already-priced cards render immediately across Collection and Card Details with zero network delay or rate-limit burn.
     2. Query **TCGdex** (`https://api.tcgdex.net/v2/en/cards/{expansionId}-{localId}`, then bare number before `/`).
     3. If TCGdex returns `null` (or `usd == null`) and a PokéWallet API key is available, query **PokéWallet** (`GET https://api.pokewallet.io/search?q={setCode}+{bareNumber}` or `{cleanName}+{bareNumber}`), pick the matching card by set code/name + collector number, and parse its TCGPlayer USD price for `variant`.
     4. On HTTP `429` (rate limit), do not retry immediately; fall back to stale `price_cache` if present.
     5. Save any valid `CardPrice` (`usd != null`) into `price_cache`.

### Step 3 — Unify Price Display Across All Screens (Single USD Price)
1. **`lib/screens/collection_screen.dart`:**
   - Remove `card.priceForVariant(item.variant)` from `_buildCardTile`.
   - Load cached/live prices via `PricingService.instance.fetchPriceForCard(card, item.variant)` for owned items (batched/cached in state) so the collection tile price badge and `CardDetailScreen` always display the exact same USD amount (or `"—"` when unavailable).
2. **`lib/screens/card_detail_screen.dart`:**
   - Remove the `Cardmarket (EUR)` row and `_eurSubLabel` completely.
   - Keep a single USD price display: the top pill (`Market: $2.14`), `Market value (each)` (`$2.14`), and `Total value` (`$2.14 × _owned`), plus subtle metadata (`variantUsed · Updated YYYY-MM-DD`).
   - When switching finishes in the variant pills, ensure `_loadPrice()` updates cleanly without race conditions if the user taps quickly.
3. **`lib/screens/add_card_screen.dart`:**
   - Remove `_eurLine` (`€... · Cardmarket`) so only the single USD market price is shown.
4. **`lib/database/database_service.dart` & `lib/models/card_model.dart`:**
   - Update `totalPortfolioValue()` so it sums `item.customValue ?? liveOrCachedPrice?.usd ?? 0.0` (do NOT fall back to hardcoded `2.50` / `4.50` mock prices).

---

## Tests & Verification
1. Add unit tests in `test/pricing_service_test.dart` covering:
   - TCGdex success returns single USD price and caches it.
   - TCGdex 404 / missing USD falls back to PokéWallet (`X-API-Key` header sent, USD variant parsed).
   - PokéWallet 429 / missing API key degrades gracefully to cached price or `null` without throwing.
   - Fresh cache prevents duplicate network requests between `CollectionScreen` and `CardDetailScreen`.
2. Widget test verifying `CardDetailScreen` and `CollectionScreen` show the exact same USD price and zero `Cardmarket` / `€` labels.
3. Run `flutter analyze` and `flutter test` with zero errors/warnings.

after this is done, move this file to cardex/prompt/done/