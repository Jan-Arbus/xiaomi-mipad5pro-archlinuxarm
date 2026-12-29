#!/usr/bin/env bash
# tests/test-f2fs-loop-guard.sh - unprivileged regression for F5 stale loop
# device cleanup and explicit loop lifecycle in scripts/make-f2fs-image-root.sh.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
SCRIPT="$REPO/scripts/make-f2fs-image-root.sh"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/elish-loop-guard.XXXXXX") || exit 1
trap 'rm -rf -- "$TMP"' EXIT

MOCK_BIN="$TMP/bin"
STATE="$TMP/state"
mkdir -p "$MOCK_BIN" "$STATE"
FAILED=0

t_ok()  { printf '  PASS %s\n' "$*"; }
t_bad() { printf '  FAIL %s\n' "$*"; FAILED=$((FAILED + 1)); }

cat > "$MOCK_BIN/losetup" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
STATE="${MOCK_STATE:?}"
printf 'losetup %s\n' "$*" >> "$STATE/calls.log"
if [ "${1:-}" = "-j" ]; then
    target="${2:-}"
    [ -f "$STATE/loops" ] || exit 0
    while IFS='|' read -r dev path; do
        [ -n "$dev" ] || continue
        if [ "$path" = "$target" ]; then
            printf '%s: [0001]:1234 (%s)\n' "$dev" "$path"
        fi
    done < "$STATE/loops"
    exit 0
fi
if [ "${1:-}" = "-d" ]; then
    dev="${2:-}"
    if [ -f "$STATE/fail_detach" ] && grep -qxF "$dev" "$STATE/fail_detach"; then
        echo "losetup: $dev: detach failed" >&2
        exit 1
    fi
    if [ -f "$STATE/sticky_detach" ] && grep -qxF "$dev" "$STATE/sticky_detach"; then
        exit 0
    fi
    if [ -f "$STATE/loops" ]; then
        grep -v "^${dev}|" "$STATE/loops" > "$STATE/loops.tmp" || true
        mv "$STATE/loops.tmp" "$STATE/loops"
    fi
    exit 0
fi
echo "mock losetup: unexpected args: $*" >&2
exit 2
MOCK

cat > "$MOCK_BIN/findmnt" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
STATE="${MOCK_STATE:?}"
printf 'findmnt %s\n' "$*" >> "$STATE/calls.log"
dev=""
while [ $# -gt 0 ]; do
    case "$1" in
        -S) dev="${2:-}"; shift 2 ;;
        *) shift ;;
    esac
done
[ -f "$STATE/mounts" ] || exit 0
while IFS='|' read -r mdev mp; do
    [ -n "$mdev" ] || continue
    if [ "$mdev" = "$dev" ]; then
        printf '%s\n' "$mp"
    fi
done < "$STATE/mounts"
MOCK

cat > "$MOCK_BIN/umount" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
STATE="${MOCK_STATE:?}"
printf 'umount %s\n' "$*" >> "$STATE/calls.log"
mp="${1:-}"
if [ -f "$STATE/fail_umount" ] && grep -qxF "$mp" "$STATE/fail_umount"; then
    echo "umount: $mp: target is busy." >&2
    exit 32
fi
if [ -f "$STATE/mounts" ]; then
    grep -v "|${mp}$" "$STATE/mounts" > "$STATE/mounts.tmp" || true
    mv "$STATE/mounts.tmp" "$STATE/mounts"
fi
exit 0
MOCK

cat > "$MOCK_BIN/mountpoint" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
STATE="${MOCK_STATE:?}"
printf 'mountpoint %s\n' "$*" >> "$STATE/calls.log"
mp="${2:-}"
[ -f "$STATE/mounts" ] || exit 1
grep -q "|${mp}$" "$STATE/mounts"
MOCK

chmod 755 "$MOCK_BIN/losetup" "$MOCK_BIN/findmnt" "$MOCK_BIN/umount" "$MOCK_BIN/mountpoint"

reset_state() {
    rm -f "$STATE/calls.log" "$STATE/loops" "$STATE/mounts" \
          "$STATE/fail_detach" "$STATE/sticky_detach" "$STATE/fail_umount"
    : > "$STATE/calls.log"
    : > "$STATE/loops"
    : > "$STATE/mounts"
}

run_in_sandbox() {
    PATH="$MOCK_BIN:$PATH" MOCK_STATE="$STATE" bash -c '
        source "$1"
        shift
        "$@"
    ' _ "$SCRIPT" "$@"
}

printf '== f2fs loop-device guard regression (F5) ==\n'

# (a) No stale loops -> succeeds cleanly
reset_state
NEW_A="$TMP/a.rootnew"
touch "$NEW_A"
if out=$(run_in_sandbox release_stale_loops "$NEW_A" 2>&1) \
    && ! grep -q '^umount ' "$STATE/calls.log" \
    && ! grep -q '^losetup -d ' "$STATE/calls.log"; then
    t_ok "(a) no stale loops succeeds without umount or losetup -d"
