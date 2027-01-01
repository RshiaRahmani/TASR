#!/usr/bin/env bash
set -euo pipefail

REPO="RshiaRahmani/Mimiky"
APP_NAME="Mimiky"
INSTALL_DIR="/Applications"
SUPPORT_BACKEND="$HOME/Library/Application Support/Mimiky/backend"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: Mimiky requires macOS." >&2
  exit 1
fi

if [[ "$(uname -m)" != "arm64" ]]; then
  echo "Error: Mimiky currently supports Apple Silicon (arm64) Macs." >&2
  exit 1
fi

echo "==> Fetching latest release info from github.com/$REPO..."
RELEASE_JSON="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest")"
DMG_URL="$(printf '%s' "$RELEASE_JSON" | python3 -c "import sys,json; d=json.load(sys.stdin); print(next((a['browser_download_url'] for a in d.get('assets',[]) if a['name'].endswith('.dmg')), ''))")"

if [[ -z "$DMG_URL" ]]; then
  echo "Error: Could not find a DMG asset in the latest release." >&2
  exit 1
fi

echo "==> Downloading $DMG_URL..."
DMG_FILE="$TMP_DIR/Mimiky.dmg"
curl -fL --progress-bar "$DMG_URL" -o "$DMG_FILE"

echo "==> Installing $APP_NAME.app to $INSTALL_DIR..."
MOUNT_DIR="$TMP_DIR/mount"
mkdir -p "$MOUNT_DIR"
hdiutil attach "$DMG_FILE" -mountpoint "$MOUNT_DIR" -nobrowse -quiet
pkill -f "$APP_NAME.app/Contents/MacOS/$APP_NAME" 2>/dev/null || true
rm -rf "$INSTALL_DIR/$APP_NAME.app"
cp -R "$MOUNT_DIR/$APP_NAME.app" "$INSTALL_DIR/$APP_NAME.app"
hdiutil detach "$MOUNT_DIR" -quiet
xattr -dr com.apple.quarantine "$INSTALL_DIR/$APP_NAME.app" 2>/dev/null || true

echo "==> Setting up local TinyASR Python backend..."
mkdir -p "$SUPPORT_BACKEND"
cp "$INSTALL_DIR/$APP_NAME.app/Contents/Resources/backend/stt_helper.py" "$SUPPORT_BACKEND/stt_helper.py"
cp "$INSTALL_DIR/$APP_NAME.app/Contents/Resources/backend/pyproject.toml" "$SUPPORT_BACKEND/pyproject.toml"

if command -v uv >/dev/null 2>&1; then
  if [[ ! -x "$SUPPORT_BACKEND/.venv/bin/python" ]]; then
    uv venv "$SUPPORT_BACKEND/.venv" --python 3.13 >/dev/null
  fi
  uv pip install --python "$SUPPORT_BACKEND/.venv/bin/python" --only-binary=:all: tinyasr==0.2.0 >/dev/null
else
  if [[ ! -x "$SUPPORT_BACKEND/.venv/bin/python" ]]; then
    python3 -m venv "$SUPPORT_BACKEND/.venv"
  fi
  "$SUPPORT_BACKEND/.venv/bin/pip" install --quiet --only-binary=:all: tinyasr==0.2.0
fi

echo "==> Launching $APP_NAME..."
open "$INSTALL_DIR/$APP_NAME.app"
echo "==> Done! Press ⌥ Space to dictate, ⌥ T to live-translate, ⌥ S for system audio."
