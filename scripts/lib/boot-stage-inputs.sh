#!/usr/bin/env bash
# =============================================================================
# boot-stage-inputs.sh — deterministic input digest for Job 1 (build-boot)
#                        artifacts, enabling safe cross-commit/cross-date reuse.
#
# Records every repo file that affects Job 1 outputs (kernel Image/DTBs/modules,
# linux-elish{,-headers} packages, U-Boot image, and boot-stage quality gates).
# Unrelated edits (docs/, configs/rootfs/, non-kernel local packages) leave the
# digest unchanged so Job 2 can safely reuse an earlier boot-stage artifact.
#
# Usage:
#   boot-stage-inputs.sh [--repo <dir>] --print-digest
#   boot-stage-inputs.sh [--repo <dir>] --write <stamp-file>
#   boot-stage-inputs.sh [--repo <dir>] --verify <stamp-file> [--commit-file <boot-stage.commit>]
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"

REPO="$DEFAULT_REPO"
MODE=""
STAMP_FILE=""
COMMIT_FILE=""

REQUIRED_DIRS=(
    "configs/kernel"
    "configs/uboot"
    "packages/local/linux-elish"
)

REQUIRED_FILES=(
    "configs/makepkg/90-elish.conf"
    "scripts/build-kernel.sh"
    "scripts/build-kernel-pkg.sh"
    "scripts/build-uboot.sh"
    "scripts/make-aarch64-chroot.sh"
    "scripts/chroot-dev.sh"
    "scripts/make-bootimg.py"
    "scripts/check-kernel-config.sh"
    "scripts/check-kernel-patches.sh"
    "scripts/check-kernel-quality.sh"
    "scripts/check-kernel-headers.sh"
    "scripts/check-package-quality.sh"
    "scripts/lib/boot-cmdline"
    "scripts/lib/elf-arch.sh"
    "scripts/lib/namcap-allowlist.txt"
    "scripts/lib/boot-stage-inputs.sh"
)

