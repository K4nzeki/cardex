#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

# Flutter is not always on PATH in a fresh shell on this machine.
if ! command -v flutter >/dev/null 2>&1; then
  for candidate in "$HOME/development/flutter/bin" "$HOME/flutter/bin" /opt/flutter/bin; do
    if [ -x "$candidate/flutter" ]; then
      export PATH="$PATH:$candidate"
      break
    fi
  done
fi

if ! command -v flutter >/dev/null 2>&1; then
  echo "Flutter was not found. Add it to PATH or install it under ~/development/flutter." >&2
  exit 1
fi

flutter clean
flutter pub get

# The API key is optional and must remain local; without it the app uses TCGdex.
DART_DEFINE_ARGS=()
if [ -f pokewallet.env ]; then
  DART_DEFINE_ARGS+=(--dart-define-from-file=pokewallet.env)
fi

flutter build apk --release "${DART_DEFINE_ARGS[@]}"

APK_PATH="build/app/outputs/flutter-apk/app-release.apk"
if [ ! -f "$APK_PATH" ]; then
  echo "Build finished without the expected APK: $APK_PATH" >&2
  exit 1
fi

echo "Release APK ready: $APK_PATH"
echo "Note: Android release signing is currently configured with the debug key."
