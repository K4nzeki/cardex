You are a senior Flutter engineer and design engineer steeped in Apple Design and Emil Kowalski’s design-engineering principles. Build a complete, production-quality, buttery-smooth local-first Pokémon card scanner and digital Pokédex mobile app in Flutter (Dart, null-safe, Flutter stable). Deliver working code, hard craft, and tactile physics—not pseudocode.

1. Hard Architecture Rules (Ponytail & Local-First)
   - 100% local data. All card records live in on-device SQLite; all card images are cached in the app's local documents directory.
   - Forbidden: Firebase, Supabase, any backend server, user accounts, login screens, analytics SDKs, and cloud sync. The only network calls allowed are (a) card metadata/price lookups, (b) card image downloads, and (c) exchange-rate fetches described below.
   - Raw camera photos are never saved. The camera is used only to run OCR. Pokédex images come exclusively from the official API artwork.
   - Fully usable offline for browsing the Pokédex, cached images, sorting, totals, and currency conversion (using cached rates).
   - YAGNI & Minimal Diff: No over-engineering, no unnecessary wrappers or abstractions. Keep the codebase lean and direct.

2. Tech Stack
   - `camera` for preview and frame capture
   - `google_mlkit_text_recognition` for on-device OCR
   - `sqflite` + `path_provider` + `path` for SQLite and file storage
   - `http` or `dio` for API calls
   - `flutter_riverpod` or `provider` for state management
   - `shared_preferences` for settings (currency, cached-rate timestamp)
   - `intl` for locale and currency formatting
   - `archive` + `share_plus` for backup export
   - `permission_handler` for camera permission

3. Design Engineering & Fluid Motion (`@apple-design`, `@emil-design-eng`, `@gestures`, `@animate`)
   - **Dark Mode Only**: Near-black surfaces (`#0E0E10` / `#17171A`), high-contrast text, one solid accent color.
   - **Zero Gradients**: No gradients anywhere. No decorative glows or blurred shadows. Crisp 1–2px borders on cards, sheets, and chips.
   - **Instant Feedback**: Pressable elements respond on pointer-down with `scale(0.97)` (100–160ms transition).
   - **World-Class Easing**: Never use `ease-in` for UI. Use strong custom ease-out curves (`cubic-bezier(0.23, 1, 0.32, 1)` for UI interactions, 150–250ms; drawers/sheets 300–500ms).
   - **Interruptible Physics & Gestures**:
     - Track phase (pointer down): 1:1 direct manipulation tracking without lag or spring delay. Position maps directly to pointer.
     - Release phase: Springs seeded with gesture release velocity; project momentum forward before snapping to targets.
     - Interruptibility: Animations start from live presentation values so mid-flight interruptions never jump.
     - Rubber-banding at scroll/drag boundaries.
   - **Tactile Details**: Origin-aware popovers, subtle blur masking during heavy state crossfades, and touch targets ≥ 44×44px.

4. Features
   4.1 Scanner Screen
   - Full-screen camera preview with a card-aligned viewfinder (portrait ratio 63:88, rounded corners, crisp border, dimmed area outside).
   - Capture frame, crop to viewfinder, run ML Kit OCR.
   - Parse OCR: Card name (strip "Basic", "Stage 1", "HP", etc.), collector number via regex `\b(\d{1,3})\s*/\s*(\d{1,3})\b` (handle promo formats like SWSH123).
   - Show clear loading state during OCR & API lookup.
   - Manual fallback: "Search manually" button (always visible, promoted automatically if OCR fails twice).
   - Handle permissions, low light (torch toggle), no OCR match, and multiple API matches (pick list with thumbnails).

   4.2 Card Lookup (TCGdex)
   - Use `https://api.tcgdex.net/v2/en/cards` (no API key). Search by name and filter by localId/set data when collector number is available.
   - Extract card ID, name, set name, collector number, rarity, official image URL (append `/high.png` or `/high.webp`), and pricing (TCGplayer USD per finish where present, Cardmarket EUR fallback).
   - Repository Pattern: Sit behind a `CardRepository` interface so alternate data providers can be swapped in seamlessly.
   - Timeout and retry once on network failure; null-guard every price field.

   4.3 Scan Confirmation Bottom Sheet
   - Shown immediately after successful identification, before saving.
   - Displays clean official card artwork, name, set name, collector number, rarity.
   - Finish selector (Normal, Reverse Holo, Holofoil): enable only finishes with price data; update displayed price instantly on selection change.
   - Live market price converted into the user's selected currency, with original USD value in small text.
   - Buttons: "Save to Pokédex" (primary) and "Rescan" (secondary).
   - On save: download image to local storage, then insert row. If download fails, abort and do not insert dead image paths.
   - Duplicate check: if card and variant already exist, prompt ("Add another copy" vs "Cancel") and increment quantity.

   4.4 Currency Conversion
   - Auto-detect currency from device locale (fallback to USD). Settings screen with searchable currency switcher.
   - Fetch rates from `https://api.frankfurter.dev/v2/rates` (base USD). Cache full rate table and timestamp locally. Refresh at most once daily when online.
   - Store prices in DB in USD only; convert at display time. Changing currency re-renders the app instantly with zero DB migration.
   - Format with `intl` using correct decimals (e.g. 0 decimals for JPY).

   4.5 SQLite Schema
   - Table `cards`: `id` (INTEGER PK), `card_id` (TEXT), `name` (TEXT), `set_name` (TEXT), `collector_number` (TEXT), `variant` (TEXT), `local_image_path` (TEXT), `price_usd` (REAL), `quantity` (INTEGER DEFAULT 1), `scanned_at` (INTEGER epoch ms).
   - Indexes on `scanned_at` and `price_usd`. UNIQUE constraint on `(card_id, variant)`.
   - Versioned migrations (`onUpgrade`) from day one. Store relative image file names resolved against the documents directory.

   4.6 Pokédex Binder Grid
   - 2-column grid on phones (3 on tablets), lazy `GridView.builder`.
   - Tiles show local image, name, set name, converted price, and quantity badge if > 1. Crisp 1–2px border, rounded corners, scale-on-press feedback.
   - Tap for detail view (larger image, price, finish, scan date, and delete with confirmation + cached image file deletion).
   - Sort bar with 3 SQL query chips: Newest (`scanned_at DESC`), Oldest (`scanned_at ASC`), Highest Value (`price_usd DESC`, NULLs last). Persist sort in `shared_preferences`.
   - Summary card at top: total cards owned, unique cards, total collection value in user currency (`SUM(price_usd * quantity)`).
   - Empty state with prominent action.

   4.7 Backup Export & Import
   - Settings → "Export backup": creates ZIP containing `cards.json` and images folder, opens system share sheet (`share_plus`) in an isolate/chunked worker.
   - Settings → "Import backup": restores ZIP, validates schema, rewrites image paths, merges/replaces cleanly.

5. Deliverables & Acceptance Criteria
   - Complete `pubspec.yaml` with pinned versions.
   - Android/iOS config notes (permissions, minSdkVersion).
   - Unit tests for OCR/collector parser, currency conversion & formatting, and the 3 SQL sort queries.
   - Airplane mode test: Pokédex, cached images, sorting, totals, and currency display all fully functional.
   - `flutter analyze` is completely clean.
