#!/bin/zsh
set -euo pipefail

SCRIPT_DIR=${0:A:h}
PROJECT_ROOT=${SCRIPT_DIR:h}
CONFIGURATION=${CONFIGURATION:-release}
APP_DIR="$PROJECT_ROOT/build/OcxDeck.app"

cd "$PROJECT_ROOT"
swift build -c "$CONFIGURATION"
BIN_DIR=$(swift build -c "$CONFIGURATION" --show-bin-path)

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/OcxDeck" "$APP_DIR/Contents/MacOS/OcxDeck"
cp "$PROJECT_ROOT/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$PROJECT_ROOT/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
cp "$PROJECT_ROOT/Resources/Assets.car" "$APP_DIR/Contents/Resources/Assets.car"
codesign --force --deep --sign - "$APP_DIR"

echo "$APP_DIR"
