#!/usr/bin/env bash
# tests/test-split-release-assets.sh — verify scripts/split-release-assets.sh
# splitting, reassembly, fail-closed integrity checks, and workflow wiring.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"

SCRIPT=$REPO/scripts/split-release-assets.sh
WF=$REPO/.github/workflows/build-full-image.yml

WORK=$(mktemp -d "${TMPDIR:-/var/tmp}/elish-split-assets.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

emit "helper basics"
[ -x "$SCRIPT" ] && pass "scripts/split-release-assets.sh is executable" \
    || bad "scripts/split-release-assets.sh is missing or not executable"
if bash "$SCRIPT" --help >"$WORK/help.out" 2>&1; then
    pass "--help exits 0"
else
    bad "--help failed"
fi
assert_contains "--help documents --split" "--split" "$WORK/help.out"
assert_contains "--help documents --join" "--join" "$WORK/help.out"

emit "(a) file below threshold produces no parts"
IN_SMALL="$WORK/in-small"
OUT_SMALL="$WORK/out-small"
mkdir -p "$IN_SMALL"
python3 - "$IN_SMALL/small.img.zst" <<'PY'
import sys
with open(sys.argv[1], "wb") as f:
    f.write(bytes([i % 251 for i in range(50000)]))
PY
if bash "$SCRIPT" --split --in-dir "$IN_SMALL" --out-dir "$OUT_SMALL" \
    --threshold-bytes 100000 --chunk-size 40000 >"$WORK/small.log" 2>&1; then
    pass "below-threshold --split exits 0"
else
    bad "below-threshold --split failed: $(cat "$WORK/small.log")"
fi
assert_file_absent "no SHA256SUMS.parts created below threshold" "$OUT_SMALL/SHA256SUMS.parts"
assert_file_absent "no SHA256SUMS.full created below threshold" "$OUT_SMALL/SHA256SUMS.full"
small_parts=$(find "$OUT_SMALL" -name '*.part*' 2>/dev/null | wc -l || true)
assert_eq "zero part files created below threshold" "0" "$small_parts"

emit "(b) file >= threshold splits, copies sidecar, and joins byte-identically"
IN_BIG="$WORK/in-big/gnome-rootfs"
OUT_PARTS="$WORK/out-parts"
OUT_JOIN="$WORK/out-join"
OUT_JOIN_REL="$WORK/out-join-rel"
mkdir -p "$IN_BIG"
python3 - "$IN_BIG/linux-rootfs-f2fs.img.zst" <<'PY'
import hashlib, sys
data = bytearray()
block = hashlib.sha256(b"elish-split-seed").digest()
while len(data) < 105000:
    block = hashlib.sha256(block).digest()
    data.extend(block)
with open(sys.argv[1], "wb") as f:
    f.write(data[:105000])
PY
printf 'deadbeef  linux-rootfs-f2fs.img\n' > "$IN_BIG/linux-rootfs-f2fs.img.sha256"
orig_sha=$(sha256sum "$IN_BIG/linux-rootfs-f2fs.img.zst" | awk '{print $1}')

if bash "$SCRIPT" --split --in-dir "$WORK/in-big" --out-dir "$OUT_PARTS" \
    --threshold-bytes 100000 --chunk-size 40000 \
    --file "gnome-rootfs/linux-rootfs-f2fs.img.zst" >"$WORK/split.log" 2>&1; then
    pass "--split succeeds on file >= threshold"
else
    bad "--split failed: $(cat "$WORK/split.log")"
fi

for p in linux-rootfs-f2fs.img.zst.part00 linux-rootfs-f2fs.img.zst.part01 linux-rootfs-f2fs.img.zst.part02; do
    if [ -f "$OUT_PARTS/$p" ]; then
        pass "created $p"
    else
        bad "missing expected part $p"
    fi
done
assert_eq "part00 size" "40000" "$(stat -c %s "$OUT_PARTS/linux-rootfs-f2fs.img.zst.part00" 2>/dev/null || echo missing)"
assert_eq "part01 size" "40000" "$(stat -c %s "$OUT_PARTS/linux-rootfs-f2fs.img.zst.part01" 2>/dev/null || echo missing)"
assert_eq "part02 size" "25000" "$(stat -c %s "$OUT_PARTS/linux-rootfs-f2fs.img.zst.part02" 2>/dev/null || echo missing)"

if [ -f "$OUT_PARTS/SHA256SUMS.parts" ] && ( cd "$OUT_PARTS" && sha256sum -c SHA256SUMS.parts >/dev/null 2>&1 ); then
    pass "SHA256SUMS.parts verifies cleanly"
else
    bad "SHA256SUMS.parts missing or failed verification"
fi
assert_contains "SHA256SUMS.full contains original sha256" "$orig_sha  linux-rootfs-f2fs.img.zst" "$OUT_PARTS/SHA256SUMS.full"
if [ -f "$OUT_PARTS/linux-rootfs-f2fs.img.sha256" ] \
    && cmp -s "$IN_BIG/linux-rootfs-f2fs.img.sha256" "$OUT_PARTS/linux-rootfs-f2fs.img.sha256"; then
    pass "companion .img.sha256 sidecar copied identically"
else
    bad "companion .img.sha256 sidecar missing or altered"
fi

if bash "$SCRIPT" --join --parts-dir "$OUT_PARTS" --out-dir "$OUT_JOIN" >"$WORK/join.log" 2>&1; then
    pass "--join succeeds with absolute --parts-dir"
else
    bad "--join failed: $(cat "$WORK/join.log")"
fi
if cmp -s "$IN_BIG/linux-rootfs-f2fs.img.zst" "$OUT_JOIN/linux-rootfs-f2fs.img.zst"; then
    pass "reassembled file is byte-identical to source"
else
    bad "reassembled file differs from source"
fi

if ( cd "$WORK" && bash "$SCRIPT" --join --parts-dir "out-parts" --out-dir "out-join-rel" >"$WORK/join-rel.log" 2>&1 ) \
    && cmp -s "$IN_BIG/linux-rootfs-f2fs.img.zst" "$OUT_JOIN_REL/linux-rootfs-f2fs.img.zst"; then
    pass "--join succeeds with relative --parts-dir"
else
    bad "--join failed with relative --parts-dir: $(cat "$WORK/join-rel.log")"
fi

emit "(c) tampered part byte fails closed"
BAD_BYTE="$WORK/parts-bad-byte"
cp -a "$OUT_PARTS" "$BAD_BYTE"
python3 - "$BAD_BYTE/linux-rootfs-f2fs.img.zst.part01" <<'PY'
import sys
with open(sys.argv[1], "r+b") as f:
    b = f.read(1)
    f.seek(0)
    f.write(bytes([b[0] ^ 0xFF]))
PY
if bash "$SCRIPT" --join --parts-dir "$BAD_BYTE" --out-dir "$WORK/join-bad-byte" >"$WORK/bad-byte.log" 2>&1; then
    bad "--join unexpectedly passed with tampered part byte"
else
    pass "--join fails closed on tampered part byte"
fi

emit "(d) missing part fails closed"
BAD_MISS="$WORK/parts-missing"
cp -a "$OUT_PARTS" "$BAD_MISS"
rm -f "$BAD_MISS/linux-rootfs-f2fs.img.zst.part02"
if bash "$SCRIPT" --join --parts-dir "$BAD_MISS" --out-dir "$WORK/join-missing" >"$WORK/bad-miss.log" 2>&1; then
    bad "--join unexpectedly passed with missing part"
else
    pass "--join fails closed on missing part"
fi

emit "(e) tampered SHA256SUMS.full fails closed"
BAD_FULL="$WORK/parts-bad-full"
cp -a "$OUT_PARTS" "$BAD_FULL"
sed -i 's/^[0-9a-f]\{64\}/0000000000000000000000000000000000000000000000000000000000000000/' "$BAD_FULL/SHA256SUMS.full"
if bash "$SCRIPT" --join --parts-dir "$BAD_FULL" --out-dir "$WORK/join-bad-full" >"$WORK/bad-full.log" 2>&1; then
    bad "--join unexpectedly passed with tampered SHA256SUMS.full"
else
    pass "--join fails closed on tampered SHA256SUMS.full"
fi

emit "(f) chunk_size >= threshold_bytes fails closed"
if bash "$SCRIPT" --split --in-dir "$WORK/in-big" --out-dir "$WORK/out-eq" \
    --threshold-bytes 100000 --chunk-size 100000 >"$WORK/eq.log" 2>&1; then
    bad "--split unexpectedly passed with chunk_size == threshold_bytes"
else
    pass "--split fails closed when chunk_size == threshold_bytes"
fi
if bash "$SCRIPT" --split --in-dir "$WORK/in-big" --out-dir "$WORK/out-gt" \
    --threshold-bytes 100000 --chunk-size 120000 >"$WORK/gt.log" 2>&1; then
    bad "--split unexpectedly passed with chunk_size > threshold_bytes"
else
    pass "--split fails closed when chunk_size > threshold_bytes"
fi

emit "workflow YAML and wiring checks"
if python3 - "$WF" <<'PY' 2>"$WORK/yaml.err"; then
import sys
try:
    import yaml
except ImportError:
    print("PyYAML unavailable", file=sys.stderr)
    sys.exit(2)
with open(sys.argv[1], "r", encoding="utf-8") as fh:
    doc = yaml.safe_load(fh)
assert isinstance(doc, dict) and "jobs" in doc, "missing jobs mapping"
perms = doc.get("permissions", {})
assert perms.get("contents") == "read", f"permissions.contents must remain read, got: {perms}"
on_block = doc.get(True) or doc.get("on")
inputs = on_block["workflow_dispatch"]["inputs"]
assert "split_for_release" in inputs, "missing workflow_dispatch input split_for_release"
sfr = inputs["split_for_release"]
assert sfr.get("type") == "boolean", f"split_for_release type must be boolean, got: {sfr}"
assert sfr.get("default") is False, f"split_for_release default must be false, got: {sfr}"
PY
    pass "build-full-image.yml YAML valid: contents: read, split_for_release boolean default false"
else
    rc=$?
    if [ "$rc" -eq 2 ]; then
        printf '  WARN PyYAML not installed; skipping yaml.safe_load check\n'
    else
        bad "build-full-image.yml YAML check failed: $(cat "$WORK/yaml.err")"
    fi
fi

assert_contains "workflow preserves contents: read" "  contents: read" "$WF"
assert_contains "workflow calls scripts/split-release-assets.sh" "bash scripts/split-release-assets.sh --split" "$WF"
assert_contains "workflow uploads elish-release-parts artifact" 'name: elish-release-parts-${{ env.OUTPUT_DATE }}' "$WF"
assert_contains "workflow guards split step with split_for_release" 'if: ${{ inputs.split_for_release }}' "$WF"
assert_contains "workflow guards upload step with HAS_RELEASE_PARTS" "if: \${{ inputs.split_for_release && env.HAS_RELEASE_PARTS == 'true' }}" "$WF"

summary "split release assets"
