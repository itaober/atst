#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DMG="$ROOT_DIR/.build/atst.dmg"
MOUNT="$(mktemp -d "$ROOT_DIR/.build/verify.XXXXXXXX")"
ATTACHED=0

detach_atst_image() {
  if [[ "$ATTACHED" == 1 ]]; then
    hdiutil detach "$MOUNT" >/dev/null || return 1
  fi
  rmdir "$MOUNT"
}
trap detach_atst_image EXIT

hdiutil verify "$DMG" >/dev/null
hdiutil attach "$DMG" -readonly -nobrowse -mountpoint "$MOUNT" >/dev/null
ATTACHED=1
APP="$MOUNT/atst.app"
test -x "$APP/Contents/MacOS/atst"
test "$(readlink "$MOUNT/Applications")" = /Applications
codesign --verify --deep --strict "$APP"
PLIST="$APP/Contents/Info.plist"
VERSION="${ATST_VERSION:-dev}"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")" = "${VERSION#v}"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PLIST")" = dev.local.atst
echo "✓ Verified the mounted application and version $VERSION"
