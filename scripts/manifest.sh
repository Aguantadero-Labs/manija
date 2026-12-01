# Sourced by build-prod.sh and release.sh.
#
#   manifest <folder>
#
# prints one line per file in the folder: digest, permissions, path. The
# digest of that list names a build, so two bundles are the same when it is.

manifest() {
    # Sorted the same way whatever the caller's language settings are.
    (cd "$1" && find . \( -type f -o -type l \) | LC_ALL=C sort | while IFS= read -r f; do
        if [ -L "$f" ]; then
            printf 'link:%s  %s  %s\n' "$(readlink "$f")" "$(stat -f %Lp "$f")" "$f"
        else
            printf '%s  %s  %s\n' "$(shasum -a 256 "$f" | cut -d' ' -f1)" "$(stat -f %Lp "$f")" "$f"
        fi
    done)
}
