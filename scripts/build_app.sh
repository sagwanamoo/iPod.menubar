#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIGURATION="${CONFIGURATION:-release}"
APP_DIR="$ROOT_DIR/build/iPodMenuBarApp.app"
EXECUTABLE="$ROOT_DIR/.build/$CONFIGURATION/iPodMenuBarApp"

cd "$ROOT_DIR"
swift build -c "$CONFIGURATION"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$EXECUTABLE" "$APP_DIR/Contents/MacOS/iPodMenuBarApp"
cp "$ROOT_DIR/Packaging/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$ROOT_DIR/Packaging/PkgInfo" "$APP_DIR/Contents/PkgInfo"
cp "$ROOT_DIR/Sources/iPodMenuBarApp/Resources/index.html" "$APP_DIR/Contents/Resources/index.html"

/usr/bin/codesign --force --deep --sign - "$APP_DIR"

echo "$APP_DIR"
