#!/bin/sh
# Makes the files of a release in build/release, and puts them on GitHub.
#
#   scripts/release.sh             build, pack and check, signing nothing and
#                                  making no appcast.xml; upload nothing
#   scripts/release.sh --sign      the same, signed with the key in this Mac's
#                                  keychain: to try the signing itself
#   scripts/release.sh --tag       check, then tag the commit and push the tag,
#                                  which starts the release on GitHub
#   scripts/release.sh --publish   build, sign, then publish the release of
#                                  the tag on this commit; what the workflow runs
#   scripts/release.sh --unsigned  as with no option, by the name a workflow
#                                  run by hand calls it: what a fork's run
#                                  does, to check a release without the key
#
# Only --publish and --sign use the key. A trial signed as a matter of course
# left in build/release a feed and a zip any installed copy would take as an
# update, of a commit that was never released; --sign still does, so delete
# build/release once it has been looked at.
#
# A release starts with a tag. --tag makes it, and GitHub Actions
# (.github/workflows/release.yml) answers the push of a v* tag by running
# --publish, so a published version always has its tag on GitHub. --publish
# works on a Mac too, when Actions cannot be used.
#
# The version is CFBundleShortVersionString in Resources/Info.plist, written
# as semantic versioning has it (0.1.0-alpha, 0.1.0, 0.1.1), and the tag is
# v<version>. A release is of a commit on main: the script stops when there
# are changes not committed, when that version was already released, and when
# an earlier release is not behind this commit.
#
# What goes up:
#   Manija-<version>.zip   the production app, as scripts/build-prod.sh makes it
#   appcast.xml            what the app's updater reads: this version, its
#                          build number, what is new in it, and the zip's
#                          address and signature
#   SHA256SUMS             the digest of the zip, which scripts/install.sh checks
#   manifest.txt           every file of the app with its digest; its own
#                          digest is the sha256 line build-prod.sh prints, so
#                          anyone can build the tag and compare
#
# The app is signed ad hoc: there is no Developer ID and it is not notarized
# (see docs/gaps.md). The release notes say how to open it. What tells an
# installed copy that an update is ours is an EdDSA signature; the zip and the
# appcast are both signed. The private key comes from SPARKLE_PRIVATE_KEY when
# that is set, as it is in a tag's run of the workflow, from the secret of
# that name in the environment "release", and from this Mac's login keychain
# otherwise (see docs/releasing.md).
#
# The updater takes the release with the highest build number, which is the
# count of commits, so the order of releases is the order of their commits
# and the version is only what people are shown. Every release is published
# as GitHub's latest, the ones with -alpha in their name too: the updater's
# feed is releases/latest/download/appcast.xml, which skips a release marked
# as a pre-release. scripts/yank.sh takes a release back.
set -eu
cd "$(dirname "$0")/.."

MODE=build
UNSIGNED=1
case "$#:${1:-}" in
    0:) ;;
    1:--sign) UNSIGNED=0 ;;
    1:--tag) MODE=tag ;;
    1:--publish) MODE=publish UNSIGNED=0 ;;
    1:--unsigned) ;;
    *) echo "usage: scripts/release.sh [--sign | --tag | --publish | --unsigned]" >&2; exit 2 ;;
esac

fail() { echo "error: $*" >&2; exit 1; }

# The signing key leaves the environment at once, so nothing this script
# starts can read it: not the package manager, not the build, not the
# dependencies' manifests and code, which run during both. It is kept in a
# variable of this shell only, and written to a file only while Sparkle's
# tool uses it. GitHub's token, which can publish, is kept from the build too.
KEY_TEXT="${SPARKLE_PRIVATE_KEY:-}"
unset SPARKLE_PRIVATE_KEY
without_secrets() { env -u GH_TOKEN -u GITHUB_TOKEN "$@"; }

REPO=Aguantadero-Labs/manija
REPO_URL="https://github.com/$REPO"

VERSION="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
TAG="v$VERSION"
MIN="$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)"

# Semantic versioning 2.0.0, without build metadata (+...), which would end
# up in the tag and in the names of the files.
NUM='(0|[1-9][0-9]*)'
PRE='(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)'
printf '%s\n' "$VERSION" | grep -Eqx "$NUM\.$NUM\.$NUM(-$PRE(\.$PRE)*)?" ||
    fail "CFBundleShortVersionString in Resources/Info.plist is $VERSION, which is not a semantic version such as 0.1.0 or 0.1.0-alpha"

# What is new in this version: the list under its heading in CHANGELOG.md,
# one line an item. It opens the release notes and is what the update window
# shows.
CHANGES="$(awk -v heading="## $VERSION" '$0 == heading { on = 1; next } /^## / { on = 0 } on && /^- /' CHANGELOG.md)"
[ -n "$CHANGES" ] ||
    fail "CHANGELOG.md says nothing about $VERSION; add \"## $VERSION\" and under it a line starting with \"- \" for each change"
