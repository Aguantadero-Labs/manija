#!/bin/sh
# Builds the production app, build/prod/Manija.app.
#
#   scripts/build-prod.sh              build and check it
#   scripts/build-prod.sh --install    then copy it to /Applications
#   scripts/build-prod.sh --check-reproducible
#                                      then build it a second time and compare
#
# What makes it the production build:
#   - optimized, for Apple silicon and Intel in one binary;
#   - no debug information, no local symbols, no path of this machine;
#   - built from scratch every time, with the dependencies exactly as
#     Package.resolved pins them;
#   - the same sources and the same Xcode give the same bundle, byte for byte,
#     wherever the checkout is. The digest printed at the end names it. That
#     holds on one machine. Between two it does not, since their paths
#     differ; the build GitHub makes is the reference (docs/releasing.md).
#
# The sources are copied to one fixed folder and compiled there. The compiler
# leaves traces of where the sources were that no option removes (the length
# of a file's path, for one), so the place has to be the same every time.
set -eu
cd "$(dirname "$0")/.."
ROOT="$(pwd -P)"

INSTALL=0
CHECK=0
for arg in "$@"; do
    case "$arg" in
        --install) INSTALL=1 ;;
        --check-reproducible) CHECK=1 ;;
        *) echo "usage: scripts/build-prod.sh [--install] [--check-reproducible]" >&2; exit 2 ;;
    esac
done

. scripts/xcode.sh

# Nothing of the moment or of the person's settings may reach the output.
export LC_ALL=C TZ=UTC ZERO_AR_DATE=1
umask 022

# The build number, the commit and the date stamped on the files all come
# from the commit being built. The reproducibility check, which builds a copy
# that has no .git, passes them in.
if [ -z "${MANIJA_COMMIT:-}" ]; then
    if git rev-parse --git-dir >/dev/null 2>&1; then
        MANIJA_COMMIT="$(git rev-parse --short=12 HEAD)"
        MANIJA_BUILD="$(git rev-list --count HEAD)"
        SOURCE_DATE_EPOCH="$(git log -1 --format=%ct)"
        if [ -n "$(git status --porcelain)" ]; then
            echo "warning: there are uncommitted changes; this build is of the working tree," >&2
            echo "         not of commit $MANIJA_COMMIT alone." >&2
            MANIJA_COMMIT="$MANIJA_COMMIT+changes"
        fi
    else
        MANIJA_COMMIT=unknown MANIJA_BUILD=0 SOURCE_DATE_EPOCH=0
    fi
fi
export MANIJA_COMMIT MANIJA_BUILD SOURCE_DATE_EPOCH

STAGE=/private/tmp/manija-prod-build
OUT="${MANIJA_OUT:-build/prod}"
APP="$OUT/Manija.app"
ARCHS="arm64 x86_64"

rm -rf "$OUT"
mkdir -p "$OUT"

# What is built is what git would commit: tracked files and new ones, not
# ignored ones.
rm -rf "$STAGE"
mkdir -m 700 "$STAGE" || { echo "error: cannot make $STAGE" >&2; exit 1; }
trap 'rm -rf "$STAGE"' EXIT
if git rev-parse --git-dir >/dev/null 2>&1; then
    git ls-files -co --exclude-standard -z | rsync -a --from0 --files-from=- ./ "$STAGE/"
else
    rsync -a --exclude .build --exclude build --exclude .git ./ "$STAGE/"
fi

# -objc_stubs_small is for reproducibility, not size. With the default stubs
# the linker (ld-27106.1, Xcode 27.2) makes two import slots for
# objc_msgSend and picks at random which of them each kind of stub loads, so
# the same objects linked twice gave one of two binaries. Small stubs leave
# one slot.
build() {
    swift build -c release \
        --package-path "$STAGE" \
        --scratch-path "$STAGE/.build" \
        --only-use-versions-from-resolved-file \
        --arch arm64 --arch x86_64 \
        -debug-info-format none \
        --disable-local-rpath \
        -Xswiftc -file-prefix-map -Xswiftc "$STAGE=." \
        -Xcc "-ffile-prefix-map=$STAGE=." \
        -Xlinker -dead_strip -Xlinker -S -Xlinker -objc_stubs_small \
        "$@"
}
# The warnings were seen in the development build; here only errors matter.
build -Xswiftc -suppress-warnings >"$OUT/build.log" 2>&1 || { cat "$OUT/build.log" >&2; exit 1; }
BIN="$(build --show-bin-path)"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
EXE="$APP/Contents/MacOS/Manija"
FRAMEWORKS_RPATH=@executable_path/../Frameworks
cp "$BIN/Manija" "$EXE"

