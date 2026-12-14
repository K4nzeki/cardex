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

flutter pub get
# PokéWallet key is build-time only (git-ignored pokewallet.env);
# without it the app still works via TCGdex + cache.
DART_DEFINE_ARGS=()
if [ -f pokewallet.env ]; then
  DART_DEFINE_ARGS=(--dart-define-from-file=pokewallet.env)
fi
flutter run -d "adb-0H63512I431005A2-UklvbP._adb-tls-connect._tcp" --debug "${DART_DEFINE_ARGS[@]}"