#!/bin/sh
# Makes the files of a release in build/release, and with --publish puts them
# on GitHub.
#
#   scripts/release.sh             build, pack and check; upload nothing
#   scripts/release.sh --publish   then tag the commit and publish the release
#
# The version is CFBundleShortVersionString in Resources/Info.plist, written
# as semantic versioning has it (0.1.0-alpha, 0.1.0, 0.1.1), and the tag is
# v<version>. A release is of a commit: the script stops when there are
# changes not committed, when that version was already released, and when an
# earlier release is not behind this commit.
#
# What goes up:
#   Manija-<version>.zip   the production app, as scripts/build-prod.sh makes it
#   appcast.xml            what the app's updater reads: this version, its
#                          build number, and the zip's address and signature
#   SHA256SUMS             the digest of the zip, which scripts/install.sh checks
#   manifest.txt           every file of the app with its digest; its own
#                          digest is the sha256 line build-prod.sh prints, so
#                          anyone can build the tag and compare
#
# The app is signed ad hoc: there is no Developer ID and it is not notarized
# (see docs/gaps.md). The release notes say how to open it. What tells an
# installed copy that an update is ours is an EdDSA signature, made here with
# the private key in this Mac's login keychain (see docs/building.md); the
# zip and the appcast are both signed with it.
#
# The updater takes the release with the highest build number, which is the
# count of commits, so the order of releases is the order of their commits
# and the version is only what people are shown. Every release is published
# as GitHub's latest, the ones with -alpha in their name too: the updater's
# feed is releases/latest/download/appcast.xml, which skips a release marked
# as a pre-release.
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

# Semantic versioning 2.0.0, without build metadata (+...), which would end
# up in the tag and in the names of the files.
NUM='(0|[1-9][0-9]*)'
PRE='(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)'
printf '%s\n' "$VERSION" | grep -Eqx "$NUM\.$NUM\.$NUM(-$PRE(\.$PRE)*)?" ||
    fail "CFBundleShortVersionString in Resources/Info.plist is $VERSION, which is not a semantic version such as 0.1.0 or 0.1.0-alpha"

[ -z "$(git status --porcelain)" ] ||
    fail "there are uncommitted changes; a release is of a commit"
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    fail "$TAG exists already; raise CFBundleShortVersionString in Resources/Info.plist"
fi
# The build number is the count of commits, and the updater goes by it alone.
[ "$(git rev-parse --is-shallow-repository)" = false ] ||
    fail "this is a shallow clone, where the count of commits is not the build number"
# With every earlier release behind this commit, its number is higher than
# all of theirs, so every installed copy is offered this one.
for tag in $(git tag --list 'v*'); do
    git merge-base --is-ancestor "$tag" HEAD ||
        fail "$tag is not behind this commit; its build number could be the higher one, and its copies would never be offered $TAG"
done
if [ "$PUBLISH" = 1 ]; then
    command -v gh >/dev/null || fail "publishing needs the GitHub CLI, gh"
    git remote get-url origin >/dev/null 2>&1 || fail "there is no remote called origin"
    git fetch -q origin
    [ -n "$(git branch -r --contains HEAD)" ] ||
        fail "this commit is not on origin; push it first"
fi

# Sparkle's tools, as the release Package.resolved pins ships them.
. scripts/xcode.sh
swift package resolve --only-use-versions-from-resolved-file >/dev/null ||
    fail "cannot fetch the dependencies Package.resolved pins"
SPARKLE_BIN="$(pwd -P)/.build/artifacts/sparkle/Sparkle/bin"
[ -x "$SPARKLE_BIN/sign_update" ] && [ -x "$SPARKLE_BIN/generate_keys" ] ||
    fail "Sparkle's tools are not in $SPARKLE_BIN"
# The key this Mac signs with has to be the one installed copies check
# against. A release signed with another would be refused by all of them.
WANT_KEY="$(plutil -extract SUPublicEDKey raw Resources/Info.plist)"
HAVE_KEY="$("$SPARKLE_BIN/generate_keys" -p 2>/dev/null)" ||
    fail "there is no signing key in this Mac's login keychain; docs/building.md says how to bring it here"