# No symbols but the ones the dynamic linker needs, and no search path that
# points into this machine's build folder or Xcode.
strip -no_code_signature_warning "$EXE" 2>/dev/null || strip "$EXE"
for arch in $ARCHS; do
    otool -arch "$arch" -l "$EXE" | awk '/LC_RPATH/{r=1} r&&/ path /{print $2; r=0}' | sort -u |
    while IFS= read -r rpath; do
        case "$rpath" in
            /usr/lib/swift) ;;
            *) install_name_tool -delete_rpath "$rpath" "$EXE" 2>/dev/null || true ;;
        esac
    done
done
# The one search path put back: where the updater's framework goes, below.
install_name_tool -add_rpath "$FRAMEWORKS_RPATH" "$EXE"

# Sparkle, the updater, exactly as its pinned release ships it: the framework
# and the programs inside it (Autoupdate, Updater.app and two XPC services)
# come signed ad hoc, each one, so they are verified here and not signed
# again, and the bundle carries the bytes Sparkle published.
SPARKLE="$STAGE/.build/artifacts/sparkle/Sparkle"
SPARKLE_IN="$SPARKLE/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
SPARKLE_OUT="$APP/Contents/Frameworks/Sparkle.framework"
[ -d "$SPARKLE_IN" ] || { echo "error: Sparkle.framework is not at $SPARKLE_IN" >&2; exit 1; }
mkdir -p "$APP/Contents/Frameworks"
# -R keeps the symbolic links a framework is made of.
cp -R "$SPARKLE_IN" "$SPARKLE_OUT"

