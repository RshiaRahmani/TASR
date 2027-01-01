#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Mimiky"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "==> Checking Python backend..."
if [[ ! -x "$ROOT_DIR/backend/.venv/bin/python" ]]; then
  echo "Creating backend/.venv with uv..."
  mkdir -p "$ROOT_DIR/backend"
  uv venv "$ROOT_DIR/backend/.venv" --python 3.13
  uv pip install --python "$ROOT_DIR/backend/.venv/bin/python" --only-binary=:all: tinyasr
fi

echo "==> Compiling Swift macOS app..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

SWIFT_FILES=(
  "$ROOT_DIR/macos-app/Sources/Models.swift"
  "$ROOT_DIR/macos-app/Sources/HotKeyManager.swift"
  "$ROOT_DIR/macos-app/Sources/AudioRecorder.swift"
  "$ROOT_DIR/macos-app/Sources/TinyASRClient.swift"
  "$ROOT_DIR/macos-app/Sources/OverlayWindowController.swift"
  "$ROOT_DIR/macos-app/Sources/MenuBarBlobIcon.swift"
  "$ROOT_DIR/macos-app/Sources/UpdateChecker.swift"
  "$ROOT_DIR/macos-app/Sources/AppState.swift"
  "$ROOT_DIR/macos-app/Sources/MenuBarView.swift"
  "$ROOT_DIR/macos-app/Sources/MimikyApp.swift"
)

swiftc \
  -O \
  -target arm64-apple-macos26.0 \
  -framework AppKit \
  -framework SwiftUI \
  -framework AVFoundation \
  -framework Carbon \
  -framework ApplicationServices \
  -framework UserNotifications \
  -o "$MACOS_DIR/$APP_NAME" \
  "${SWIFT_FILES[@]}"

echo "==> Packaging $APP_BUNDLE..."
cp "$ROOT_DIR/macos-app/Info.plist" "$CONTENTS_DIR/Info.plist"
if [[ -f "$ROOT_DIR/macos-app/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/macos-app/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

mkdir -p "$RESOURCES_DIR/backend"
cp "$ROOT_DIR/backend/stt_helper.py" "$RESOURCES_DIR/backend/stt_helper.py"
cp "$ROOT_DIR/backend/pyproject.toml" "$RESOURCES_DIR/backend/pyproject.toml"

# Ad-hoc sign so macOS remembers Microphone / Accessibility permissions cleanly
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Done! Built: $APP_BUNDLE"
echo "    Launch with: open \"$APP_BUNDLE\""