CHANGES_HTML="$(printf '%s\n' "$CHANGES" |
    sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's|^- \(.*\)$|<li>\1</li>|' | tr -d '\n')"

[ -z "$(git status --porcelain)" ] ||
    fail "there are uncommitted changes; a release is of a commit"
# The build number is the count of commits, and the updater goes by it alone.
[ "$(git rev-parse --is-shallow-repository)" = false ] ||
    fail "this is a shallow clone, where the count of commits is not the build number"
# With every earlier release behind this commit, its number is higher than
# all of theirs, so every installed copy is offered this one.
for tag in $(git tag --list 'v*'); do
    [ "$tag" = "$TAG" ] && continue
    git merge-base --is-ancestor "$tag" HEAD ||
        fail "$tag is not behind this commit; its build number could be the higher one, and its copies would never be offered $TAG"
done
# A tag is of this version's commit and no other.
TAGGED="$(git rev-parse -q --verify "refs/tags/$TAG^{commit}" || true)"
if [ -n "$TAGGED" ] && [ "$TAGGED" != "$(git rev-parse HEAD)" ]; then
    fail "$TAG is on another commit; raise CFBundleShortVersionString in Resources/Info.plist"
fi
if [ "$MODE" != build ]; then
    git remote get-url origin >/dev/null 2>&1 || fail "there is no remote called origin"
    git fetch -q origin
    git merge-base --is-ancestor HEAD origin/main ||
        fail "this commit is not on origin's main; a release is of a commit there"
fi

if [ "$MODE" = tag ]; then
    [ -z "$TAGGED" ] || fail "$TAG exists already; raise CFBundleShortVersionString in Resources/Info.plist"
    [ -z "$(git ls-remote --tags origin "refs/tags/$TAG")" ] ||
        fail "$TAG is on origin already, and not here; fetch the tags"
    git tag -a "$TAG" -m "Manija $VERSION"
    git push origin "$TAG"
    echo "Pushed $TAG. GitHub Actions builds and publishes it: $REPO_URL/actions/workflows/release.yml" >&2
    exit 0
fi

if [ "$MODE" = publish ]; then
    command -v gh >/dev/null || fail "publishing needs the GitHub CLI, gh"
    [ -n "$TAGGED" ] || fail "there is no tag $TAG on this commit; scripts/release.sh --tag makes it"
    [ -n "$(git ls-remote --tags origin "refs/tags/$TAG")" ] ||
        fail "$TAG is not on origin; a published version has its tag there"
    # A draft counts: a version that was taken back is not published again.
    if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
        fail "there is a release for $TAG already, published or taken back; a version is released once"
    fi
fi

# Sparkle's tools, as the release Package.resolved pins ships them.
. scripts/xcode.sh
without_secrets swift package resolve --only-use-versions-from-resolved-file >/dev/null ||
    fail "cannot fetch the dependencies Package.resolved pins"
SPARKLE_BIN="$(pwd -P)/.build/artifacts/sparkle/Sparkle/bin"
[ -x "$SPARKLE_BIN/sign_update" ] && [ -x "$SPARKLE_BIN/generate_keys" ] ||
    fail "Sparkle's tools are not in $SPARKLE_BIN"
# The key that signs has to be the one installed copies check against. A
# release signed with another would be refused by all of them.
WANT_KEY="$(plutil -extract SUPublicEDKey raw Resources/Info.plist)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
if [ "$UNSIGNED" = 1 ]; then
    # No key at all: the app and its digest are the same either way, since the
    # EdDSA signature is of the zip and is not inside the app.
    WHERE="nowhere" HAVE_KEY="$WANT_KEY"
    sign() { fail "an unsigned build signs nothing"; }
elif [ -n "$KEY_TEXT" ]; then
    # As generate_keys -x writes it: the key's 32 bytes in base64. It goes to
    # Sparkle's tool in a file only this script can read, never on a command
    # line, and is deleted as soon as the tool is done; the public half is
    # worked out from it to compare.
    WHERE="SPARKLE_PRIVATE_KEY"
    put_key() { (umask 077 && printf '%s' "$KEY_TEXT" >"$TMP/key"); }
    put_key
    cat >"$TMP/public.swift" <<'SWIFT'