PLIST="$APP/Contents/Info.plist"
cp Resources/Info.plist "$PLIST"
plutil -replace CFBundleVersion -string "$MANIJA_BUILD" "$PLIST"
plutil -insert ManijaCommit -string "$MANIJA_COMMIT" "$PLIST"
plutil -convert xml1 "$PLIST"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# The terminal's resource bundles (terminfo, shell integration).
for bundle in "$BIN"/*.bundle; do
    [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done
# The build tools write the macOS build of the machine that made them into
# their Info.plist. It is the one thing of the build machine they carry, and
# it would change the bundle whenever that machine's macOS changes.
for plist in "$APP"/Contents/Resources/*.bundle/Contents/Info.plist; do
    if [ -e "$plist" ] && plutil -extract BuildMachineOSBuild raw "$plist" >/dev/null 2>&1; then
        plutil -remove BuildMachineOSBuild "$plist"
    fi
done

# The licenses of what is compiled into the binary travel with it: this
# app's, and those of Ghostty, the package that wraps it, DisplayLink and
# Sparkle (which is beside the binary, not in it), each as the pinned
# dependency itself ships it, so an update brings its own. The agents' marks
# were copied in rather than depended on, so their sources' licenses are kept
# in Resources/Licenses.
LICENSES="$APP/Contents/Resources/Licenses"
GHOSTTY_LICENSES="$STAGE/.build/artifacts/libghostty-spm/libghostty/GhosttyKit.xcframework/macos-arm64_x86_64/Headers/Licenses"
for license in \
    "Manija:LICENSE" \
    "ghostty:$GHOSTTY_LICENSES/ghostty/LICENSE" \
    "libghostty-spm:$GHOSTTY_LICENSES/libghostty-spm/LICENSE" \
    "DisplayLink:$STAGE/.build/checkouts/DisplayLink/LICENSE" \
    "Sparkle:$SPARKLE/LICENSE" \
    "lobe-icons:Resources/Licenses/lobe-icons/LICENSE" \
    "aider:Resources/Licenses/aider/LICENSE"
do
    [ -s "${license#*:}" ] ||
        { echo "error: the license of ${license%%:*} is not at ${license#*:}" >&2; exit 1; }
    mkdir -p "$LICENSES/${license%%:*}"
    # Not cp: the package manager's checkouts are read-only, and a copy
    # would be too.
    cat "${license#*:}" >"$LICENSES/${license%%:*}/LICENSE"
done
# Apache 2.0 has the notice file go wherever the license goes.
[ -s NOTICE ] || { echo "error: NOTICE is missing or empty" >&2; exit 1; }
cat NOTICE >"$LICENSES/Manija/NOTICE"

# Same permissions, dates and (no) extended attributes whoever builds it.
find "$APP" -name .DS_Store -delete
xattr -cr "$APP"
chmod -R u=rwX,go=rX "$APP"
STAMP="$(date -u -r "$SOURCE_DATE_EPOCH" +%Y%m%d%H%M.%S)"
find "$APP" -exec touch -h -t "$STAMP" {} +

# Ad hoc: there is no Developer ID. The signature is a function of the
# contents, so it is reproducible too.
codesign --force --sign - --timestamp=none --identifier dev.manija.app "$APP" 2>"$OUT/codesign.log" ||
    { cat "$OUT/codesign.log" >&2; exit 1; }
find "$APP" -exec touch -h -t "$STAMP" {} +

# --- Checks -----------------------------------------------------------------

fail() { echo "error: $*" >&2; exit 1; }

codesign --verify --strict --deep "$APP" || fail "the signature does not verify"

# The updater: every program of it still carries Sparkle's own ad hoc
# signature, the binary finds the framework where it was put, and Info.plist
# says where updates come from and which key signs them.
SPARKLE_VERSION="$SPARKLE_OUT/Versions/B"
for code in "$SPARKLE_VERSION/XPCServices/Installer.xpc" "$SPARKLE_VERSION/XPCServices/Downloader.xpc" \
    "$SPARKLE_VERSION/Autoupdate" "$SPARKLE_VERSION/Updater.app" "$SPARKLE_OUT"
do
    [ -e "$code" ] || fail "Sparkle has no ${code#"$SPARKLE_OUT"/}; its layout changed"
    codesign --verify --strict "$code" 2>/dev/null || fail "${code#"$APP"/} is not signed as Sparkle shipped it"
    codesign -dv "$code" 2>&1 | grep -q '^Signature=adhoc$' ||
        fail "${code#"$APP"/} is not signed ad hoc; see docs/gaps.md before signing it here"
done
# By the same list a build is named by, which compares the framework's
# symbolic links too, instead of following them.
. scripts/manifest.sh
[ "$(manifest "$SPARKLE_IN")" = "$(manifest "$SPARKLE_OUT")" ] ||
    fail "Sparkle.framework in the bundle differs from the pinned one"
FEED="$(plutil -extract SUFeedURL raw "$PLIST" 2>/dev/null)" || fail "Info.plist has no SUFeedURL"
case "$FEED" in https://*) ;; *) fail "SUFeedURL is not an https address: $FEED" ;; esac
# A public EdDSA key is 32 bytes.
EDKEY="$(plutil -extract SUPublicEDKey raw "$PLIST" 2>/dev/null)" || fail "Info.plist has no SUPublicEDKey"
[ "$(printf %s "$EDKEY" | base64 -D 2>/dev/null | wc -c | tr -d ' ')" = 32 ] ||
    fail "SUPublicEDKey in Info.plist is not a public key; docs/releasing.md says where it comes from"
# Sparkle orders releases by this number alone.
case "$MANIJA_BUILD" in ''|*[!0-9]*) fail "the build number, $MANIJA_BUILD, is not a number" ;; esac

WANT_MIN="$(plutil -extract LSMinimumSystemVersion raw "$PLIST")"
PKG_MIN="$(sed -n 's/.*\.macOS(\.v\([0-9_]*\)).*/\1/p' Package.swift | head -1 | tr _ .)"
case "$PKG_MIN" in *.*) ;; *) PKG_MIN="$PKG_MIN.0" ;; esac
[ "$WANT_MIN" = "$PKG_MIN" ] ||
    fail "Info.plist says macOS $WANT_MIN or later, Package.swift says $PKG_MIN"

