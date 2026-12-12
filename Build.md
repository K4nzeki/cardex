# Build and Run (Cardex OCR & Scanner)

Use these commands from the project root to prepare, validate, export models, and launch the Flutter app.

## OCR Models Export (Python desktop environment)
If model files are missing or need regeneration, run the export script using Python:
```bash
bash tools/export_ocr_models.sh
```

## Build & Test
```bash
flutter clean
flutter pub get
flutter analyze
flutter test
flutter run
```

To disable neural OCR:
```bash
flutter run --dart-define=NEURAL_OCR=false
```

# Update Dependencies
```bash
flutter pub upgrade
flutter pub upgrade --major-versions
```

# Vision Proxy (API key safety)
The API key is never built into the app. Deploy `worker/` (see `worker/README.md`) and run with:
```bash
flutter run --dart-define=VISION_PROXY_URL=https://<your-worker> --dart-define=VISION_APP_TOKEN=<token>
```
