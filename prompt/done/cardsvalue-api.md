TASK: Make Cardex show the REAL market value of a scanned Pokémon card, using
the TCGdex API (https://api.tcgdex.net/v2/en). No API key is needed.

CONTEXT
- Cardex is a Flutter app that scans a Pokémon card, prices it and keeps a
  running total.
- TCGdex is the primary data source. Do not replace it.
- Bug to fix: cards from the Shining Fates Shiny Vault (e.g. Lapras V SV110,
  Falinks V SV115) show "Market Price $0.00".
- Bug to fix: a shiny/holo card is priced as "Normal" because the variant is
  not detected.

RULES (read these first)
1. Do NOT guess the JSON shape from memory. Before writing any code, fetch a
   real card and print the raw JSON:
     GET https://api.tcgdex.net/v2/en/cards/{cardId}
   Test with at least these three:
     a) a common card, e.g. a Base Set card
     b) Lapras V, Shining Fates Shiny Vault, number SV110
     c) a card that has holo and reverse-holo versions
   Paste the `pricing` part of each response into a comment or a file in
   docs/ so the next developer can see the real structure.
2. Find cards by set + card number, never by guessing IDs. If you only have
   a name, use:
     GET https://api.tcgdex.net/v2/en/cards?name={name}
   then filter by set and number.
3. Never show $0.00 for "no data". Missing price = null = show "No price
   available". Only show 0 if the API really returns 0.

STEPS
1. Create `lib/services/pricing_service.dart` with:
     Future<CardPrice?> fetchPrice(String setId, String localId, CardVariant variant)
   It must:
   - call TCGdex, read `pricing.tcgplayer` and `pricing.cardmarket`
   - handle TCGplayer's per-variant price groups (normal, holofoil,
     reverse-holofoil, 1st-edition): pick the one that matches the detected
     variant, and if that one is missing, fall back to any available variant
     and label which one was used
   - use `marketPrice` as the main USD value (fall back to `midPrice`)
   - read Cardmarket EUR values (`trend`, `avg7`, `avg30`, `low`) as a
     secondary price
   - keep the `updated` timestamp from the response
   - return null on a 404, a timeout, or an empty `pricing` object (never throw
     into the UI)
2. Create a `CardPrice` model: usd (double?), eur (double?), variantUsed
   (String), updatedAt (DateTime?), source ("TCGplayer" / "Cardmarket").
3. Find why Shiny Vault cards give $0.00. Check these in order and report
   which one it was:
   - wrong set id / card number format (Shiny Vault numbers are "SV110",
     not "110")
   - the price lives under a variant key (e.g. holofoil) but the code only
     reads "normal"
   - null being converted to 0.0 somewhere
   Fix the real cause, not the symptom.
4. Wire the service into the scan result screen and the running total.
   - Show USD as the main price, EUR smaller beneath it.
   - Show the variant used and "Updated {date}".
   - The running total uses the USD market price and skips cards with null.
5. Cache each price locally (SQLite table `price_cache`: cardId, variant,
   usd, eur, updatedAt). Reuse it if it is under 6 hours old and the phone is
   offline or the API fails. Show a small "cached" label when you do.
6. Add a 10-second timeout and one retry on network errors. No retry on 404.

TESTS (must pass before you say you are done)
- Unit test with a saved JSON sample for: a normal card, a holo-only card, a
  card with no pricing. Expected: correct variant chosen; null instead of 0.
- Manual check: scan Lapras V SV110 and Falinks V SV115. They must show a
  real price, or "No price available". Never $0.00.
- Run `flutter analyze` with no new warnings.
- Run `./build.sh` and confirm the RELEASE APK also fetches prices, since the
  scanner already behaves differently in release than in `flutter run`. If it
  fails only in release, check INTERNET permission in
  android/app/src/main/AndroidManifest.xml and any minify/proguard rules.

DO NOT
- Do not scrape TCGplayer or Cardmarket websites.
- Do not add a paid API.
- Do not change the scanner/OCR code in this task.
- Do not remove the existing fallback chain.

WHEN DONE, report:
- the real cause of the $0.00 bug
- the files you changed
- the raw `pricing` JSON of one Shiny Vault card
- anything you could not verify

after this is done, move this file to cardex/prompt/done/