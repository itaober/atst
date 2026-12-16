#!/usr/bin/env bash
#
# Build a distributable .dmg installer for atst.
#
# Pipeline:
#   1. Build the .app via Scripts/build-app.sh (release config, signed).
#   2. Stage a temporary folder with the .app plus an /Applications symlink.
#   3. Package, optionally notarize, and verify the mounted app.
#
# Output: $ROOT/.build/atst.dmg

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="atst"
APP_DIR="$ROOT_DIR/.build/$APP_NAME.app"
DMG_PATH="$ROOT_DIR/.build/$APP_NAME.dmg"
DMG_VOLUME_NAME="$APP_NAME"
DMG_STAGING="$ROOT_DIR/.build/dmg-staging"

cd "$ROOT_DIR"

echo "→ Building the .app bundle"
bash "$ROOT_DIR/Scripts/build-app.sh" >/dev/null

if [[ ! -d "$APP_DIR" ]]; then
  echo "✗ Expected $APP_DIR after build-app.sh, but it doesn't exist."
  exit 1
fi

echo "→ Preparing DMG staging directory"
rm -rf "$DMG_STAGING" "$DMG_PATH"
mkdir -p "$DMG_STAGING"
# Copy the .app into the staging dir (preserving signature) and add a
# clickable shortcut to /Applications so the user can drag-and-drop.
cp -R "$APP_DIR" "$DMG_STAGING/$APP_NAME.app"
ln -s /Applications "$DMG_STAGING/Applications"

echo "→ Creating compressed DMG"
# HFS hybrid images add Finder metadata to the signed app icon.
if diskutil image create from --help >/dev/null 2>&1; then
  diskutil image create from --format UDZO --volumeName "$DMG_VOLUME_NAME" "$DMG_STAGING" "$DMG_PATH" >/dev/null
else
  hdiutil create -volname "$DMG_VOLUME_NAME" -fs APFS -srcfolder "$DMG_STAGING" -format UDZO "$DMG_PATH" >/dev/null
fi
rm -rf "$DMG_STAGING"

if [[ "${ATST_NOTARIZE:-0}" == 1 ]]; then
  codesign --timestamp --sign "Developer ID Application" "$DMG_PATH"
  xcrun notarytool submit "$DMG_PATH" --keychain-profile atst-notary --wait
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
  codesign --verify --strict "$DMG_PATH"
fi
bash "$ROOT_DIR/Scripts/verify-dmg.sh"

DMG_SIZE=$(du -h "$DMG_PATH" | awk '{print $1}')
echo "✓ Built $DMG_PATH ($DMG_SIZE)"
