#!/bin/sh
# Downloads the latest release of Manija and puts it in /Applications.
#
#   curl -fsSL https://raw.githubusercontent.com/Aguantadero-Labs/manija/main/scripts/install.sh | sh
#
# Manija is not notarized by Apple, so a copy downloaded with a browser is
# held back by macOS until it is allowed in System Settings. What curl
# downloads is not marked as downloaded, so installed this way it opens
# straight away. That also means macOS checks nothing: you are trusting this
# repository. Read this script first if you like; it is short.
#
#   MANIJA_VERSION       the release to install, such as 0.1.0, not the latest
#   MANIJA_INSTALL_DIR   where to put it, not /Applications
#   MANIJA_BASE_URL      where the release's files are, not GitHub
set -eu

REPO=Aguantadero-Labs/manija

fail() { echo "error: $*" >&2; exit 1; }

# In a function, so that a download cut short runs nothing.
main() {
    [ "$(uname -s)" = Darwin ] || fail "Manija is a Mac app"

    VERSION="${MANIJA_VERSION:-}"
    if [ -z "$VERSION" ]; then
        # The page of the latest release redirects to the one of its tag.
        latest="$(curl -fsSL -o /dev/null -w '%{url_effective}' "https://github.com/$REPO/releases/latest")" ||
            fail "cannot find a release at github.com/$REPO"
        case "$latest" in
            */tag/v*) VERSION="${latest##*/tag/v}" ;;
            *) fail "$REPO has no release yet" ;;
        esac
    fi
    BASE="${MANIJA_BASE_URL:-https://github.com/$REPO/releases/download/v$VERSION}"
    ZIP="Manija-$VERSION.zip"
    DEST="${MANIJA_INSTALL_DIR:-/Applications}/Manija.app"

    # -a: pgrep leaves out its own ancestors, and this is often run from a
    # terminal inside the very app it is about to replace.
    if pgrep -a -f "$DEST/Contents/MacOS/Manija" >/dev/null 2>&1; then
        fail "$DEST is running; quit it, then run this again"
    fi
    [ -w "$(dirname "$DEST")" ] ||
        fail "cannot write to $(dirname "$DEST"); set MANIJA_INSTALL_DIR to a folder that exists and is yours"

    TMP="$(mktemp -d)"
    trap 'rm -rf "$TMP"' EXIT

    echo "Downloading Manija $VERSION" >&2
    curl -fsSL -o "$TMP/$ZIP" "$BASE/$ZIP" || fail "cannot download $BASE/$ZIP"
    curl -fsSL -o "$TMP/SHA256SUMS" "$BASE/SHA256SUMS" || fail "cannot download $BASE/SHA256SUMS"
    # Against a damaged download. It comes from the same place as the zip, so
    # it says nothing about who made it.
    (cd "$TMP" && grep -F "  $ZIP" SHA256SUMS | shasum -a 256 -c - >/dev/null 2>&1) ||
        fail "$ZIP does not match its digest in SHA256SUMS"

    ditto -x -k "$TMP/$ZIP" "$TMP/unpacked"
    APP="$TMP/unpacked/Manija.app"
    codesign --verify --strict --deep "$APP" || fail "the app in $ZIP does not verify"

    min="$(plutil -extract LSMinimumSystemVersion raw "$APP/Contents/Info.plist")"
    have="$(sw_vers -productVersion)"
    [ "${have%%.*}" -ge "${min%%.*}" ] ||
        fail "Manija $VERSION needs macOS $min or later; this is macOS $have"

    rm -rf "$DEST"
    ditto "$APP" "$DEST"
    echo "Installed $DEST" >&2
}

main "$@"