else
    t_bad "(a) unexpected behavior with no stale loops: $out"
    cat "$STATE/calls.log" | sed 's/^/    /'
fi

# (b) Unmounted orphan loop on .rootnew -> detaches via losetup -d, succeeds
reset_state
NEW_B="$TMP/b.rootnew"
touch "$NEW_B"
printf '/dev/loop7|%s\n' "$NEW_B" > "$STATE/loops"
if out=$(run_in_sandbox release_stale_loops "$NEW_B" 2>&1) \
    && grep -qx 'losetup -d /dev/loop7' "$STATE/calls.log" \
    && ! grep -q '^umount ' "$STATE/calls.log" \
    && [ ! -s "$STATE/loops" ]; then
    t_ok "(b) unmounted orphan loop is detached via losetup -d"
else
    t_bad "(b) orphan loop was not detached cleanly: $out"
    cat "$STATE/calls.log" | sed 's/^/    /'
fi

# (c) Mounted stale loop where plain umount succeeds -> unmounts, detaches, succeeds
reset_state
NEW_C="$TMP/c.rootnew"
MP_C="$TMP/mp-c"
touch "$NEW_C"
mkdir -p "$MP_C"
printf '/dev/loop8|%s\n' "$NEW_C" > "$STATE/loops"
printf '/dev/loop8|%s\n' "$MP_C" > "$STATE/mounts"
if out=$(run_in_sandbox release_stale_loops "$NEW_C" 2>&1) \
    && grep -qx "umount $MP_C" "$STATE/calls.log" \
    && grep -qx 'losetup -d /dev/loop8' "$STATE/calls.log" \
    && [ ! -s "$STATE/mounts" ] \
    && [ ! -s "$STATE/loops" ]; then
    t_ok "(c) mounted stale loop is cleanly unmounted then detached"
else
    t_bad "(c) mounted stale loop cleanup failed: $out"
    cat "$STATE/calls.log" | sed 's/^/    /'
fi

# (d) Busy mounted stale loop where plain umount fails -> fails closed, no losetup -d, preserves .rootnew
reset_state
NEW_D="$TMP/d.rootnew"
MP_D="$TMP/mp-d"
touch "$NEW_D"
mkdir -p "$MP_D"
printf '/dev/loop9|%s\n' "$NEW_D" > "$STATE/loops"
printf '/dev/loop9|%s\n' "$MP_D" > "$STATE/mounts"
printf '%s\n' "$MP_D" > "$STATE/fail_umount"
if out=$(run_in_sandbox release_stale_loops "$NEW_D" 2>&1); then
    t_bad "(d) busy mounted stale loop should have failed closed"
elif printf '%s\n' "$out" | grep -q '/dev/loop9' \
    && printf '%s\n' "$out" | grep -qF "$MP_D" \
    && ! grep -q '^losetup -d ' "$STATE/calls.log" \
    && [ -e "$NEW_D" ]; then
    t_ok "(d) busy mounted stale loop fails closed, skips losetup -d, preserves .rootnew"
else
    t_bad "(d) busy mount failure missing expected diagnostics or called losetup -d: $out"
    cat "$STATE/calls.log" | sed 's/^/    /'
fi

# (e1) Stale loop where losetup -d exits non-zero -> fails closed, preserves .rootnew
reset_state
NEW_E1="$TMP/e1.rootnew"
touch "$NEW_E1"
printf '/dev/loop10|%s\n' "$NEW_E1" > "$STATE/loops"
printf '/dev/loop10\n' > "$STATE/fail_detach"
if out=$(run_in_sandbox release_stale_loops "$NEW_E1" 2>&1); then
    t_bad "(e1) failing losetup -d should have failed closed"
elif printf '%s\n' "$out" | grep -q '/dev/loop10' && [ -e "$NEW_E1" ]; then
    t_ok "(e1) failing losetup -d fails closed and preserves .rootnew"
else
    t_bad "(e1) failing losetup -d lacked diagnostics or removed .rootnew: $out"
fi

# (e2) Stale loop where losetup -d exits 0 but loop stays attached -> fails closed, preserves .rootnew
reset_state
NEW_E2="$TMP/e2.rootnew"
touch "$NEW_E2"
printf '/dev/loop11|%s\n' "$NEW_E2" > "$STATE/loops"
printf '/dev/loop11\n' > "$STATE/sticky_detach"
if out=$(run_in_sandbox release_stale_loops "$NEW_E2" 2>&1); then
    t_bad "(e2) loop still attached after losetup -d should have failed closed"
elif printf '%s\n' "$out" | grep -q '/dev/loop11' && [ -e "$NEW_E2" ]; then
    t_ok "(e2) loop still attached after losetup -d fails closed and preserves .rootnew"
else
    t_bad "(e2) sticky loop lacked diagnostics or removed .rootnew: $out"
fi

