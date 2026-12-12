#!/usr/bin/env bash
set -e

flutter clean
flutter pub get
flutter analyze
flutter test
flutter run
