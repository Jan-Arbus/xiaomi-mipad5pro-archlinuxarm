#!/usr/bin/env bash
# split-release-assets.sh — split deliverables >= 2 GiB into GitHub-Release-safe
# chunks with part/full SHA-256 manifests, and verify/reassemble them cleanly.
set -euo pipefail

DEFAULT_THRESHOLD_BYTES=2147483648
DEFAULT_CHUNK_SIZE=1500M

usage() {
    cat <<'EOF'
Usage:
  scripts/split-release-assets.sh --split --in-dir DIR --out-dir DIR \
      [--threshold-bytes N] [--chunk-size SIZE] [--file RELPATH ...]

  scripts/split-release-assets.sh --join --parts-dir DIR --out-dir DIR

  scripts/split-release-assets.sh --help

Options:
  --split                 Split files >= threshold into <basename>.partNN chunks.
  --join                  Verify SHA256SUMS.parts, reassemble, verify SHA256SUMS.full.
  --in-dir DIR            Source directory for --split.
  --parts-dir DIR         Directory containing .part* files and SHA256SUMS.{parts,full}.
  --out-dir DIR           Destination directory for split parts or joined files.
  --threshold-bytes N     Minimum file size in bytes to split (default: 2147483648 = 2 GiB).
  --chunk-size SIZE       Chunk size (bytes or K/M/G binary suffix; default: 1500M).
                          Must be > 0 and strictly less than --threshold-bytes.
  --file RELPATH          Relative path inside --in-dir to inspect (repeatable).
                          When omitted, scans regular files under --in-dir excluding
                          *.part[0-9]* and SHA256SUMS*.
  -h, --help              Show this help and exit.
EOF
}

die() {
    echo "split-release-assets.sh: $*" >&2
    exit 1
}

parse_size_bytes() {
    local raw=$1
    python3 - "$raw" <<'PY'
import re, sys

raw = sys.argv[1]
m = re.fullmatch(r'([0-9]+)([KMG](?:iB)?)?', raw)
if not m:
    sys.exit(f"invalid size '{raw}' (expected positive integer with optional K/M/G or KiB/MiB/GiB suffix)")
num = int(m.group(1))
suffix = m.group(2) or ""
mult = {
    "": 1,
    "K": 1024,
    "KiB": 1024,
    "M": 1024 ** 2,
    "MiB": 1024 ** 2,
    "G": 1024 ** 3,
    "GiB": 1024 ** 3,
}[suffix]
print(num * mult)
PY
}

validate_relpath() {
    local rel=$1
    [ -n "$rel" ] || die "--file must not be empty"
    case "$rel" in
        /*) die "--file must be relative to --in-dir, got: $rel" ;;
    esac
    if [[ "/$rel/" == *"/../"* ]]; then
        die "--file must not contain '..' path traversal: $rel"
    fi
}

validate_basename_only() {
    local name=$1
    [ -n "$name" ] || die "empty filename in manifest"
    case "$name" in
        */*|.|..) die "unsafe filename in manifest (must be basename only): $name" ;;
    esac
}

MODE=""
IN_DIR=""
PARTS_DIR=""
OUT_DIR=""
THRESHOLD_BYTES="$DEFAULT_THRESHOLD_BYTES"
CHUNK_SIZE="$DEFAULT_CHUNK_SIZE"
FILES=()

while [ "$#" -gt 0 ]; do
    case "$1" in
        --split)
            [ -z "$MODE" ] || die "only one of --split or --join may be specified"
            MODE=split
            shift
            ;;
        --join)
            [ -z "$MODE" ] || die "only one of --split or --join may be specified"
            MODE=join
            shift
            ;;
        --in-dir)
            [ "$#" -ge 2 ] || die "--in-dir requires a value"
            IN_DIR=$2
            shift 2
            ;;
        --parts-dir)
            [ "$#" -ge 2 ] || die "--parts-dir requires a value"
            PARTS_DIR=$2
            shift 2
            ;;
        --out-dir)
            [ "$#" -ge 2 ] || die "--out-dir requires a value"
            OUT_DIR=$2
            shift 2
            ;;
        --threshold-bytes)
            [ "$#" -ge 2 ] || die "--threshold-bytes requires a value"
            THRESHOLD_BYTES=$2
            shift 2
            ;;
        --chunk-size)
            [ "$#" -ge 2 ] || die "--chunk-size requires a value"
            CHUNK_SIZE=$2
            shift 2
            ;;
        --file)
            [ "$#" -ge 2 ] || die "--file requires a value"
            FILES+=("$2")
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "unknown argument: $1 (try --help)"
            ;;
    esac
done

[ -n "$MODE" ] || die "must specify --split or --join (try --help)"
[ -n "$OUT_DIR" ] || die "--out-dir is required"