usage() {
    sed -n '2,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

die() {
    printf '[boot-stage-inputs] ERROR: %s\n' "$*" >&2
    exit 1
}

set_mode() {
    [ -z "$MODE" ] || die "specify exactly one of --print-digest, --write, or --verify"
    MODE="$1"
}

while [ $# -gt 0 ]; do
    case "$1" in
        --repo)
            [ $# -ge 2 ] || die "--repo requires a directory argument"
            REPO="$2"
            shift 2
            ;;
        --print-digest)
            set_mode print
            shift
            ;;
        --write)
            [ $# -ge 2 ] || die "--write requires a stamp file path"
            set_mode write
            STAMP_FILE="$2"
            shift 2
            ;;
        --verify)
            [ $# -ge 2 ] || die "--verify requires a stamp file path"
            set_mode verify
            STAMP_FILE="$2"
            shift 2
            ;;
        --commit-file)
            [ $# -ge 2 ] || die "--commit-file requires a file path"
            COMMIT_FILE="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            usage >&2
            die "unknown argument: $1"
            ;;
    esac
done

[ -n "$MODE" ] || { usage >&2; die "missing action (--print-digest, --write, or --verify)"; }
[ -z "$COMMIT_FILE" ] || [ "$MODE" = "verify" ] || die "--commit-file is only valid with --verify"
[ -d "$REPO" ] || die "repository directory does not exist: $REPO"

# Resolve canonical path so find/prefix stripping always match cleanly.
REPO="$(cd "$REPO" && pwd -P)"

# Print "<sha256>  <repo-relative-path>" lines in deterministic LC_ALL=C order.
collect_entries() {
    local d f rel found
    local raw_list=()

    for d in "${REQUIRED_DIRS[@]}"; do
        [ -d "$REPO/$d" ] || die "required boot-stage input directory is missing: $d"
        found=0
        while IFS= read -r -d '' f; do
            found=1
            rel="${f#"$REPO"/}"
            case "$rel" in
                *$'\n'*) die "newline in input filename is unsupported: $rel" ;;
            esac
            raw_list+=("$rel")
        done < <(find "$REPO/$d" -type f -print0 | LC_ALL=C sort -z)
        [ "$found" -eq 1 ] || die "required boot-stage input directory contains no regular files: $d"
    done

    for rel in "${REQUIRED_FILES[@]}"; do
        [ -f "$REPO/$rel" ] || die "required boot-stage input file is missing: $rel"
        raw_list+=("$rel")
    done

    [ "${#raw_list[@]}" -gt 0 ] || die "no boot-stage input files collected"

    local sorted_rel sha
    while IFS= read -r sorted_rel; do
        [ -n "$sorted_rel" ] || continue
        sha="$(sha256sum < "$REPO/$sorted_rel" | cut -d' ' -f1)"
        [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || die "failed to hash input file: $sorted_rel"
        printf '%s  %s\n' "$sha" "$sorted_rel"
    done < <(printf '%s\n' "${raw_list[@]}" | LC_ALL=C sort -u)
}

digest_of_entries() {
    sha256sum | cut -d' ' -f1
}

git_head() {
    git -C "$REPO" rev-parse HEAD 2>/dev/null
}

print_diff() { # $1=recorded entries file  $2=current entries file
    python3 - "$1" "$2" <<'PY' >&2
import sys

def load(path):
    mapping = {}
    with open(path, "r", encoding="utf-8") as fh:
        for line in fh:
            line = line.rstrip("\n")
            if not line:
                continue
            sha, rel = line.split("  ", 1)
            mapping[rel] = sha
    return mapping

rec = load(sys.argv[1])
cur = load(sys.argv[2])
for rel in sorted(set(rec) | set(cur)):
    if rel not in rec:
        print(f"  added:   {rel} ({cur[rel][:12]})")
    elif rel not in cur:
        print(f"  removed: {rel} ({rec[rel][:12]})")
    elif rec[rel] != cur[rel]:
        print(f"  changed: {rel} ({rec[rel][:12]} -> {cur[rel][:12]})")
PY
}

current_entries="$(collect_entries)"
[ -n "$current_entries" ] || die "collected empty boot-stage input manifest"
current_digest="$(printf '%s\n' "$current_entries" | digest_of_entries)"
[[ "$current_digest" =~ ^[0-9a-f]{64}$ ]] || die "failed to compute boot-stage input digest"

case "$MODE" in
    print)
        printf '%s\n' "$current_digest"
        ;;
    write)
        commit="$(git_head || printf 'unknown')"
        out_dir="$(dirname "$STAMP_FILE")"
        mkdir -p "$out_dir"
        tmp="$(mktemp "$out_dir/.boot-stage.inputs.XXXXXX")"
        trap 'rm -f -- "$tmp"' EXIT
        {
            printf 'inputs_sha256=%s\n' "$current_digest"
            printf 'commit=%s\n' "$commit"
            printf '%s\n' "$current_entries"
        } > "$tmp"
        chmod 0644 "$tmp"
        mv -f -- "$tmp" "$STAMP_FILE"
        trap - EXIT
        printf '[boot-stage-inputs] wrote %s (inputs_sha256=%s commit=%s files=%d)\n' \
            "$STAMP_FILE" "$current_digest" "$commit" "$(printf '%s\n' "$current_entries" | wc -l)"
        ;;
    verify)
        if [ -e "$STAMP_FILE" ] || [ -L "$STAMP_FILE" ]; then
            [ -f "$STAMP_FILE" ] && [ -r "$STAMP_FILE" ] \
                || die "boot-stage inputs stamp is unreadable or not a regular file: $STAMP_FILE"
            [ -s "$STAMP_FILE" ] \
                || die "boot-stage inputs stamp is empty: $STAMP_FILE"

            work="$(mktemp -d "${TMPDIR:-/var/tmp}/boot-stage-inputs.XXXXXX")"
            trap 'rm -rf -- "$work"' EXIT
            rec_entries="$work/recorded.entries"
            cur_entries="$work/current.entries"
            : > "$rec_entries"
            printf '%s\n' "$current_entries" > "$cur_entries"

            rec_digest=""
            digest_count=0
            commit_count=0
            rec_commit=""
            line_no=0
            while IFS= read -r line || [ -n "$line" ]; do
                line_no=$((line_no + 1))
                case "$line" in
                    ""|'#'*)
                        continue
                        ;;
                    inputs_sha256=*)
                        digest_count=$((digest_count + 1))
                        val="${line#inputs_sha256=}"
                        [[ "$val" =~ ^[0-9a-f]{64}$ ]] \
                            || die "corrupt inputs_sha256 value in $STAMP_FILE:$line_no: [$val]"
                        rec_digest="$val"
                        ;;
                    commit=*)
                        commit_count=$((commit_count + 1))
                        [ "$commit_count" -le 1 ] \
                            || die "duplicate commit= line in $STAMP_FILE:$line_no"
                        val="${line#commit=}"
                        [[ "$val" =~ ^([0-9a-f]{40}|[0-9a-f]{64}|unknown)$ ]] \
                            || die "corrupt commit value in $STAMP_FILE:$line_no: [$val]"
                        rec_commit="$val"
                        ;;
                    *)
                        if [[ "$line" =~ ^([0-9a-f]{64})\ \ (.+)$ ]]; then
                            printf '%s\n' "$line" >> "$rec_entries"
                        else
                            die "corrupt line in $STAMP_FILE:$line_no: [$line]"
                        fi
                        ;;
                esac
            done < "$STAMP_FILE"

            [ "$digest_count" -eq 1 ] \
                || die "expected exactly one inputs_sha256= line in $STAMP_FILE, found $digest_count"

            if [ -s "$rec_entries" ]; then
                list_digest="$(digest_of_entries < "$rec_entries")"
                [ "$list_digest" = "$rec_digest" ] \
                    || die "tampered/inconsistent $STAMP_FILE: inputs_sha256=$rec_digest does not match recorded file list ($list_digest)"
            fi

            if [ "$rec_digest" != "$current_digest" ]; then
                printf '[boot-stage-inputs] ERROR: boot-stage inputs mismatch for %s\n' "$STAMP_FILE" >&2
                printf '  recorded: %s (commit=%s)\n' "$rec_digest" "${rec_commit:-unknown}" >&2
                printf '  current:  %s (commit=%s)\n' "$current_digest" "$(git_head || printf 'unknown')" >&2
                if [ -s "$rec_entries" ]; then
                    print_diff "$rec_entries" "$cur_entries"
                fi
                die "boot-stage artifact was built from different boot inputs; rebuild without reuse_boot_run_id"
            fi

            printf '[boot-stage-inputs] OK: inputs_sha256=%s (recorded commit=%s, current commit=%s)\n' \
                "$current_digest" "${rec_commit:-unknown}" "$(git_head || printf 'unknown')"
        else
            # Legacy pre-E1 artifact without boot-stage.inputs: only allow
            # exact HEAD commit match via --commit-file.
            [ -n "$COMMIT_FILE" ] \
                || die "missing $STAMP_FILE; cross-commit reuse requires boot-stage.inputs (pass --commit-file for legacy same-commit fallback)"
            [ -f "$COMMIT_FILE" ] && [ -r "$COMMIT_FILE" ] \
                || die "missing $STAMP_FILE and unreadable commit file $COMMIT_FILE; cross-commit reuse requires boot-stage.inputs"
            rec_commit="$(tr -d ' \t\r\n' < "$COMMIT_FILE")"
            [[ "$rec_commit" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]] \
                || die "missing $STAMP_FILE and corrupt commit file $COMMIT_FILE: [$rec_commit]; cross-commit reuse requires boot-stage.inputs"
            head_commit="$(git_head)" \
                || die "missing $STAMP_FILE and cannot determine git HEAD for legacy fallback in $REPO"
            if [ "$rec_commit" != "$head_commit" ]; then
                printf '[boot-stage-inputs] ERROR: legacy boot-stage artifact has no %s\n' "$STAMP_FILE" >&2
                printf '  boot-stage.commit: %s\n' "$rec_commit" >&2
                printf '  current HEAD:      %s\n' "$head_commit" >&2
                die "cross-commit reuse requires boot-stage.inputs; rebuild without reuse_boot_run_id"
            fi
            printf '[boot-stage-inputs] OK (legacy fallback): missing %s, boot-stage.commit matches HEAD (%s)\n' \
                "$STAMP_FILE" "$head_commit"
        fi
        ;;
esac
