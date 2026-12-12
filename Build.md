# run for testing

Use these commands from the project root to prepare, validate, and launch the Flutter app.

```bash
flutter clean
flutter pub get
flutter analyze
flutter test
flutter run
```

# Update dependecies
```bash
flutter pub upgrade
flutter pub upgrade --major-versions
```
- `flutter clean` removes generated build artifacts.
- `flutter pub get` installs the dependencies declared by the project.
- `flutter analyze` checks the Dart code for errors and lints.
- `flutter test` runs the automated test suite.
- `flutter run` builds and launches the app on a connected device or emulator.

Run the commands in order when doing a clean build and verification. `flutter clean` is optional for routine development; use it when stale build artifacts may be causing issues.

# Vision proxy (API key safety)
The Anthropic key is never built into the app. Deploy `worker/` (see `worker/README.md`) and run with:
```bash
flutter run --dart-define=VISION_PROXY_URL=https://<your-worker> --dart-define=VISION_APP_TOKEN=<token>
```
