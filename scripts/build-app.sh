#!/bin/zsh
set -euo pipefail

SCRIPT_DIR=${0:A:h}
PROJECT_ROOT=${SCRIPT_DIR:h}
CONFIGURATION=${CONFIGURATION:-release}
APP_DIR="$PROJECT_ROOT/build/OCX GUI.app"

cd "$PROJECT_ROOT"
swift build -c "$CONFIGURATION"
BIN_DIR=$(swift build -c "$CONFIGURATION" --show-bin-path)

mkdir -p "$APP_DIR/Contents/MacOS"
cp "$BIN_DIR/OCXGUI" "$APP_DIR/Contents/MacOS/OCXGUI"
cp "$PROJECT_ROOT/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
codesign --force --deep --sign - "$APP_DIR"

echo "$APP_DIR"
