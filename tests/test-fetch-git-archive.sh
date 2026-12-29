#!/usr/bin/env bash
# Offline unit test for fetch_git_archive() in scripts/build-local-pkgs.sh.
# Extracts the real function (avoiding the script's root/chroot guards) and
# exercises it against a temporary local bare git repo:
#   - annotated tag resolves to its peeled commit SHA (not the tag object SHA)
#   - raw 40-hex commit SHA fetches and archives deterministically
#   - repeated invocations produce byte-identical .tar files
#   - mismatched expected commit fails cleanly and leaves no .part or temp dir
#   - existing destination tarball is reused without re-fetching
#
# Run from tests/run.sh or directly: bash tests/test-fetch-git-archive.sh
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
SCRIPT=$REPO/scripts/build-local-pkgs.sh
. "$HERE/lib.sh"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/elish-fga-test.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

# Extract fetch_git_archive() verbatim from scripts/build-local-pkgs.sh.
FUNC_FILE="$WORK/fetch_git_archive.sh"
sed -n '/^fetch_git_archive() {/,/^}/p' "$SCRIPT" >"$FUNC_FILE"
grep -q '^fetch_git_archive() {' "$FUNC_FILE" || { bad "could not extract fetch_git_archive()"; exit 1; }
grep -q '^}$' "$FUNC_FILE" || { bad "extracted fetch_git_archive() is incomplete"; exit 1; }
# shellcheck source=/dev/null
. "$FUNC_FILE"

# Build a small local git repository with both a commit and an annotated tag.
SRC="$WORK/src"
BARE="$WORK/origin.git"
mkdir -p "$SRC"
git init -q -b main "$SRC"
git -C "$SRC" config user.name "Elish Test"
git -C "$SRC" config user.email "test@example.invalid"
printf 'hello world\n' >"$SRC/README.txt"
git -C "$SRC" add README.txt
GIT_AUTHOR_DATE="2026-01-01T00:00:00Z" GIT_COMMITTER_DATE="2026-01-01T00:00:00Z" \
    git -C "$SRC" commit -q -m "initial"
COMMIT=$(git -C "$SRC" rev-parse HEAD)
GIT_COMMITTER_DATE="2026-02-01T00:00:00Z" \
    git -C "$SRC" tag -a v1.0 -m "annotated release v1.0"
TAG_OBJ=$(git -C "$SRC" rev-parse v1.0)
[ "$TAG_OBJ" != "$COMMIT" ] || { bad "test setup error: annotated tag equals commit"; exit 1; }
git clone -q --bare "$SRC" "$BARE"

export TMPDIR="$WORK/tmp"
mkdir -p "$TMPDIR"

# 1. Annotated tag must peel to commit SHA and match commit archive byte-for-byte.
TAR_TAG="$WORK/demo-tag.tar"
TAR_SHA="$WORK/demo-sha.tar"
if fetch_git_archive "file://$BARE" "v1.0" "$COMMIT" "demo-1.0/" "$TAR_TAG"; then
    pass "annotated tag fetch succeeds with peeled commit SHA"
else
    bad "annotated tag fetch failed"
fi

if fetch_git_archive "file://$BARE" "$COMMIT" "$COMMIT" "demo-1.0/" "$TAR_SHA"; then
    pass "raw 40-hex commit SHA fetch succeeds"
else
    bad "raw 40-hex commit SHA fetch failed"
fi

SHA_TAG=$(sha256sum "$TAR_TAG" | cut -d' ' -f1)
SHA_SHA=$(sha256sum "$TAR_SHA" | cut -d' ' -f1)
if [ "$SHA_TAG" = "$SHA_SHA" ]; then
    pass "annotated tag and raw commit SHA produce identical tar ($SHA_TAG)"
else
    bad "annotated tag ($SHA_TAG) != raw commit SHA ($SHA_SHA)"
fi

if tar -tf "$TAR_TAG" | grep -qx 'demo-1.0/README.txt'; then
    pass "archive carries expected prefix"
else
    bad "archive missing demo-1.0/README.txt"
fi

# 2. Wrong expected commit must fail and leave no tarball, .part, or temp dir.
TAR_BAD="$WORK/demo-bad.tar"
BAD_COMMIT="0000000000000000000000000000000000000000"
if fetch_git_archive "file://$BARE" "v1.0" "$BAD_COMMIT" "demo-1.0/" "$TAR_BAD" 2>/dev/null; then
    bad "mismatched commit unexpectedly succeeded"
else
    pass "mismatched commit rejected"
fi
[ ! -e "$TAR_BAD" ] && [ ! -e "$TAR_BAD.part" ] \
    && pass "failed fetch leaves no tarball or .part file" \
    || bad "failed fetch left stale output behind"
LEFTOVERS=$(find "$TMPDIR" -mindepth 1 -maxdepth 1)
[ -z "$LEFTOVERS" ] \
    && pass "temp dir cleaned up on failure" \
    || bad "temp dir leaked: $LEFTOVERS"

# 3. Existing destination tarball is reused immediately.
printf 'cached-sentinel\n' >"$WORK/cached.tar"
if fetch_git_archive "file://$WORK/nonexistent.git" "v1.0" "$COMMIT" "demo-1.0/" "$WORK/cached.tar" \
    && [ "$(cat "$WORK/cached.tar")" = "cached-sentinel" ]; then
    pass "existing tarball short-circuits fetch"
else
    bad "existing tarball was not reused"
fi

# 4. Failed fetch (missing repo) cleans up temp dir and leaves no .part.
if fetch_git_archive "file://$WORK/missing.git" "v1.0" "$COMMIT" "demo-1.0/" "$WORK/miss.tar" 2>/dev/null; then
    bad "missing repo fetch unexpectedly succeeded"
else
    pass "missing repo fetch fails"
fi
[ ! -e "$WORK/miss.tar" ] && [ ! -e "$WORK/miss.tar.part" ] \
    && pass "missing repo fetch leaves no tarball or .part" \
    || bad "missing repo fetch left output behind"
LEFTOVERS=$(find "$TMPDIR" -mindepth 1 -maxdepth 1)
[ -z "$LEFTOVERS" ] \
    && pass "temp dir cleaned up after fetch failure" \
    || bad "temp dir leaked after fetch failure: $LEFTOVERS"

summary "test-fetch-git-archive.sh"