do_split() {
    [ -n "$IN_DIR" ] || die "--in-dir is required with --split"
    [ -d "$IN_DIR" ] || die "--in-dir does not exist or is not a directory: $IN_DIR"
    [[ "$THRESHOLD_BYTES" =~ ^[0-9]+$ ]] && [ "$THRESHOLD_BYTES" -ge 1 ] \
        || die "--threshold-bytes must be a positive integer, got: $THRESHOLD_BYTES"

    local chunk_bytes
    chunk_bytes=$(parse_size_bytes "$CHUNK_SIZE") || die "failed to parse --chunk-size: $CHUNK_SIZE"
    if [ "$chunk_bytes" -le 0 ]; then
        die "--chunk-size must be > 0 bytes, got: $CHUNK_SIZE ($chunk_bytes)"
    fi
    if [ "$chunk_bytes" -ge "$THRESHOLD_BYTES" ]; then
        die "--chunk-size ($CHUNK_SIZE = $chunk_bytes bytes) must be strictly less than --threshold-bytes ($THRESHOLD_BYTES)"
    fi

    local candidates=()
    if [ "${#FILES[@]}" -gt 0 ]; then
        local rel
        for rel in "${FILES[@]}"; do
            validate_relpath "$rel"
            local full="$IN_DIR/$rel"
            [ -f "$full" ] || die "requested file not found or not a regular file: $full"
            candidates+=("$full")
        done
    else
        while IFS= read -r -d '' f; do
            candidates+=("$f")
        done < <(
            find "$IN_DIR" -type f \
                ! -name '*.part[0-9]*' \
                ! -name 'SHA256SUMS*' \
                -print0 | LC_ALL=C sort -z
        )
    fi

    local targets=()
    local -A seen_bases=()
    local src size base
    for src in "${candidates[@]}"; do
        size=$(stat -c %s -- "$src")
        if [ "$size" -ge "$THRESHOLD_BYTES" ]; then
            base=$(basename -- "$src")
            if [ -n "${seen_bases[$base]+x}" ]; then
                die "duplicate basename among split targets: $base ($src and ${seen_bases[$base]})"
            fi
            seen_bases[$base]=$src
            targets+=("$src")
        fi
    done

    if [ "${#targets[@]}" -eq 0 ]; then
        echo "split-release-assets: no files >= ${THRESHOLD_BYTES} bytes in $IN_DIR; nothing to split."
        exit 0
    fi

    mkdir -p -- "$OUT_DIR"
    local out_dir_abs
    out_dir_abs=$(cd "$OUT_DIR" && pwd)

    local parts_tmp="$out_dir_abs/.SHA256SUMS.parts.tmp.$$"
    local full_tmp="$out_dir_abs/.SHA256SUMS.full.tmp.$$"
    trap 'rm -f -- "$parts_tmp" "$full_tmp"' EXIT
    : > "$parts_tmp"
    : > "$full_tmp"

    for src in "${targets[@]}"; do
        base=$(basename -- "$src")
        size=$(stat -c %s -- "$src")
        local nparts width
        nparts=$(( (size + chunk_bytes - 1) / chunk_bytes ))
        if [ "$nparts" -le 100 ]; then
            width=2
        elif [ "$nparts" -le 1000 ]; then
            width=3
        else
            die "$src requires $nparts parts at chunk size $CHUNK_SIZE (max supported: 1000)"
        fi

        # Clear any pre-existing numbered parts for this target so stale chunks cannot linger.
        local stale
        while IFS= read -r -d '' stale; do
            rm -f -- "$stale"
        done < <(find "$out_dir_abs" -maxdepth 1 -type f -name "${base}.part[0-9]*" -print0)

        echo "split-release-assets: splitting $src ($size bytes) into $nparts part(s) of $CHUNK_SIZE (width=$width)"
        split -d -a "$width" -b "$chunk_bytes" -- "$src" "$out_dir_abs/${base}.part"

        local part_files=()
        local p pbase psuffix psize
        while IFS= read -r -d '' p; do
            pbase=$(basename -- "$p")
            psuffix=${pbase#"${base}.part"}
            if [ "$psuffix" != "$pbase" ] && [[ "$psuffix" =~ ^[0-9]+$ ]]; then
                part_files+=("$p")
            fi
        done < <(find "$out_dir_abs" -maxdepth 1 -type f -name "${base}.part[0-9]*" -print0 | LC_ALL=C sort -z)

        [ "${#part_files[@]}" -ge 1 ] || die "no part files created for $src"
        [ "${#part_files[@]}" -eq "$nparts" ] \
            || die "expected $nparts part(s) for $src, created ${#part_files[@]}"

        for p in "${part_files[@]}"; do
            psize=$(stat -c %s -- "$p")
            if [ "$psize" -ge "$THRESHOLD_BYTES" ]; then
                die "part exceeds threshold ($psize >= $THRESHOLD_BYTES): $p"
            fi
        done

        local src_sha stream_sha
        src_sha=$(sha256sum -- "$src" | awk '{print $1}')
        stream_sha=$(cat -- "${part_files[@]}" | sha256sum | awk '{print $1}')
        if [ "$stream_sha" != "$src_sha" ]; then
            die "streaming reassembly SHA-256 mismatch for $src: got $stream_sha, want $src_sha"
        fi

        (
            cd "$out_dir_abs"
            for p in "${part_files[@]}"; do
                sha256sum -- "$(basename -- "$p")"
            done
        ) >> "$parts_tmp"
        printf '%s  %s\n' "$src_sha" "$base" >> "$full_tmp"

        # Copy companion raw-image sidecar (e.g. linux-rootfs-f2fs.img.sha256 next to .img.zst).
        local sidecar="${src%.zst}.sha256"
        if [ -f "$sidecar" ]; then
            local sidecar_base sidecar_real dest_real
            sidecar_base=$(basename -- "$sidecar")
            sidecar_real=$(realpath -- "$sidecar")
            dest_real=$(realpath -m -- "$out_dir_abs/$sidecar_base")
            if [ "$sidecar_real" != "$dest_real" ]; then
                cp -f -- "$sidecar" "$out_dir_abs/$sidecar_base"
            fi
            echo "split-release-assets: copied sidecar $sidecar_base"
        fi
    done

    mv -f -- "$parts_tmp" "$out_dir_abs/SHA256SUMS.parts"
    mv -f -- "$full_tmp" "$out_dir_abs/SHA256SUMS.full"
    trap - EXIT

    ( cd "$out_dir_abs" && sha256sum -c SHA256SUMS.parts )
    echo "split-release-assets: split and verified ${#targets[@]} file(s) into $OUT_DIR"
}

do_join() {
    [ -n "$PARTS_DIR" ] || die "--parts-dir is required with --join"
    [ -d "$PARTS_DIR" ] || die "--parts-dir does not exist or is not a directory: $PARTS_DIR"

    local parts_dir_abs
    parts_dir_abs=$(cd "$PARTS_DIR" && pwd)

    local parts_sums="$parts_dir_abs/SHA256SUMS.parts"
    local full_sums="$parts_dir_abs/SHA256SUMS.full"
    [ -s "$parts_sums" ] || die "missing or empty $parts_sums"
    [ -s "$full_sums" ] || die "missing or empty $full_sums"

    # Fail closed on any missing or corrupted part before writing output.
    ( cd "$parts_dir_abs" && sha256sum -c SHA256SUMS.parts )

    # Collect verified part basenames from SHA256SUMS.parts so unverified extras are rejected.
    local -A verified_parts=()
    local line hash fname
    while IFS= read -r line || [ -n "$line" ]; do
        [ -n "$line" ] || continue
        if [[ "$line" =~ ^([0-9a-f]{64})[[:space:]][[:space:]*](.+)$ ]]; then
            fname=${BASH_REMATCH[2]}
            validate_basename_only "$fname"
            verified_parts[$fname]=1
        else
            die "malformed line in SHA256SUMS.parts: $line"
        fi
    done < "$parts_sums"

    mkdir -p -- "$OUT_DIR"
    local out_dir_abs
    out_dir_abs=$(cd "$OUT_DIR" && pwd)

    local joined_count=0
    while IFS= read -r line || [ -n "$line" ]; do
        [ -n "$line" ] || continue
        if [[ "$line" =~ ^([0-9a-f]{64})[[:space:]][[:space:]*](.+)$ ]]; then
            hash=${BASH_REMATCH[1]}
            fname=${BASH_REMATCH[2]}
            validate_basename_only "$fname"
        else
            die "malformed line in SHA256SUMS.full: $line"
        fi

        local part_files=()
        local p pbase psuffix
        while IFS= read -r -d '' p; do
            pbase=$(basename -- "$p")
            psuffix=${pbase#"${fname}.part"}
            if [ "$psuffix" != "$pbase" ] && [[ "$psuffix" =~ ^[0-9]+$ ]]; then
                if [ -z "${verified_parts[$pbase]+x}" ]; then
                    die "unverified part file present (not listed in SHA256SUMS.parts): $pbase"
                fi
                part_files+=("$p")
            fi
        done < <(find "$parts_dir_abs" -maxdepth 1 -type f -name "${fname}.part[0-9]*" -print0 | LC_ALL=C sort -z)

        [ "${#part_files[@]}" -ge 1 ] || die "no part files found for target: $fname"

        echo "split-release-assets: joining ${#part_files[@]} part(s) -> $out_dir_abs/$fname"
        cat -- "${part_files[@]}" > "$out_dir_abs/$fname"
        joined_count=$((joined_count + 1))
    done < "$full_sums"

    [ "$joined_count" -ge 1 ] || die "no targets listed in $full_sums"

    ( cd "$out_dir_abs" && sha256sum -c "$full_sums" )
    echo "split-release-assets: joined and verified $joined_count file(s) into $OUT_DIR"
}

case "$MODE" in
    split) do_split ;;
    join)  do_join ;;
esac
