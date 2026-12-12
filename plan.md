Bug: Scanner screen never detects a card automatically. Batch Session counter stays 0.

Observed in a 15s screen recording:
- Scanner opens after a loading spinner. Camera preview works.
- A white flash frame appears about 3s after the preview opens (check whether torch or flash fires by itself).
- Camera points at a steady, well-framed Pokémon card: Carnivine, Rapid Strike, HP 110, number 009/163 bottom-left.
- A strong glare covers the middle of the card (art and move text).
- No bounding box, no match sheet, no Batch Session increment for the rest of the clip.
- The capture button is not tapped, so I don't know if manual capture works.
- Earlier on this build, a red banner showed: PlatformException(InputImageConverterError, java.lang.IllegalArgumentException...). Check this is fully fixed. Likely the same pipeline: CameraImage -> InputImage must be NV21 on Android with correct rotation, size and bytesPerRow.

Do this in order. Investigate before you edit.

1. Map the scan pipeline. Find the camera setup, the image stream callback, the OCR or barcode step, the parser, and the TCGdex lookup. Tell me in a few lines what the flow is and where it stops. Add temporary debugPrint logs at each stage: frame received, InputImage built, OCR text length, parsed name, parsed number, lookup result.
2. Find why nothing triggers. Check each of these:
   - Stream is started, and not stopped after the first frame or an exception.
   - An isBusy flag is never reset after an error, which would block all later frames.
   - OCR runs but the parser needs a strict match (name AND number, exact "009/163" format) and glare breaks one of them.
   - The match threshold is too strict, or the lookup is only called on a manual capture.
   - Autodetect needs N consecutive stable frames and that counter keeps resetting.
   - Detection is gated behind the capture button, so auto mode doesn't exist.
3. Fix the root cause only. Required behavior:
   - Auto-detect from the live stream when the card number (e.g. 009/163) and/or the name is read in 2 to 3 consecutive frames. Then do the TCGdex lookup, show the result, and increment Batch Session.
   - Number is the primary key. Accept it if name OR set total matches, so glare over the art or moves doesn't block a match. Be tolerant of OCR noise such as O/0, I/1, spaces around "/".
   - Debounce: don't re-add the same card on every frame. Use a cooldown or require the card to leave the frame before the same one can be added again.
   - Keep a try/catch around each frame. A failed frame logs with debugPrint and never shows an error banner.
   - The capture button must run the same pipeline on a single high-quality frame as a fallback.
4. Glare and exposure:
   - Torch off by default. Make sure nothing triggers flash on its own.
   - Turn on continuous autofocus. Use exposure compensation slightly negative if the camera package supports it.
   - If the number can't be read, show a small hint overlay such as "Glare detected, tilt the card". Do this only if cheap. Skip it if it needs a big change.
5. Show a visible state in the UI: a "Scanning..." indicator, and a brief confirmation when a card is added. Right now the user gets no feedback.
6. Remove the temporary logs when done, or keep them behind kDebugMode.
7. Rebuild with ./build.sh. Tell me exactly what to test on the device: point at a card with and without glare, check the counter goes 0 -> 1, then check the same card isn't added twice. Show the diff for the changed files only. Don't refactor unrelated code.

If you can't find the cause by reading code, tell me which log lines to run `adb logcat | grep -i flutter` for, and what output you need back.