import CryptoKit
import Foundation
let text = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
guard let seed = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else { exit(1) }
print(key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
    HAVE_KEY="$(xcrun swift "$TMP/public.swift" "$TMP/key" 2>/dev/null)" ||
        { rm -f "$TMP/key"; fail "SPARKLE_PRIVATE_KEY is not a key as generate_keys -x writes one"; }
    rm -f "$TMP/key"
    sign() {
        put_key
        "$SPARKLE_BIN/sign_update" --ed-key-file "$TMP/key" "$@" && signed=0 || signed=$?
        rm -f "$TMP/key"
        return "$signed"
    }
else
    WHERE="this Mac's keychain"
    HAVE_KEY="$("$SPARKLE_BIN/generate_keys" -p 2>/dev/null)" ||
        fail "there is no signing key in this Mac's login keychain; docs/releasing.md says how to bring it here"
    sign() { "$SPARKLE_BIN/sign_update" "$@"; }
fi
[ "$HAVE_KEY" = "$WANT_KEY" ] ||
    fail "the signing key in $WHERE ($HAVE_KEY) is not SUPublicEDKey in Resources/Info.plist ($WANT_KEY)"

REL=build/release
ZIP="Manija-$VERSION.zip"
rm -rf "$REL"
mkdir -p "$REL"

without_secrets scripts/build-prod.sh --check-reproducible >/dev/null 2>"$REL/build.log" ||
    { cat "$REL/build.log" >&2; fail "the production build failed"; }
cat "$REL/build.log" >&2
APP=build/prod/Manija.app
DIGEST="$(shasum -a 256 build/prod/manifest.txt | cut -d' ' -f1)"

# Nothing of this Mac's Finder goes in: no resource forks, no extended
# attributes. The signature is inside the bundle and needs neither.
# A zip stores local time, so it is told the time is UTC: the files then
# carry the commit's time wherever the release is made, and not the offset of
# the machine that made it.
TZ=UTC ditto -c -k --keepParent --norsrc --noextattr "$APP" "$REL/$ZIP"

# What comes out of the zip must be what went in.
. scripts/manifest.sh
UNPACKED="$TMP/unpacked"
mkdir "$UNPACKED"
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
if [ "$UNSIGNED" = 0 ]; then
SIGNATURE="$(sign -p "$REL/$ZIP")" || fail "cannot sign $ZIP"
sign --verify "$REL/$ZIP" "$SIGNATURE" >/dev/null ||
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
            <description><![CDATA[<ul>$CHANGES_HTML</ul>]]></description>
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
sign "$REL/appcast.xml" >/dev/null || fail "cannot sign appcast.xml"
sign --verify "$REL/appcast.xml" >/dev/null ||
    fail "the signature of appcast.xml does not verify"
xmllint --noout "$REL/appcast.xml" || fail "appcast.xml is not well formed"
fi

# The lines build-prod.sh ends with: version, commit, what it runs on, what
# built it, size and digest.
SUMMARY="$(sed -n '/^Manija /,/^  sha256 /p' "$REL/build.log")"
rm "$REL/build.log"
cat >"$REL/notes.md" <<EOF
### What is new

$CHANGES

### Installing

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
of the app. To check this release, run the Release workflow again from this
tag, on a fork if need be: it prints the same one. A build on another Mac
differs in the binary, because paths that differ between computers shape
it; docs/releasing.md says more.
EOF

echo "The release is in $REL:" >&2
(cd "$REL" && ls -l) >&2

if [ "$UNSIGNED" = 1 ]; then
    echo "Nothing was signed or uploaded, and there is no appcast.xml. The sha256 above is" >&2
    echo "what to compare with the release's notes. scripts/release.sh --tag tags $TAG and" >&2
    echo "pushes it, which publishes it." >&2
    exit 0
fi
if [ "$MODE" = build ]; then
    echo "Nothing was uploaded. $REL holds a feed and a zip signed with the key, which an" >&2
    echo "installed copy would take as an update: delete it once you have looked." >&2
    exit 0
fi

# --latest, and never --prerelease: releases/latest, which the updater's
# feed, the installer and the website all go by, is then this release.
gh release create "$TAG" --repo "$REPO" --verify-tag --latest --title "Manija $VERSION" --notes-file "$REL/notes.md" \
    "$REL/$ZIP" "$REL/appcast.xml" "$REL/SHA256SUMS" "$REL/manifest.txt"

# What installed copies and the installer will now be given must be what was
# made here. GitHub can take a moment to serve a new release as the latest.
for file in appcast.xml "$ZIP"; do
    tries=0
    until curl -fsSL -o "$TMP/served" "$REPO_URL/releases/latest/download/$file" &&
        cmp -s "$TMP/served" "$REL/$file"
    do
        tries=$((tries + 1))
        [ "$tries" -lt 10 ] ||
            fail "$REPO_URL/releases/latest/download/$file is not the $file that was just published; look at the release, and take it back with scripts/yank.sh $VERSION if it is wrong"
        perl -e 'select(undef, undef, undef, 6)'
    done
done
echo "Published $TAG, and the latest release serves it: $REPO_URL/releases/tag/$TAG" >&2
