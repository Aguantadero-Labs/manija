# Sourced by the build scripts: sets and exports DEVELOPER_DIR to a full Xcode.
#
# SwiftUI's macros ship with Xcode, not the Command Line Tools, so the build
# needs a full Xcode: the one DEVELOPER_DIR names, else the one xcode-select
# points at, else one in /Applications, else one Spotlight knows of.
is_xcode() { [ -x "$1/usr/bin/xcodebuild" ] && [ -d "$1/Platforms/MacOSX.platform" ]; }

# Whether the tools the build runs are Apple's own, by their signatures. One
# that was looked for is whatever calls itself Xcode: Spotlight goes by the
# name a bundle gives itself, and a bundle can be anywhere a download or a
# clone put it. The tools only, each a moment's work: checking the whole of
# Xcode takes minutes. What they load is not checked.
is_apples() {
    for tool in usr/bin/xcodebuild Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend \
        Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-build Toolchains/XcodeDefault.xctoolchain/usr/bin/clang \
        Toolchains/XcodeDefault.xctoolchain/usr/bin/ld; do
        codesign --verify -R='anchor apple' "$1/$tool" 2>/dev/null || return 1
    done
}

# The one the Mac was told to use is taken as it is: choosing it takes an
# administrator. /Applications goes before Spotlight, which lists what it
# finds in no order that means anything.
find_xcode() {
    selected="$(xcode-select -p 2>/dev/null || true)"
    if [ -n "$selected" ] && is_xcode "$selected"; then echo "$selected"; return; fi
    {
        ls -d /Applications/Xcode*.app "$HOME"/Applications/Xcode*.app 2>/dev/null || true
        mdfind "kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'" 2>/dev/null || true
    } | while IFS= read -r app; do
        if is_xcode "$app/Contents/Developer" && is_apples "$app/Contents/Developer"; then
            echo "$app/Contents/Developer"
            break
        fi
    done
}

if [ -n "${DEVELOPER_DIR:-}" ]; then
    if ! is_xcode "$DEVELOPER_DIR"; then
        echo "error: DEVELOPER_DIR ($DEVELOPER_DIR) is not a full Xcode; Manija needs one to build." >&2
        exit 1
    fi
else
    DEVELOPER_DIR="$(find_xcode)"
    if [ -z "$DEVELOPER_DIR" ]; then
        echo "error: no full Xcode found whose tools Apple signed. Manija uses SwiftUI's macros, which the" >&2
        echo "Command Line Tools do not include. Install Xcode, or set DEVELOPER_DIR to its Contents/Developer folder." >&2
        exit 1
    fi
fi
export DEVELOPER_DIR
# An SDKROOT left over from the Command Line Tools would win over DEVELOPER_DIR.
unset SDKROOT
echo "Building with $DEVELOPER_DIR" >&2
