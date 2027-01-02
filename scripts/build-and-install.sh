#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

APP_DEST="/Applications/Takt.app"
BUILD_BIN=".build/release/TaktMVP"
GRDB_BUNDLE=".build/release/GRDB_GRDB.bundle"

if command -v swiftlint >/dev/null 2>&1; then
  echo "==> Running SwiftLint"
  swiftlint lint --strict
else
  echo "==> SwiftLint not installed; skipping"
fi

echo "==> Running swift test --parallel"
swift test --parallel

echo "==> Building TaktMVP (Release)"
swift build -c release --product TaktMVP

if [[ ! -d "$APP_DEST" ]]; then
  echo "Error: $APP_DEST does not exist. Install Takt.app once via DMG or Xcode build first." >&2
  exit 1
fi

if [[ ! -f "$BUILD_BIN" ]]; then
  echo "Error: Release binary not found at $BUILD_BIN" >&2
  exit 1
fi

echo "==> Stopping running Takt instance (if any)"
osascript -e 'tell application "Takt" to quit' >/dev/null 2>&1 || true
sleep 0.5

echo "==> Installing binary into $APP_DEST"
mkdir -p "$APP_DEST/Contents/MacOS" "$APP_DEST/Contents/Resources"
cp -f "$BUILD_BIN" "$APP_DEST/Contents/MacOS/Takt"
rm -f "$APP_DEST/Contents/MacOS/TaktMVP"
chmod +x "$APP_DEST/Contents/MacOS/Takt"

if [[ -d "$GRDB_BUNDLE" ]]; then
  echo "==> Copying GRDB resource bundle"
  rm -rf "$APP_DEST/Contents/Resources/GRDB_GRDB.bundle"
  cp -R "$GRDB_BUNDLE" "$APP_DEST/Contents/Resources/GRDB_GRDB.bundle"
fi

echo "==> Re-signing $APP_DEST (ad-hoc)"
codesign --force --deep --sign - "$APP_DEST"

echo "==> Verifying signature"
codesign --verify --deep --strict "$APP_DEST"

echo "==> Relaunching $APP_DEST"
open -a "$APP_DEST"
echo "==> Done."
