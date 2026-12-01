#!/bin/sh
# Builds the development app, build/Manijarness.app, from the Swift package.
#   scripts/build-app.sh [debug|release]
#
# It is "Manijarness Dev", with its own bundle identifier, so it keeps its
# state and settings apart from the production app in /Applications and both
# can run at once. The production app comes from scripts/build-prod.sh.
set -eu
cd "$(dirname "$0")/.."

CONFIG="${1:-debug}"
case "$CONFIG" in
    debug|release) ;;
    *) echo "usage: scripts/build-app.sh [debug|release]" >&2; exit 2 ;;
esac

. scripts/xcode.sh

swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

APP=build/Manijarness.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Manijarness" "$APP/Contents/MacOS/Manijarness"
cp Resources/Info.plist "$APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string dev.manijarness.app.dev "$APP/Contents/Info.plist"
plutil -replace CFBundleName -string "Manijarness Dev" "$APP/Contents/Info.plist"
plutil -replace CFBundleDisplayName -string "Manijarness Dev" "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/logo.svg "$APP/Contents/Resources/"
# The terminal's resource bundles (terminfo, shell integration).
for bundle in "$BIN"/*.bundle; do
    [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done
codesign --force --sign - "$APP" 2>&1 | grep -v 'replacing existing signature' >&2 || true
codesign --verify "$APP"
echo "$APP"
