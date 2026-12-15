You are working in the cardex-main repo (Pokémon TCG scanner). Goal: every card in the database gets a fingerprint, and the ranking logic uses fingerprints and OCR together so the scanner is as accurate as we can measure.

Context: I found a defect where exact OCR candidates are only promoted to "high" confidence when the correct card has NO fingerprint. SV079 has a fingerprint, so a weak fingerprint ranking can override a perfect OCR match. Fix this together with the coverage work below.

## Step 0: Understand the existing system (do not skip)
1. Find where fingerprints are defined, generated, stored and loaded. Document the format (perceptual hash, embedding, dimensions, model/version, source image URL, normalization) and which script or build step produces them.
2. Count total cards in the database versus cards with a fingerprint. Report coverage by set, by variant (holo, reverse holo, shiny, alt-art, promo, Shiny Vault "SV" numbers, trainer gallery "TG" numbers, secret rares), and by language if applicable. List every card missing a fingerprint.
3. Check existing fingerprints for quality: duplicates (two different cards with identical or near-identical fingerprints), wrong-model or wrong-dimension entries, fingerprints generated from placeholder, low-resolution or wrong images, and stale entries after card data updates.

## Step 1: Generate fingerprints for all cards
1. Write or extend an idempotent generation script that creates a fingerprint for every card, using the same pipeline the scanner applies at scan time (same crop region, same preprocessing, same model and version). A mismatch here causes silent errors, so verify it with a test.
2. Source the highest-quality official card image available for each card. Cache downloads, rate-limit requests, retry on failure, and log any card with no usable image instead of skipping silently.
3. Store the model version, image source and generation timestamp with each fingerprint, so stale or mixed-version entries are detectable.
4. For variants that look different (holo, shiny, alt-art), consider generating multiple fingerprints per card (clean image plus augmented versions: rotations 0/90/180/270, glare, blur, brightness, perspective, JPEG compression) so matching tolerates real camera conditions.
5. Add a CI or startup check that fails loudly if any card lacks a fingerprint, any fingerprint has the wrong dimension or model version, or any two distinct cards collide above a similarity threshold (report the colliding pairs).

## Step 2: Fix the ranking and confidence policy
1. Combine evidence instead of letting one signal override the others. Score candidates on: OCR name match, OCR collector number/set match, HP and attack text match, and fingerprint similarity.
2. An exact OCR match on name plus collector number (or set code) must be able to produce "high" confidence regardless of whether the card has a fingerprint, unless the fingerprint evidence strongly contradicts it. Define "strongly contradicts" with an explicit, tested threshold.
3. If fingerprint similarity is weak for every candidate, do not return arbitrary top-k results. Return "Not sure" and ask for a rescan or a manual search.
4. Handle orientation by trying 0/90/180/270° before OCR and fingerprinting, and picking the best-scoring orientation.
5. Update the existing test expectations that encode the old rule, and explain each change in the test diff.

## Step 3: Measure, don't assume
1. Build a benchmark set: clean official images, plus augmented versions (rotation, glare, blur, low light, cracked-screen overlay, perspective skew, shiny foil), plus the real photos I attached (79917.jpg, 79919.jpg, Galarian Linoone SV079).
2. Report top-1 and top-5 accuracy, "Not sure" rate, and false-high-confidence rate (confident but wrong) overall and per variant. False-high-confidence is the most important number to minimize.
3. Add regression tests for: the SV079 case, an upside-down scan, a card with a fingerprint plus perfect OCR, a card with no fingerprint plus perfect OCR, and a glare-damaged scan.

## Constraints
- Do not claim 100% accuracy. Report measured numbers and the remaining failure cases.
- Keep changes minimal outside fingerprint generation, ranking and tests.
- Keep generation idempotent and resumable so a partial failure does not force a full rerun.

## Output
1. Coverage report before and after (total, missing, by set and variant)
2. Description of the fingerprint format and generation pipeline
3. List of cards that could not be fingerprinted and why
4. Diff summary of ranking and confidence changes
5. Benchmark results table and remaining failure modes

move this fot to this folder [text](../done) after its done