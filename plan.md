# Cardex Scanner: fix `PlatformException(InputImageConverterError, …)`

**User request (verbatim intent):** «[plan.md] build a plan — My Flutter app throws
`PlatformException(InputImageConverterError, java.lang.IllegalArgumentException, …)`
as a red banner on top of the camera preview in the Scanner screen on Android.
The camera works, but ML Kit scanning on the live image stream fails. Likely cause:
the stream delivers YUV_420_888 (3 planes) while ML Kit expects NV21 (1 plane), or
the `InputImageMetadata` (size, rotation, format, bytesPerRow) is wrong. Steps
1–7: find the conversion, set `imageFormatGroup` to nv21/bgra8888, rewrite the
conversion (single-plane NV21 guard, sensor+device rotation front/back aware,
`InputImageFormatValue.fromRawValue`, bytesPerRow/size from the frame), guard the
stream (isBusy + try/catch, never show the banner, debugPrint instead), check
package compatibility + `flutter pub get`, confirm minSdk ≥ 21/23, rebuild with
`./build.sh`, report changes + on-device verification, show the diff. Don't
refactor unrelated code.»

## Status: DONE (host-side) — on-device confirmation pending

The fix is implemented, analyzed, tested (78/78), and built. The rebuilt APK is
`build/app/outputs/flutter-apk/cardex-v1.1.1-b9.apk`. No Android device was
attached to this machine (`adb devices` empty), so the final on-device check
(Step 7 below) still needs a human with a phone. Nothing was committed — the
working tree holds the changes for your review.

---

## Diagnosis (what was actually wrong)

All in `lib/features/scanner/scanner_screen.dart` (+ consumers):

1. **Wrong stream format.** `CameraController` was created with
   `ImageFormatGroup.yuv420` on Android → CameraX delivers **YUV_420_888,
   3 planes** (Y, U, V — possibly strided/padded).
2. **Mislabeled bytes.** `_inputImageFromCameraImage` concatenated the 3 planes
   back-to-back into one `Uint8List`, labeled it `InputImageFormat.yuv_420_888`
   (raw 35) with `bytesPerRow = planes.first.bytesPerRow`, and handed it to
   `InputImage.fromByteArray(...)` in `google_mlkit_commons` 1.0.3's
   `InputImageConverter.kt`. ML Kit validates the buffer against
   width/height/format → `IllegalArgumentException` → `InputImageConverterError`.
   Concatenation also destroys per-plane strides, so even a "successful" call
   would feed scrambled chroma.
3. **iOS never scanned.** The old function returned `null` for every non-Android
   frame (the format variable was computed but unused). Dead on iOS.
4. **Rotation ignored the device.** Rotation came from `sensorOrientation` only
   (no device-orientation compensation, no front-camera mirroring). Correct
   today only because `main.dart` locks the app to portrait.
5. **The red banner.** `_processCameraImage`'s catch block did
   `_hint.value = 'Error: $e'` — every single failed frame painted
   `Error: PlatformException(InputImageConverterError, …)` into the live hint
   chip at the top of the preview. That is the banner you saw. (The full-screen
   `_cameraError` scaffold is a separate, legitimate path and is untouched.)
6. **Other single-plane-sensitive consumers** assumed `planes[0]`=Y,
   `planes[1]`=VU: `_callVisionApiFallback` and `TitleReader._cropTitle` in
   `lib/features/scanner/ocr/title_reader.dart`. With NV21 they would have read
   the chroma out of the *middle of the Y plane*. The visual-fingerprint path
   (`card_recognition.dart`) already handled both layouts.

Versions were **already compatible** (no upgrades needed): `camera 0.12.2` →
`camera_android_camerax 0.7.6+4`; `google_mlkit_text_recognition 1.0.3` +
`google_mlkit_commons 1.0.3` (matched pair, both declare `minSdk = 21`;
camerax declares `minSdk = 23`). `android/app/build.gradle.kts` uses
`minSdk = flutter.minSdkVersion`; the merged APK manifest reports
**`sdkVersion:'24'`** (verified with `aapt dump badging` on the built APK) —
above both requirements, no gradle change needed.

---

## Steps 1–7

### 1. Located the conversion — done
Grep for `startImageStream|InputImage.fromBytes|InputImageMetadata|CameraImage`:
`_processCameraImage` + `_inputImageFromCameraImage` in
[scanner_screen.dart](/home/chachie/StudioProjects/cardex/lib/features/scanner/scanner_screen.dart),
stream started in `_startStream`, controller built in `_setupCameraController`.
Existing guards kept: `_isBusy` drop-frame flag and the 150 ms throttle were
already there and already correct.

