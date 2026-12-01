#!/bin/sh
# Builds build/Manija.app from the Swift package.
#   scripts/build-app.sh [debug|release]
set -eu
cd "$(dirname "$0")/.."

CONFIG="${1:-debug}"
# SwiftUI's macros ship with Xcode, not the Command Line Tools.
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

APP=build/Manija.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Manija" "$APP/Contents/MacOS/Manija"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/logo.png "$APP/Contents/Resources/"
# The terminal's resource bundles (terminfo, shell integration).
for bundle in "$BIN"/*.bundle; do
    [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done
codesign --force --sign - "$APP" >/dev/null 2>&1
echo "$APP"
