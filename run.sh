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

# adb is not always on PATH either; Flutter needs it in PATH to see devices.
if ! command -v adb >/dev/null 2>&1; then
  sdk_root="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
  for candidate in \
    "${sdk_root:+$sdk_root/platform-tools}" \
    "$HOME/Android/Sdk/platform-tools" \
    "$HOME/development/android-sdk/platform-tools" \
    /opt/android-sdk/platform-tools; do
    [ -n "$candidate" ] || continue
    if [ -x "$candidate/adb" ]; then
      export PATH="$PATH:$candidate"
      break
    fi
  done
fi
if ! command -v adb >/dev/null 2>&1; then
  echo "adb was not found. Install Android platform-tools or set ANDROID_HOME/ANDROID_SDK_ROOT." >&2
  exit 1
fi

flutter clean
flutter pub get
# PokéWallet key is build-time only (git-ignored pokewallet.env);
# without it the app still works via TCGdex + cache.
DART_DEFINE_ARGS=()
if [ -f pokewallet.env ]; then
  DART_DEFINE_ARGS=(--dart-define-from-file=pokewallet.env)
fi

# Pick an Android device. $DEVICE can override the auto-selected adb id.
adb start-server >/dev/null 2>&1
DEVICE_ID="${DEVICE:-}"
if [ -z "$DEVICE_ID" ]; then
  DEVICE_ID="$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device" {print $1; exit}')"
fi

# Wireless adb services/ports change after pairing or sleep. Try the
# currently advertised endpoints before giving up.
if [ -z "$DEVICE_ID" ]; then
  for endpoint in $(adb mdns services 2>/dev/null | awk '$2=="_adb-tls-connect._tcp" {print $3}'); do
    adb connect "$endpoint" >/dev/null 2>&1 || true
  done
  DEVICE_ID="$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device" {print $1; exit}')"
fi

if [ -z "$DEVICE_ID" ]; then
  echo "No authorized Android device found." >&2
  echo "Wake the phone, enable wireless debugging or USB debugging, then run: adb devices" >&2
  exit 1
fi

if ! adb -s "$DEVICE_ID" get-state 2>/dev/null | grep -qx 'device'; then
  echo "Android device '$DEVICE_ID' is not ready (offline or unauthorized)." >&2
  echo "Check it with: adb devices -l" >&2
  exit 1
fi

echo "Using Android device: $DEVICE_ID"
flutter run -d "$DEVICE_ID" --debug "${DART_DEFINE_ARGS[@]}"
