#!/bin/sh
# Builds the development app, build/Manija.app, from the Swift package.
#   scripts/build-app.sh [debug|release]
#
# It is "Manija Dev", with its own bundle identifier, so it keeps its
# state and settings apart from the production app in /Applications and both
# can run at once. The production app comes from scripts/build-prod.sh.
#
# It does not look for updates: the feed is taken out of its Info.plist, and
# without one the app starts no updater. Sparkle's framework is in the bundle
# all the same, because the binary will not start without it.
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

APP=build/Manija.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Manija" "$APP/Contents/MacOS/Manija"
cp Resources/Info.plist "$APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string dev.manija.app.dev "$APP/Contents/Info.plist"
plutil -replace CFBundleName -string "Manija Dev" "$APP/Contents/Info.plist"
plutil -replace CFBundleDisplayName -string "Manija Dev" "$APP/Contents/Info.plist"
for key in SUFeedURL SUPublicEDKey SUVerifyUpdateBeforeExtraction SURequireSignedFeed SUSignedFeedFailureExpirationInterval; do
    plutil -remove "$key" "$APP/Contents/Info.plist"
done
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# The terminal's resource bundles (terminfo, shell integration).
for bundle in "$BIN"/*.bundle; do
    [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done
# Sparkle's framework, as the package ships it (signed ad hoc already), and
# the search path that finds it there.
mkdir -p "$APP/Contents/Frameworks"
cp -R .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$APP/Contents/Frameworks/"
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/Manija" 2>/dev/null
codesign --force --sign - "$APP" 2>&1 | grep -v 'replacing existing signature' >&2 || true
codesign --verify --strict --deep "$APP"
echo "$APP"
