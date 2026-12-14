#!/bin/bash
# Builds an unsigned .ipa on macOS (Xcode 15+).
# Usage: ./scripts/build-unsinged-ipa.sh [Debug|Release]
# Output: build/ARM64Sandbox.ipa
set -euo pipefail

CONFIG="${1:-Release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build"
ARCHIVE="$BUILD_DIR/ARM64Sandbox.xcarchive"
DERIVED="$BUILD_DIR/DerivedData"

mkdir -p "$BUILD_DIR"

xcodebuild \
  -project "$ROOT/App.xcodeproj" \
  -scheme ARM64Sandbox \
  -configuration "$CONFIG" \
  -sdk iphoneos \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  archive -archivePath "$ARCHIVE"

APP="$ARCHIVE/Products/Applications/ARM64Sandbox.app"
PAYLOAD="$BUILD_DIR/Payload"
rm -rf "$PAYLOAD" "$BUILD_DIR/ARM64Sandbox.ipa"
mkdir -p "$PAYLOAD"
cp -R "$APP" "$PAYLOAD/"

(cd "$BUILD_DIR" && zip -qry ARM64Sandbox.ipa Payload)
echo "Готово: $BUILD_DIR/ARM64Sandbox.ipa (без подписи — ставьте через сайдлоад)"

# Проверка ядра (нужен Swift-тулчейн, работает и на macOS):
#   cd "$ROOT" && swift test
