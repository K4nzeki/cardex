TASK: Replace the placeholder card back in Cardex (the plain blue square with a
white Poké Ball and a lock icon) with the REAL official Pokémon TCG card back.

THE IMAGE
- I will provide the file. Expected path: assets/images/card_back.png
- If the file is not there, STOP and tell me. Do NOT draw one yourself, do not
  use an icon or SVG imitation, and do not download one from a random website.
- Do not edit, recolor, crop or redraw the image. Display it exactly as
  provided.

STEPS
1. Find every place the current placeholder is made. Search the whole project
   for the Poké Ball icon, the blue container colors, "placeholder", "locked",
   "card_back" and "lock". Likely places: the Browse grid card tile, the
   collection screen, the card detail screen, and the loading/error state of
   the card image. List every file you find before changing anything.
2. Declare the asset in pubspec.yaml:
     flutter:
       assets:
         - assets/images/card_back.png
   Then run `flutter pub get`.
3. Create ONE reusable widget, `lib/widgets/card_back.dart`:
     class CardBack extends StatelessWidget
   - It shows Image.asset('assets/images/card_back.png')
   - Fixed aspect ratio 63:88 (real card size, 2.5in x 3.5in)
   - fit: BoxFit.cover, rounded corners about 6% of the width
   - It takes an optional `locked` parameter. When true, draw the SAME small
     lock badge in the bottom-right corner that exists today. Do not remove
     the lock.
   Every place from step 1 must use this widget. No second copy of the old
   blue placeholder may remain.
4. Use CardBack in these situations:
   - cards the user does not own yet (locked = true, same as the current look)
   - while the real card image is loading
   - when the real card image fails to load or has no image (e.g. promo
     oddities, Unown `exu-*` letters)
   Cards that have a real image and are owned keep showing their real image.
5. Keep the grid layout, number labels (#001, #010, ...) and spacing
   exactly the same. This change is only about the image.
6. Precache it so it doesn't flash on first load:
   in the first screen's didChangeDependencies, call
   precacheImage(const AssetImage('assets/images/card_back.png'), context);

DO NOT
- Do not touch the scanner/OCR or pricing code.
- Do not change colors, fonts or layout outside the card tiles.
- Do not leave unused imports or the old placeholder code behind. Delete it.

TESTS (must pass before you say you are done)
- `flutter analyze` shows no new warnings.
- `flutter run`: the Browse grid shows the real card back on every locked
  card, with the lock badge still in the corner.
- Turn on airplane mode and open Browse. Failed images must show the real
  back, not a broken-image icon or the old blue square.
- Run `./build.sh` and install the RELEASE APK. Confirm the real back shows
  there too. If it shows in `flutter run` but not in release, the asset
  is not declared properly in pubspec.yaml (check the indentation).

WHEN DONE, report:
- the list of files you changed
- every place the old placeholder was used
- a one-line confirmation for each of the tests above