### 2. `imageFormatGroup` — done
Android `yuv420` → **`ImageFormatGroup.nv21`**; iOS stays `bgra8888`
(_setupCameraController).

### 3. Conversion rewrite — done
`_inputImageFromCameraImage` now:
- derives `format = InputImageFormatValue.fromRawValue(image.format.raw)`
  (works for both platforms — raw 17 = NV21 on Android, 1111970369 = BGRA on iOS),
  returns `null` + `debugPrint` when unsupported;
- on Android accepts **only single-plane NV21**
  (`planes.length == 1 && format == nv21`), otherwise skips the frame;
- computes rotation via the new pure helper
  `FrameConverter.compensatedRotationDegrees(sensorOrientation,
  isFrontCamera, deviceOrientationDegrees)` =
  `(sensor ∓ device + 360) % 360` — minus for back, plus for front (mirrored) —
  mapped through `InputImageRotationValue.fromRawValue`, `null` (skip) for
  anything not a multiple of 90°. Device orientation comes from
  `MediaQuery.orientation` (0° portrait / 90° landscape); the app is
  portrait-locked in `main.dart`, so in practice this equals the previous
  sensor-only value, but it is now correct for front camera and if the lock is
  ever lifted;
- `bytesPerRow = planes.first.bytesPerRow`,
  `size = Size(image.width, image.height)`, `bytes = planes.first.bytes`
  (no more concatenation, no copy);
- iOS now actually returns an `InputImage` (single BGRA plane) instead of `null`.

