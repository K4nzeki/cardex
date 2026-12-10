I went through the scanner (scanner_screen.dart, scan_parser.dart, tcgdex_client.dart, manifests). Here is what's limiting it, in priority order.

1. Blockers: the scanner can't work at all without these
   The main AndroidManifest.xml declares neither CAMERA nor INTERNET. Only the debug manifest has INTERNET, so a release build can't reach TCGdex or download images. Camera permission requests will also fail. Add both to android/app/src/main/AndroidManifest.xml:
   xml
   <uses-permission android:name="android.permission.CAMERA"/>
   <uses-permission android:name="android.permission.INTERNET"/>
   <uses-feature android:name="android.hardware.camera" android:required="false"/>
   The OCR image is built incorrectly on Android. _inputImageFromCameraImage passes only planes.first as yuv420, but ML Kit on Android expects NV21 (a single interleaved buffer) or bgra8888 on iOS. The camera plugin lets you request ImageFormatGroup.nv21 on Android, so switch to that and use InputImageFormat.nv21. This is the most common reason ML Kit returns empty or garbage text.
   Rotation uses only sensorOrientation. It should also account for device orientation, and on front cameras, the mirror. For a portrait-locked rear camera, sensorOrientation is usually right, so locking the app to portrait (SystemChrome.setPreferredOrientations) is the simplest fix.
2. The biggest accuracy gain: stop OCR-ing the whole frame

The spec says "crop to viewfinder", but the code feeds ML Kit the entire frame. The result is lots of noise (table, background text, attack text), and the "first non-number line" heuristic then picks the wrong name.

Crop to the viewfinder rectangle (63:88) before OCR. Map the on-screen 260×380 box to image coordinates, accounting for rotation and CameraPreview scaling.
Split the card into two regions and parse each separately:
Top strip (about top 12%): the name. Ignore everything else.
Bottom strip (about bottom 10%): the collector number, e.g. 025/102 or the set code.
This removes most false positives and makes parse() far simpler.

Also, the viewfinder is a fixed 260×380 (ratio 0.684 vs. the card's 0.716). Size it from the screen width using 63:88 so the crop matches a real card.

3. Parser fixes (scan_parser.dart)
   cleanName strips every digit and all non-alphanumerics, which turns Farfetch'd, Porygon2, Mr. Mime, and Flabébé into wrong strings. Keep letters, apostrophes, periods, hyphens, and accented characters (use TextRecognitionScript.latin and don't strip é).
   It removes VMAX, VSTAR, MEGA from the name, so Charizard VMAX searches as Charizard and returns dozens of cards. Keep these suffixes, plus ex/EX/GX/V, since they are part of the card name.
   The 'pokemon' / 'basic' / 'stage' line skip is applied per line, but OCR often merges these onto the same line as the name (BASIC Pikachu). Strip them as tokens instead of skipping the whole line.
   The collector regex PROMO\s*\d* can match with no digits. Require at least one digit.
   The regex accepts SV\s*\d{1,3} but TCGdex local IDs for newer sets are zero-padded (025, SVP 045). Normalize by stripping leading zeros on comparison.
   Lock detection requires two consecutive frames with an identical key. One OCR character flip resets it forever. Use a small vote window instead, e.g. lock when the same collector number appears in 3 of the last 5 frames, and when the name is within edit distance 1.
4. Lookup logic (tcgdex_client.dart and _handleLock)
   The query isn't URL-encoded (?name=$name). Names with spaces or apostrophes break. Use Uri.https('api.tcgdex.net', '/v2/en/cards', {'name': name}).
   TCGdex name search is a partial match, so Pikachu returns hundreds of cards. When you have a number, filter by localId and the set total (officialCount in the set data), not by localId alone. 025 exists in nearly every set.
   searchQuery = cardName ?? collectorNo falls back to searching TCGdex by the collector number as if it were a name. That never matches. If you only have a number, tell the user, or prompt for the name.
   The retry just duplicates the whole request in a catch. Replace it with a single small helper with one retry on timeout/5xx.
   Cache lookup results on disk (or at least per-session by name+number) so re-scanning a card is instant. You already have a map, but it is wiped when the screen closes.
5. Performance and responsiveness
   The 220ms throttle is fine, but setState for _liveOcrText fires on every frame and rebuilds the whole screen. Move it into a ValueNotifier with a ValueListenableBuilder, and remove it from release builds entirely.
   ResolutionPreset.high (720p+) is more than OCR needs and slows each frame. ResolutionPreset.medium after cropping works well and cuts latency. Alternatively keep high but crop first so ML Kit processes fewer pixels.
   _isBusy is cleared in finally but _lastScanTime is set before the work. Set it after completion so a slow OCR pass doesn't immediately trigger the next frame.
   Enable continuous autofocus and set the focus/exposure point to the viewfinder center: setFocusMode(FocusMode.auto) and setFocusPoint(Offset(0.5, 0.5)). Blurry text is the #1 cause of misreads, and cards at close range often miss focus.
   Dispose the TextRecognizer (_textRecognizer.close()) and the controller in dispose(). Confirm that is done. Otherwise you leak native resources.
6. UX details that make it feel more reliable
   Promote manual search after two failed locks, as your Prompt says, rather than a flat 8-second timer. Count failures instead.
   Show what the app thinks it sees (name + number chip) before locking, so the user can reposition.
   Add a short hint when the frame is too dark (auto-suggest the torch if the average luminance of the Y plane is low). This is cheap to compute from the NV21 buffer.
   Replace .withOpacity() (deprecated) with .withValues(alpha: ...) so flutter analyze stays clean.
   Suggested order of work
   Manifest permissions + NV21 + portrait lock (fixes "nothing happens").
   Crop to the viewfinder and split into name/number regions.
   Parser fixes and URL-encoding.
   Filter results by localId + set size; improve lock voting.
   Perf cleanups (ValueNotifier, resolution, focus).