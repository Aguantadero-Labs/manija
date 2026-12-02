#!/bin/sh
# Takes a published release back.
#
#   scripts/yank.sh <version> [reason]     scripts/yank.sh 0.1.2-alpha "loses tabs at launch"
#
# The release becomes a draft on GitHub, which only the maintainers see, and
# the newest release that is left becomes the latest. From then on the
# updater's feed, scripts/install.sh and the website give that one. The tag
# stays: the version was published, and its number is not used again.
#
# What this cannot do: a copy that already has the version keeps it, and the
# updater never goes back to a lower build. Those copies are helped only by a
# new release, with a higher version, from a later commit.
#
# To put a release back: gh release edit v<version> --draft=false --latest
set -eu

fail() { echo "error: $*" >&2; exit 1; }

REPO=Aguantadero-Labs/manija
REPO_URL="https://github.com/$REPO"
[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo "usage: scripts/yank.sh <version> [reason]" >&2; exit 2; }
TAG="v${1#v}"
REASON="${2:-}"
command -v gh >/dev/null || fail "this needs the GitHub CLI, gh"

STATE="$(gh release view "$TAG" --repo "$REPO" --json isDraft --jq .isDraft 2>/dev/null)" ||
    fail "there is no release for $TAG"
[ "$STATE" = false ] || fail "$TAG was taken back already"

# The newest of the others, by when each was published.
PREVIOUS="$(gh release list --repo "$REPO" --exclude-drafts --exclude-pre-releases --limit 100 \
    --json tagName,publishedAt --jq "[.[] | select(.tagName != \"$TAG\")] | sort_by(.publishedAt) | last | .tagName // empty")"

NOTES="$(mktemp)"
trap 'rm -f "$NOTES"' EXIT
{
    echo "**Taken back on $(date -u +%Y-%m-%d)${REASON:+: $REASON}.** Do not install this version."
    echo
    gh release view "$TAG" --repo "$REPO" --json body --jq .body
} >"$NOTES"
gh release edit "$TAG" --repo "$REPO" --draft --notes-file "$NOTES" >/dev/null
echo "$TAG is a draft now." >&2

if [ -z "$PREVIOUS" ]; then
    echo "It was the only release: there is no latest one now, so the updater's feed," >&2
    echo "the installer and the website's download find nothing until the next release." >&2
    exit 0
fi
gh release edit "$PREVIOUS" --repo "$REPO" --latest >/dev/null

# The address the feed and the installer go by must lead to the other release.
tries=0
until [ "$(curl -fsSL -o /dev/null -w '%{url_effective}' "$REPO_URL/releases/latest")" = "$REPO_URL/releases/tag/$PREVIOUS" ]; do
    tries=$((tries + 1))
    [ "$tries" -lt 10 ] || fail "$REPO_URL/releases/latest does not lead to $PREVIOUS; look at the releases on GitHub"
    perl -e 'select(undef, undef, undef, 6)'
done
echo "The latest release is $PREVIOUS again." >&2
echo "Copies that already took $TAG keep it; they need a new release with a higher version." >&2
