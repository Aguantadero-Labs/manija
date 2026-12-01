#!/bin/sh
# Makes the files of a release in build/release, and with --publish puts them
# on GitHub.
#
#   scripts/release.sh             build, pack and check; upload nothing
#   scripts/release.sh --publish   then tag the commit and publish the release
#
# The version is CFBundleShortVersionString in Resources/Info.plist and the
# tag is v<version>. A release is of a commit: the script stops when there are
# changes not committed, and when that version was already released.
#
# What goes up:
#   Manija-<version>.zip   the production app, as scripts/build-prod.sh makes it
#   SHA256SUMS             the digest of the zip, which scripts/install.sh checks
#   manifest.txt           every file of the app with its digest; its own
#                          digest is the sha256 line build-prod.sh prints, so
#                          anyone can build the tag and compare
#
# The app is signed ad hoc: there is no Developer ID and it is not notarized
# (see docs/gaps.md). The release notes say how to open it.
set -eu
cd "$(dirname "$0")/.."

PUBLISH=0
for arg in "$@"; do
    case "$arg" in
        --publish) PUBLISH=1 ;;
        *) echo "usage: scripts/release.sh [--publish]" >&2; exit 2 ;;
    esac
done

fail() { echo "error: $*" >&2; exit 1; }

VERSION="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
TAG="v$VERSION"
MIN="$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)"

[ -z "$(git status --porcelain)" ] ||
    fail "there are uncommitted changes; a release is of a commit"
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    fail "$TAG exists already; raise CFBundleShortVersionString in Resources/Info.plist"
fi
if [ "$PUBLISH" = 1 ]; then
    command -v gh >/dev/null || fail "publishing needs the GitHub CLI, gh"
    git remote get-url origin >/dev/null 2>&1 || fail "there is no remote called origin"
    git fetch -q origin
    [ -n "$(git branch -r --contains HEAD)" ] ||
        fail "this commit is not on origin; push it first"
fi

REL=build/release
ZIP="Manija-$VERSION.zip"
rm -rf "$REL"
mkdir -p "$REL"

scripts/build-prod.sh --check-reproducible >/dev/null 2>"$REL/build.log" ||
    { cat "$REL/build.log" >&2; fail "the production build failed"; }
cat "$REL/build.log" >&2
APP=build/prod/Manija.app
DIGEST="$(shasum -a 256 build/prod/manifest.txt | cut -d' ' -f1)"

# Nothing of this Mac's Finder goes in: no resource forks, no extended
# attributes. The signature is inside the bundle and needs neither.
ditto -c -k --keepParent --norsrc --noextattr "$APP" "$REL/$ZIP"

# What comes out of the zip must be what went in.
. scripts/manifest.sh
UNPACKED="$(mktemp -d)"
trap 'rm -rf "$UNPACKED"' EXIT
ditto -x -k "$REL/$ZIP" "$UNPACKED"
codesign --verify --strict --deep "$UNPACKED/Manija.app" ||
    fail "the app in $ZIP does not verify"
[ "$(manifest "$UNPACKED/Manija.app" | shasum -a 256 | cut -d' ' -f1)" = "$DIGEST" ] ||
    fail "the app in $ZIP differs from $APP"

cp build/prod/manifest.txt "$REL/manifest.txt"
(cd "$REL" && shasum -a 256 "$ZIP" >SHA256SUMS)

# The lines build-prod.sh ends with: version, commit, what it runs on, what
# built it, size and digest.
SUMMARY="$(sed -n '/^Manija /,/^  sha256 /p' "$REL/build.log")"
rm "$REL/build.log"
cat >"$REL/notes.md" <<EOF
Download **$ZIP**, unzip it and move Manija to Applications.

It needs macOS $MIN or later and runs on Apple silicon and Intel Macs. The
Intel half has never been run.

### Opening it the first time

Manija is not notarized by Apple, so macOS will not open a downloaded copy
until you allow it:

1. Open Manija. macOS says it could not verify the app; choose **Done**.
2. Open **System Settings > Privacy & Security**, scroll to **Security** and
   choose **Open Anyway** next to the line about Manija.
3. Confirm with your password or Touch ID. It opens normally from then on.

The README has two ways that skip this: an install command and building it
yourself.

### This build

\`\`\`
$SUMMARY
\`\`\`

The \`sha256\` above is the digest of \`manifest.txt\`, which lists every file
of the app. \`scripts/build-prod.sh\` at this tag, with the same Xcode, prints
the same one.
EOF

echo "The release is in $REL:" >&2
(cd "$REL" && ls -l "$ZIP" SHA256SUMS manifest.txt notes.md) >&2

if [ "$PUBLISH" = 0 ]; then
    echo "Nothing was uploaded. scripts/release.sh --publish tags $TAG and publishes it." >&2
    exit 0
fi

git tag -a "$TAG" -m "Manija $VERSION"
git push origin "$TAG"
gh release create "$TAG" --verify-tag --title "Manija $VERSION" --notes-file "$REL/notes.md" \
    "$REL/$ZIP" "$REL/SHA256SUMS" "$REL/manifest.txt"
