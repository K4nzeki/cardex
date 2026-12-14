# Card Variants & Screen Flow

## File Names
* **Markdown spec:** `card_variant_flow.md`
* **Mermaid diagram:** `card_variant_flow.mmd`

---

## Screen & State Rules

### 1. Add Card Screen
* **Search Field:** Label set to **Name and collector number** with matching placeholder/helper text.
* **Card Preview Image:** Loads and renders the Pokémon card artwork cleanly without blank/faded placeholders.
* **Variant Selector:** Displays all available card variants (e.g., Standard, Reverse Holo, Holofoil) instead of a single hardcoded finish.
* **Card Value:** Remove the editable **Card value (USD)** input field; compute market value and subtotal automatically from the selected variant and quantity.

### 2. Card Details Screen
* **Fixed Artwork Framing:** Lock the top card artwork to a fixed aspect ratio (`BoxFit.contain`) with zero zoom, scale animation, or Hero size jump when tapping or switching variants.
* **Persistent Variant State:** Persist selected variants and copy counts per `(cardId, variant)` in local storage so reopening **Card details** restores the saved variant and quantity.

### 3. Browse & Collection Sync
* **Single Source of Truth:** **Browse** and **Collection** read from the same saved collection state (e.g., saving **Standard** in **Collection** displays **Standard** in **Browse**).
* **Preview-Only on Browse:** Switching variants while viewing a card from **Browse** updates the UI preview only and does **not** save or overwrite collection records.

---

## Flow Diagram

```mermaid
flowchart TD
  AddCard["Add Card Screen<br/>(Name & Collector #)"] --> CollectionScreen["Collection Screen<br/>(Saved Variant & Qty)"]
  CollectionScreen <--> BrowseScreen["Browse Screen<br/>(Synced Saved State)"]
  BrowseScreen -.->|"Preview only (no save)"| VariantSwitch["Variant Selector"]
  CollectionScreen --> CardDetails["Card Details Screen<br/>(Fixed Aspect Ratio, No Zoom)"]
  CardDetails --> VariantSwitch
  VariantSwitch --> QuantityPrice["Persistent Qty & Market Value"]
```