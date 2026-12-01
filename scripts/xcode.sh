# Sourced by the build scripts: sets and exports DEVELOPER_DIR to a full Xcode.
#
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
# An SDKROOT left over from the Command Line Tools would win over DEVELOPER_DIR.
unset SDKROOT
echo "Building with $DEVELOPER_DIR" >&2