[ "$HAVE_KEY" = "$WANT_KEY" ] ||
    fail "the signing key in this Mac's keychain ($HAVE_KEY) is not SUPublicEDKey in Resources/Info.plist ($WANT_KEY)"

REPO_URL=https://github.com/Aguantadero-Labs/manija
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

# The appcast: the one release the updater is told about. It is written by
# hand, not by Sparkle's generate_appcast, which wants a folder of every
# release there has been and stamps the date of the run; this one is the same
# whenever it is made (an EdDSA signature of the same bytes is the same too).
BUILD="$(plutil -extract CFBundleVersion raw "$UNPACKED/Manija.app/Contents/Info.plist")"
[ "$(plutil -extract SUPublicEDKey raw "$UNPACKED/Manija.app/Contents/Info.plist")" = "$WANT_KEY" ] ||
    fail "the app in $ZIP does not carry the key $WANT_KEY"
FEED="$(plutil -extract SUFeedURL raw "$UNPACKED/Manija.app/Contents/Info.plist")"
[ "$FEED" = "$REPO_URL/releases/latest/download/appcast.xml" ] ||
    fail "the app reads its updates from $FEED, and this release puts them at $REPO_URL/releases/latest/download/appcast.xml"
SIGNATURE="$("$SPARKLE_BIN/sign_update" -p "$REL/$ZIP")" || fail "cannot sign $ZIP"
"$SPARKLE_BIN/sign_update" --verify "$REL/$ZIP" "$SIGNATURE" >/dev/null ||
    fail "the signature of $ZIP does not verify"
cat >"$REL/appcast.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
    <channel>
        <title>Manija</title>
        <link>$REPO_URL/releases</link>
        <item>
            <title>$VERSION</title>
            <link>$REPO_URL/releases/tag/$TAG</link>
            <pubDate>$(LC_ALL=C date -u -r "$(git log -1 --format=%ct)" '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
            <sparkle:version>$BUILD</sparkle:version>
            <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>$MIN</sparkle:minimumSystemVersion>
            <enclosure url="$REPO_URL/releases/download/$TAG/$ZIP" length="$(stat -f %z "$REL/$ZIP")" type="application/octet-stream" sparkle:edSignature="$SIGNATURE"/>
        </item>
    </channel>
</rss>
EOF
# The app takes no feed that is not signed (SURequireSignedFeed). This puts
# the signature in the file itself, as a comment at its end.
"$SPARKLE_BIN/sign_update" "$REL/appcast.xml" >/dev/null || fail "cannot sign appcast.xml"
"$SPARKLE_BIN/sign_update" --verify "$REL/appcast.xml" >/dev/null ||
    fail "the signature of appcast.xml does not verify"
xmllint --noout "$REL/appcast.xml" || fail "appcast.xml is not well formed"

# The lines build-prod.sh ends with: version, commit, what it runs on, what
# built it, size and digest.
SUMMARY="$(sed -n '/^Manija /,/^  sha256 /p' "$REL/build.log")"
rm "$REL/build.log"
cat >"$REL/notes.md" <<EOF
Download **$ZIP**, unzip it and move Manija to Applications. A copy of
Manija that is already installed offers this update by itself, or from
**Manija > Check for Updates…**.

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
(cd "$REL" && ls -l "$ZIP" appcast.xml SHA256SUMS manifest.txt notes.md) >&2

if [ "$PUBLISH" = 0 ]; then
    echo "Nothing was uploaded. scripts/release.sh --publish tags $TAG and publishes it." >&2
    exit 0
fi

git tag -a "$TAG" -m "Manija $VERSION"
git push origin "$TAG"
# --latest, and never --prerelease: releases/latest, which the updater's
# feed, the installer and the website all go by, is then this release.
gh release create "$TAG" --verify-tag --latest --title "Manija $VERSION" --notes-file "$REL/notes.md" \
    "$REL/$ZIP" "$REL/appcast.xml" "$REL/SHA256SUMS" "$REL/manifest.txt"
