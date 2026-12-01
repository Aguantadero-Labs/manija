#!/bin/sh
# Builds build/Manijarness.app from the Swift package.
#   scripts/build-app.sh [debug|release]
set -eu
cd "$(dirname "$0")/.."

CONFIG="${1:-debug}"
case "$CONFIG" in
    debug|release) ;;
    *) echo "usage: scripts/build-app.sh [debug|release]" >&2; exit 2 ;;
esac

# SwiftUI's macros ship with Xcode, not the Command Line Tools, so the build
# needs a full Xcode: the one DEVELOPER_DIR names, else the one xcode-select
# points at, else one Spotlight or /Applications knows of.
is_xcode() { [ -x "$1/usr/bin/xcodebuild" ] && [ -d "$1/Platforms/MacOSX.platform" ]; }

find_xcode() {
    selected="$(xcode-select -p 2>/dev/null || true)"
    if [ -n "$selected" ] && is_xcode "$selected"; then echo "$selected"; return; fi
    {
        mdfind "kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'" 2>/dev/null || true
        ls -d /Applications/Xcode*.app "$HOME"/Applications/Xcode*.app 2>/dev/null || true
    } | while IFS= read -r app; do
        if is_xcode "$app/Contents/Developer"; then echo "$app/Contents/Developer"; break; fi
    done
}

if [ -n "${DEVELOPER_DIR:-}" ]; then
    if ! is_xcode "$DEVELOPER_DIR"; then
        echo "error: DEVELOPER_DIR ($DEVELOPER_DIR) is not a full Xcode; Manijarness needs one to build." >&2
        exit 1
    fi
else
    DEVELOPER_DIR="$(find_xcode)"
    if [ -z "$DEVELOPER_DIR" ]; then
        echo "error: no full Xcode found. Manijarness uses SwiftUI's macros, which the Command Line Tools" >&2
        echo "do not include. Install Xcode, or set DEVELOPER_DIR to its Contents/Developer folder." >&2
        exit 1
    fi
fi
export DEVELOPER_DIR
echo "Building with $DEVELOPER_DIR" >&2

swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

APP=build/Manijarness.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Manijarness" "$APP/Contents/MacOS/Manijarness"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/logo.svg "$APP/Contents/Resources/"
# The terminal's resource bundles (terminfo, shell integration).
for bundle in "$BIN"/*.bundle; do
    [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done
codesign --force --sign - "$APP" 2>&1 | grep -v 'replacing existing signature' >&2 || true
codesign --verify "$APP"
echo "$APP"