for arch in $ARCHS; do
    lipo "$EXE" -verify_arch "$arch" || fail "the binary has no $arch slice"
    minos="$(xcrun vtool -arch "$arch" -show-build "$EXE" | awk '/minos/{print $2}')"
    [ "$minos" = "$WANT_MIN" ] ||
        fail "the $arch slice needs macOS $minos, Info.plist says $WANT_MIN"
    if otool -arch "$arch" -l "$EXE" | grep -q 'segname __DWARF'; then
        fail "the $arch slice has debug information"
    fi
    if xcrun dsymutil -s -arch "$arch" "$EXE" 2>/dev/null | grep -q -E 'N_(OSO|SO|FUN|GSYM|STSYM) '; then
        fail "the $arch slice has debug symbols"
    fi
    lipo "$SPARKLE_VERSION/Sparkle" -verify_arch "$arch" || fail "Sparkle has no $arch slice"
    rpaths="$(otool -arch "$arch" -l "$EXE" | awk '/LC_RPATH/{r=1} r&&/ path /{print $2; r=0}' | grep -v '^/usr/lib/swift$' | tr '\n' ' ')"
    [ "$rpaths" = "$FRAMEWORKS_RPATH " ] ||
        fail "the $arch slice searches for libraries in $rpaths, not in $FRAMEWORKS_RPATH alone"
    # Everything it loads must come with macOS itself, but for the updater,
    # which is in the bundle.
    otool -arch "$arch" -L "$EXE" | tail -n +2 | awk '{print $1}' | while IFS= read -r lib; do
        case "$lib" in
            /System/Library/*|/usr/lib/*) ;;
            @rpath/Sparkle.framework/Versions/B/Sparkle) ;;
            *) echo "$lib" ;;
        esac
    done >"$OUT/foreign-libs"
    [ ! -s "$OUT/foreign-libs" ] || fail "the $arch slice loads $(tr '\n' ' ' <"$OUT/foreign-libs")"
    rm -f "$OUT/foreign-libs"
done

# Nothing of this machine anywhere in the bundle: none of its paths, in any
# spelling, nor its macOS build. The user and host names alone are not looked
# for: on GitHub's machines the user is "runner", an ordinary word, and a
# host can be called "localhost". Text
# kept as UTF-16 or compressed (in .car, .nib, .icns files) is not seen.
for needle in "$ROOT" "$STAGE" "${STAGE#/private}" "$HOME" "$DEVELOPER_DIR" \
    /Users/ /Volumes/ /var/folders/ /Applications/Xcode /Library/Developer/ \
    "$(sw_vers -buildVersion)"
do
    if grep -r -l -a -F -e "$needle" "$APP" >/dev/null 2>&1; then
        fail "the bundle contains $needle, which is of the machine that built it: $(grep -r -l -a -F -e "$needle" "$APP" | head -3 | tr '\n' ' ')"
    fi
done

# One line per file: digest, permissions, path. The digest of that list names
# the build.
manifest "$APP" >"$OUT/manifest.txt"
DIGEST="$(shasum -a 256 "$OUT/manifest.txt" | cut -d' ' -f1)"

VERSION="$(plutil -extract CFBundleShortVersionString raw "$PLIST")"
{
    echo "Manija $VERSION ($MANIJA_BUILD), commit $MANIJA_COMMIT"
    echo "  runs on     macOS $WANT_MIN or later, $ARCHS"
    echo "  built with  $(xcodebuild -version | tr '\n' ' ')/ $(swift --version 2>&1 | sed -n 's/.*\(Swift version [0-9.]*\).*/\1/p' | head -1) / SDK $(xcrun --sdk macosx --show-sdk-version)"
    echo "  size        $(du -sh "$APP" | cut -f1)"
    echo "  sha256      $DIGEST"
} >&2

if [ "$CHECK" = 1 ]; then
    echo "Building a second time to compare" >&2
    SECOND="$OUT-second"
    MANIJA_OUT="$SECOND" scripts/build-prod.sh >/dev/null 2>"$OUT/second-build.log" ||
        { cat "$OUT/second-build.log" >&2; fail "the second build failed"; }
    # The second run removed the folder this one built in.
    trap - EXIT
    if cmp -s "$OUT/manifest.txt" "$SECOND/manifest.txt"; then
        echo "Reproducible: the second build is identical." >&2
        rm -rf "$SECOND" "$OUT/second-build.log"
    else
        diff "$OUT/manifest.txt" "$SECOND/manifest.txt" >&2 || true
        fail "the second build differs in the files above; it is kept in $SECOND"
    fi
fi

if [ "$INSTALL" = 1 ]; then
    DEST="${MANIJA_INSTALL_DIR:-/Applications}/Manija.app"
    # -a: pgrep leaves out its own ancestors, and this script is often run
    # from a terminal inside the very app it is about to replace.
    if pgrep -a -f "$DEST/Contents/MacOS/Manija" >/dev/null 2>&1; then
        fail "$DEST is running; quit it, then run this again"
    fi
    rm -rf "$DEST"
    ditto "$APP" "$DEST"
    codesign --verify --strict --deep "$DEST" || fail "$DEST does not verify after the copy"
    [ "$(manifest "$DEST" | shasum -a 256 | cut -d' ' -f1)" = "$DIGEST" ] ||
        fail "$DEST differs from $APP"
    echo "Installed $DEST" >&2
fi

echo "$APP"
