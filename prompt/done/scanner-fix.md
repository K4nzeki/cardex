You are debugging a Pokémon TCG card scanner app (repo: cardex-main, attached). I've attached two phone screenshots of the scanner in use (![79917.jpg]), (![79919.jpg]). The scanner is pointed at a yellow-bordered, shiny-style Pokémon card. It shows "Not sure – 5 possibilities" and suggests Deoxys, Altar of the Sunne, Magnemite, Sandygast and Miraidon. None of these resemble the card. The status pill reads "Analyzing Visual Art…".

## Task 1: Find out why the scanner fails

1. Identify the card in the screenshots. It appears to be a Galarian Linoone (HP 100, evolves from Galarian Zigzagoon, attacks "Hammer In" 70 and "Night Slash" 20, with a shiny-style alt-art). Confirm the exact set, collector number, rarity and variant from the visible set symbol and collector info, and from a web search of a card database (Pokémon TCG API, Bulbapedia or TCGplayer). State your confidence and what you could not read.
2. Check whether any of the 5 suggested matches is plausible. For each one, note whether its name, type, HP, artwork, set or card layout is consistent with the card. State clearly that the correct card is missing from the candidates, if it is.
3. Read the scanner code (camera capture, preprocessing, card detection and cropping, OCR, image embedding or visual matching, candidate ranking, confidence threshold, "Not sure" fallback) and trace what happens with these exact inputs. Investigate these hypotheses and report which are supported by evidence in the code:
   - **Rotation.** In image 2 the card is upside down relative to the viewfinder. Does the pipeline detect or correct orientation, or try 0/90/180/270° rotations before OCR or embedding?
   - **Crop and region.** Is the art crop taken from the correct region? The card's art box is cropped differently from the full card, and the viewfinder brackets don't align with the card edges.
   - **Visual-art matching on shiny or alt-art cards.** Holo or shiny sparkle overlays, glare and a yellow border may shift embeddings. Does the matcher depend only on artwork rather than name, HP, attacks and collector number?
   - **OCR not used or failing.** The name "Galarian Linoone" and the collector number are legible. Is OCR running, and does its result get overridden or ignored by the visual match?
   - **Image quality.** There is a cracked screen protector, glare and blur. Check for blur or quality gating, resolution downscaling, and compression before matching.
   - **Database or index gaps.** Is the correct card (and its shiny or alt variant) in the local database or embedding index? Are embeddings stale or built from a different image source?
   - **Ranking and threshold bugs.** Why would unrelated cards (Deoxys, Magnemite, etc.) rank in the top 5? Look for normalization errors, a wrong distance metric, a missing sort, a fallback that returns arbitrary results, or dimension and model mismatches.
4. Reproduce the failure if possible, using the attached images as test inputs, via a script or unit test. Log the intermediate results: detected orientation, crop, OCR text, embedding distances and the top-k candidates with scores.
5. Propose and implement minimal fixes, ordered by impact (for example orientation handling, an OCR-first lookup by name plus collector number with visual matching as a tiebreaker, better crop alignment, a quality gate that asks for a rescan). Add a regression test using these images. Do not refactor unrelated code.

## Task 2: Inspect the physical card for errors or signs of a counterfeit

Using only what is visible in the images, examine and report on:
- **Text.** Card name, evolution line ("Evolves from Galarian Zigzagoon"), attack names and damage, effect text, weakness/resistance/retreat, rarity line, illustrator credit, and regulation mark. Look for typos, odd fonts, spacing or kerning problems, misaligned text boxes, and inconsistent capitalization or punctuation.
- **Stats and layout.** HP (100), energy symbols, damage values, and whether the layout matches the genuine card from the same set.
- **Artwork.** Print sharpness, color saturation, the shiny or holo pattern, and whether the sparkle effect looks like an official foil or a flat overlay or poor reproduction.
- **Borders and frame.** Border color and consistency, centering, edge wear, and corner radius.
- **Set and collector info.** Set symbol, collector number (e.g. xxx/xxx or SV-prefixed), copyright line, and whether the number and set are consistent with the identified card.

For each item, give one of: looks consistent / looks suspicious / cannot determine. Explicitly mark anything that is obscured or unreadable because of glare, the cracked screen, motion blur, low resolution, the upside-down orientation or cropping. Do not claim the card is genuine or fake from these photos alone. Give an overall assessment with a confidence level, and list the extra photos that would settle it (a flat, glare-free front shot, a back shot, a close-up of the set symbol and collector number, and a light-transmission test).

## Output format
1. Card identification (with confidence and sources)
2. Assessment of the 5 suggested matches
3. Root-cause analysis with file and line references and evidence for each hypothesis
4. The fixes made (diff summary) and test results
5. Card authenticity and print-error inspection table
6. Open questions and limitations