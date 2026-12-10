#!/usr/bin/env bash
# Builds a locally installable release APK.
set -e
cd "$(dirname "$0")"

flutter clean
flutter pub get

flutter build apk --release --dart-define=STORE=sideload

VERSION=$(grep '^version:' pubspec.yaml | awk '{print $2}' | cut -d'+' -f1)
APK="build/app/outputs/flutter-apk/app-release.apk"
cp "$APK" "build/app/outputs/flutter-apk/cardex-${VERSION}.apk"

echo
echo "Release APK: build/app/outputs/flutter-apk/cardex-${VERSION}.apk"
