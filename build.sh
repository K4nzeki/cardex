#!/usr/bin/env bash
# Builds a locally installable release APK and auto-bumps version & build number.
set -e
cd "$(dirname "$0")"

# Ensure OCR model assets exist or notify developer
if [ ! -f "assets/models/ppocr_rec.onnx" ] || [ ! -f "assets/models/trocr/encoder_model.onnx" ]; then
  echo "==> Warning: Neural OCR model files not found in assets/models/. Run tools/export_ocr_models.sh first if neural OCR is required."
fi

# Auto-bump version build number in pubspec.yaml
CURRENT_VERSION_LINE=$(grep '^version:' pubspec.yaml)
VERSION_STR=$(echo "$CURRENT_VERSION_LINE" | awk '{print $2}')
BASE_VERSION=$(echo "$VERSION_STR" | cut -d'+' -f1)
BUILD_NUM=$(echo "$VERSION_STR" | cut -d'+' -f2)

NEW_BUILD_NUM=$((BUILD_NUM + 1))
NEW_VERSION_STR="${BASE_VERSION}+${NEW_BUILD_NUM}"

if [[ "$OSTYPE" == "darwin"* ]]; then
  sed -i '' "s/^version: .*/version: $NEW_VERSION_STR/" pubspec.yaml
else
  sed -i "s/^version: .*/version: $NEW_VERSION_STR/" pubspec.yaml
fi

echo "==> Bumped app version to $NEW_VERSION_STR"

flutter clean
flutter pub get

flutter build apk --release --dart-define=STORE=sideload \
  --dart-define=VISION_PROXY_URL="${VISION_PROXY_URL:-}" \
  --dart-define=VISION_APP_TOKEN="${VISION_APP_TOKEN:-}" \
  --dart-define=NEURAL_OCR=true

VERSION=$(grep '^version:' pubspec.yaml | awk '{print $2}' | cut -d'+' -f1)
BUILD=$(grep '^version:' pubspec.yaml | awk '{print $2}' | cut -d'+' -f2)
APK="build/app/outputs/flutter-apk/app-release.apk"
OUTPUT_NAME="cardex-v${VERSION}-b${BUILD}.apk"

cp "$APK" "build/app/outputs/flutter-apk/$OUTPUT_NAME"

echo
echo "=================================================="
echo "Release APK built successfully!"
echo "File: build/app/outputs/flutter-apk/$OUTPUT_NAME"
echo "=================================================="