# (f) cleanup() on unpublished failure -> unmounts $WORK, detaches $LOOPDEV, removes $WORK and $NEW
reset_state
NEW_F="$TMP/f.rootnew"
WORK_F="$TMP/work-f"
touch "$NEW_F"
mkdir -p "$WORK_F"
printf '/dev/loop12|%s\n' "$NEW_F" > "$STATE/loops"
printf '/dev/loop12|%s\n' "$WORK_F" > "$STATE/mounts"
if out=$(PATH="$MOCK_BIN:$PATH" MOCK_STATE="$STATE" \
        WORK="$WORK_F" NEW="$NEW_F" LOOPDEV=/dev/loop12 PUBLISHED=0 \
        bash -c 'source "$1"; cleanup' _ "$SCRIPT" 2>&1) \
    && grep -qx "umount $WORK_F" "$STATE/calls.log" \
    && grep -qx 'losetup -d /dev/loop12' "$STATE/calls.log" \
    && [ ! -d "$WORK_F" ] \
    && [ ! -e "$NEW_F" ]; then
    t_ok "(f) cleanup() unmounts WORK, detaches LOOPDEV, removes WORK and unpublished NEW"
else
    t_bad "(f) cleanup() unpublished failure incomplete: $out"
    cat "$STATE/calls.log" | sed 's/^/    /'
fi

# (g) cleanup() on unpublished failure when loop stays attached -> does NOT unlink $NEW
reset_state
NEW_G="$TMP/g.rootnew"
WORK_G="$TMP/work-g"
touch "$NEW_G"
mkdir -p "$WORK_G"
printf '/dev/loop13|%s\n' "$NEW_G" > "$STATE/loops"
printf '/dev/loop13|%s\n' "$WORK_G" > "$STATE/mounts"
printf '%s\n' "$WORK_G" > "$STATE/fail_umount"
printf '/dev/loop13\n' > "$STATE/fail_detach"
if out=$(PATH="$MOCK_BIN:$PATH" MOCK_STATE="$STATE" \
        WORK="$WORK_G" NEW="$NEW_G" LOOPDEV=/dev/loop13 PUBLISHED=0 \
        bash -c 'source "$1"; cleanup' _ "$SCRIPT" 2>&1) \
    && [ -e "$NEW_G" ]; then
    t_ok "(g) cleanup() preserves NEW when loop stays attached after failed unmount/detach"
else
    t_bad "(g) cleanup() unlinked NEW while loop was still attached: $out"
fi

# (h) cleanup() after PUBLISHED=1 -> preserves published image
reset_state
IMG_H="$TMP/h.img"
NEW_H="$TMP/h.rootnew"
WORK_H="$TMP/work-h"
touch "$IMG_H" "$NEW_H"
if out=$(PATH="$MOCK_BIN:$PATH" MOCK_STATE="$STATE" \
        WORK="$WORK_H" NEW="$NEW_H" LOOPDEV="" PUBLISHED=1 \
        bash -c 'source "$1"; cleanup' _ "$SCRIPT" 2>&1) \
    && [ -e "$IMG_H" ] \
    && [ -e "$NEW_H" ]; then
    t_ok "(h) cleanup() preserves published image when PUBLISHED=1"
else
    t_bad "(h) cleanup() disturbed image after PUBLISHED=1: $out"
fi

# (i) Static checks on scripts/make-f2fs-image-root.sh
static_ok=1
if grep -nE '(^|[^#])(\bumount\s+-l\b|\bmount\s+--rbind\b|\bkill\s+-9\b)' "$SCRIPT" | grep -vq ':[0-9]*:[[:space:]]*#'; then
    t_bad "(i) found forbidden umount -l / mount --rbind / kill -9 in make-f2fs-image-root.sh"
    static_ok=0
fi
if ! grep -q 'command -v losetup >/dev/null' "$SCRIPT"; then
    t_bad "(i) make-f2fs-image-root.sh does not require losetup"
    static_ok=0
fi
if ! grep -q 'LOOPDEV=$(losetup -f --show "$NEW")' "$SCRIPT"; then
    t_bad "(i) make-f2fs-image-root.sh does not use losetup -f --show"
    static_ok=0
fi
release_line=$(grep -n 'release_stale_loops "\$NEW"' "$SCRIPT" | head -n1 | cut -d: -f1 || true)
rm_line=$(grep -n 'rm -f "\$NEW"' "$SCRIPT" | head -n1 | cut -d: -f1 || true)
if [ -z "$release_line" ] || [ -z "$rm_line" ] || [ "$release_line" -ge "$rm_line" ]; then
    t_bad "(i) release_stale_loops \"\$NEW\" (line ${release_line:-none}) must appear before rm -f \"\$NEW\" (line ${rm_line:-none})"
    static_ok=0
fi
if [ "$static_ok" -eq 1 ]; then
    t_ok "(i) static checks pass (no umount -l/mount --rbind/kill -9, losetup -f --show, release_stale_loops before rm -f)"
fi

if [ "$FAILED" -ne 0 ]; then
    printf '== f2fs loop-device guard regression: %d failure(s) ==\n' "$FAILED"
    exit 1
fi
printf '== f2fs loop-device guard regression: all checks passed ==\n'
