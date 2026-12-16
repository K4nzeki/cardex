Update the card scanner feature with the following changes:

Post-Scan Card Details & Verification: After a card is successfully scanned, display its market value along with the captured/matched card photo so the user can visually verify it is the exact card they scanned.

Preview on Add vs. Locked Browse: Keep browse locked (or restricted), while allowing the user to preview the card during the add/confirmation step so they can be sure they are adding the right card.

Fix "Scan Next": Fix the Scan Next button so it actually works. Clicking Scan Next must save the currently scanned card first, and then reset/advance the scanner for the next card.

Edge Cases & UX Details to Handle:

Prevent duplicate/double saves if "Scan Next" is clicked rapidly.

Show a clear saving/saved state or feedback when saving the current card before moving to the next scan.

Handle missing market value or image gracefully (e.g., show a fallback/loading state) without blocking the user from confirming or scanning next.

Keep existing scanner state, layout, and styling consistent with the rest of the app.

after this is done, move this file to cardex/prompt/done/