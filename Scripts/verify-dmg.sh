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
EXECUTABLE="$APP/Contents/MacOS/atst"
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
test -x "$EXECUTABLE"
test -s "$APP/Contents/Resources/Sparkle-LICENSE.txt"
test -x "$FRAMEWORK/Autoupdate"
test -x "$FRAMEWORK/Updater.app/Contents/MacOS/Updater"
test -x "$FRAMEWORK/XPCServices/Installer.xpc/Contents/MacOS/Installer"
test -x "$FRAMEWORK/XPCServices/Downloader.xpc/Contents/MacOS/Downloader"
otool -L "$EXECUTABLE" | grep -F '@rpath/Sparkle.framework/' >/dev/null
otool -l "$EXECUTABLE" | grep -F 'path @executable_path/../Frameworks (offset' >/dev/null
test "$(readlink "$MOUNT/Applications")" = /Applications
codesign --verify --deep --strict "$APP"
PLIST="$APP/Contents/Info.plist"
VERSION="${ATST_VERSION:-dev}"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")" = "${VERSION#v}"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PLIST")" = dev.local.atst
test "$(plutil -extract SUEnableAutomaticChecks raw "$PLIST")" = false
test "$(plutil -extract SUAllowsAutomaticUpdates raw "$PLIST")" = false
test "$(plutil -extract SUAllowsPackageUpdates raw "$PLIST")" = false
test "$(plutil -extract SUVerifyUpdateBeforeExtraction raw "$PLIST")" = true
test "$(plutil -extract SURequireSignedFeed raw "$PLIST")" = true
test "$(plutil -extract SURequireFeedBundleIdentifier raw "$PLIST")" = true
[[ "$(plutil -extract SUSignedFeedFailureExpirationInterval raw "$PLIST")" =~ ^0([.]0+)?$ ]]
if [[ -n "${ATST_SPARKLE_PUBLIC_KEY:-}" ]]; then
  test "$(plutil -extract SUPublicEDKey raw "$PLIST")" = "$ATST_SPARKLE_PUBLIC_KEY"
  test "$(plutil -extract SUFeedURL raw "$PLIST")" = 'https://github.com/itaober/atst/releases/latest/download/appcast.xml'
else
  if plutil -type SUPublicEDKey "$PLIST" >/dev/null 2>&1 || plutil -type SUFeedURL "$PLIST" >/dev/null 2>&1; then
    echo "Expected updates to be disabled in this build" >&2
    exit 1
  fi
fi
echo "✓ Verified the mounted application and version $VERSION"
