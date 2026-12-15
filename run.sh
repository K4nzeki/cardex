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
# adb is not always on PATH either; Flutter needs it in PATH to see devices.
if ! command -v adb >/dev/null 2>&1; then
  for candidate in "$HOME/Android/Sdk/platform-tools" "$HOME/development/android-sdk/platform-tools" /opt/android-sdk/platform-tools; do
    if [ -x "$candidate/adb" ]; then
      export PATH="$PATH:$candidate"
      break
    fi
  done
fi

flutter pub get
# PokéWallet key is build-time only (git-ignored pokewallet.env);
# without it the app still works via TCGdex + cache.
DART_DEFINE_ARGS=()
if [ -f pokewallet.env ]; then
  DART_DEFINE_ARGS=(--dart-define-from-file=pokewallet.env)
fi

# Pick the device: $DEVICE wins, else auto-connect the wireless device
# advertised over mDNS (adb-XXX._adb-tls-connect._tcp names/ports change on
# every pairing or sleep, so never hardcode one), else first adb device,
# else flutter's default device. Auto-connect is best-effort: it fails when
# the phone is asleep/asleep-locked, in which case we fall back gracefully.
DEVICE_ARGS=()
if [ -n "${DEVICE:-}" ]; then
  DEVICE_ARGS=(-d "$DEVICE")
else
  adb start-server >/dev/null 2>&1 || true
  DEVICE_ID="$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device" {print $1; exit}')"
  if [ -z "$DEVICE_ID" ]; then
    # Try to (re)connect to whatever wireless device mDNS currently advertises.
    for endpoint in $(adb mdns services 2>/dev/null | awk '$2=="_adb-tls-connect._tcp" {print $3}'); do
      adb connect "$endpoint" >/dev/null 2>&1 || true
    done
    DEVICE_ID="$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device" {print $1; exit}')"
  fi
  if [ -n "$DEVICE_ID" ]; then
    DEVICE_ARGS=(-d "$DEVICE_ID")
    echo "Using device: $DEVICE_ID"
  else
    echo "No Android device found via adb — falling back to flutter's default device." >&2
    echo "  Wake the phone with wireless debugging on, or plug in USB, then: adb devices" >&2
  fi
fi
flutter run "${DEVICE_ARGS[@]}" --debug "${DART_DEFINE_ARGS[@]}"