### 4. Stream guard — done (mostly pre-existing)
`_isBusy` guard + `try/catch/finally` already existed. The one-line fix:
removed `_hint.value = 'Error: $e'` from the catch — failures now only
`debugPrint('Scanner processing error: $e')`. A bad frame is skipped silently;
the preview and hint chip are never hijacked. (`_startStream` failures still
set the full-screen `_cameraError` — that one is a real "scanning never
started" state, left as designed.)

### 5. Dependencies — verified, one declaration added
`flutter pub outdated` showed no incompatible camera/ML Kit updates;
`flutter pub get` run. Added `google_mlkit_commons: ^1.0.3` as a **direct**
dependency (it was transitive-only): the new tests assert against
`InputImageFormatValue`/`InputImageRotation` raw values, which surfaced an
`depend_on_referenced_packages` lint. Same locked version (1.0.3), lockfile
change is only `transitive → direct main`.

### 6. minSdk — verified, no change
See Diagnosis: effective APK `minSdk` is **24** ≥ camerax 23 ≥ ML Kit 21.

### 7. Rebuild — done; on-device check is yours
`./build.sh` → `build/app/outputs/flutter-apk/cardex-v1.1.1-b9.apk`
(version auto-bumped 1.1.1+8 → +9 by the script). `flutter analyze`: no issues.
`flutter test`: **78/78 passed**, including 9 new tests in
[frame_converter_test.dart](/home/chachie/StudioProjects/cardex/test/frame_converter_test.dart)
(single-plane NV21 split incl. stride padding, legacy 2-plane path, short-plane
rejection, front/back × device rotation table, ML Kit raw-value mapping).

**Verify on device:**
1. Install the new APK: `adb install -r build/app/outputs/flutter-apk/cardex-v1.1.1-b9.apk`
   (or copy it to the phone).
2. Open Cardex → Scanner tab. Hold the camera ~30 cm from a Pokémon card,
   straight-on, in decent light; keep it still for a second or two.
3. ✅ No red/`Error: PlatformException(InputImageConverterError, …)` banner over
   the preview — ever. At most the hint chip shows a card name/number or
   "Visual: …" candidates, and a stable read locks the card (toast + batch row).
4. Flip to the front camera (switch-camera button) and repeat — detection
   should still work (front-camera rotation compensation).
5. If anything still misbehaves, capture
   `adb logcat | grep -i "scanner\|InputImage\|Unsupported"` /
   run `flutter run` and watch for `Scanner processing error:` /
   `Android frame is not single-plane NV21 …` — those lines now say exactly
   which guard fired instead of painting the banner.

---

## Files changed (no unrelated refactoring)

| File | Change |
|---|---|
| [scanner_screen.dart](/home/chachie/StudioProjects/cardex/lib/features/scanner/scanner_screen.dart) | `nv21` format group; rewritten `_inputImageFromCameraImage` + `_deviceOrientationDegrees`; catch no longer sets the error hint; vision fallback reads single-plane NV21 via the shared helper |
| [frame_converter.dart](/home/chachie/StudioProjects/cardex/lib/features/scanner/frame_converter.dart) | new pure `nv21PlanesToRgb` (1- or 2-plane input) + `compensatedRotationDegrees` helpers |
| [title_reader.dart](/home/chachie/StudioProjects/cardex/lib/features/scanner/ocr/title_reader.dart) | `_cropTitle` accepts single-plane NV21 via the shared helper |
| [frame_converter_test.dart](/home/chachie/StudioProjects/cardex/test/frame_converter_test.dart) | +9 tests for the helpers (incl. ML Kit raw-value mapping) |
| [pubspec.yaml](/home/chachie/StudioProjects/cardex/pubspec.yaml) | declare `google_mlkit_commons ^1.0.3` direct (was transitive; required by the test import) |
| [pubspec.lock](/home/chachie/StudioProjects/cardex/pubspec.lock) | `google_mlkit_commons: transitive → direct main` only |
| version | `1.1.1+8 → +9` (auto-bumped by `build.sh`) |

Deliberately untouched: the sharpness gate (reads `planes[0].bytes` as luma —
still true for single-plane NV21), the catalog fingerprint path (already
layout-aware), stream start/stop, torch/zoom/focus, all parsing/matching.

## Diff (scanner/camera files)

As requested — the working-tree diff for the scanner/camera files is reproduced
in the chat reply that accompanies this plan (run
`git diff -- lib/features/scanner pubspec.yaml` to view it anytime; nothing is
committed yet). Key hunks:

```diff
# scanner_screen.dart — controller format group
-          ? ImageFormatGroup.yuv420
+          ? ImageFormatGroup.nv21

# scanner_screen.dart — per-frame catch: never paint the banner again
     } catch (e) {
+      // A single bad frame (e.g. an ML Kit conversion hiccup) must not take over
+      // the live hint banner; the next frame usually succeeds on its own.
       debugPrint('Scanner processing error: $e');
-      _hint.value = 'Error: $e';
     } finally {

# scanner_screen.dart — _inputImageFromCameraImage (old → new, abridged)
-    InputImageRotation rotation = ... switch (sensorOrientation) ...
-    final format = Platform.isAndroid ? InputImageFormat.yuv_420_888 : InputImageFormat.bgra8888;
-    if (Platform.isAndroid) {
-      // concatenate all planes into one buffer, label it yuv_420_888
-      return InputImage.fromBytes(bytes: allBytes, metadata: ... bytesPerRow: image.planes.first.bytesPerRow);
-    }
-    return null; // iOS never scanned
+    final format = InputImageFormatValue.fromRawValue(image.format.raw);
+    if (format == null) { debugPrint(...); return null; }
+    if (Platform.isAndroid && (image.planes.length != 1 || format != InputImageFormat.nv21)) {
+      debugPrint('Android frame is not single-plane NV21 … — skipping frame');
+      return null;
+    }
+    final rotationDegrees = FrameConverter.compensatedRotationDegrees(
+      sensorOrientation: camera.sensorOrientation,
+      isFrontCamera: camera.lensDirection == CameraLensDirection.front,
+      deviceOrientationDegrees: _deviceOrientationDegrees() ?? return null,
+    );
+    final rotation = InputImageRotationValue.fromRawValue(rotationDegrees);
+    if (rotation == null) { debugPrint(...); return null; }
+    return InputImage.fromBytes(
+      bytes: image.planes.first.bytes,
+      metadata: InputImageMetadata(
+        size: Size(image.width.toDouble(), image.height.toDouble()),
+        rotation: rotation, format: format,
+        bytesPerRow: image.planes.first.bytesPerRow),
+    );
```

(Full verbatim diff: `git diff` in the repo root, or the copy in the chat reply.)

## Follow-ups worth knowing (not done — out of scope)

- **YUV→NV21 repacking fallback:** if some device's CameraX refuses NV21 output,
  the new guard skips every frame (you'd see the `not single-plane NV21`
  debugPrint and a dead scanner, but no crash/banner). The proper fallback would
  be converting YUV_420_888 → NV21 before ML Kit; only add it if a real device
  hits it.
- **FrameConverter perf:** single-plane slicing uses zero-copy `sublistView`;
  the per-pixel `nv21ToRgb` loops remain as before (they were already the cost
  on the title/vision paths).
- **Commit:** changes are uncommitted in the working tree — review the diff and
  commit when satisfied (`build.sh` already bumped the version to +9).
