#!/usr/bin/env bash
# tests/test-boot-stage-inputs.sh — verify boot-stage-inputs.sh digest,
# cross-commit reuse, tamper/legacy fail-closed behavior, and workflow wiring.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"

HELPER=$REPO/scripts/lib/boot-stage-inputs.sh
WF=$REPO/.github/workflows/build-full-image.yml

WORK=$(mktemp -d "${TMPDIR:-/var/tmp}/elish-boot-inputs.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

FAKE="$WORK/repo"
mkdir -p "$FAKE"

# Copy only the tracked/input subtrees needed by boot-stage-inputs.sh plus a
# couple of unrelated files to exercise cross-commit reuse in isolation.
for path in \
    configs/kernel \
    configs/uboot \
    configs/makepkg/90-elish.conf \
    packages/local/linux-elish \
    scripts/build-kernel.sh \
    scripts/build-kernel-pkg.sh \
    scripts/build-uboot.sh \
    scripts/make-aarch64-chroot.sh \
    scripts/chroot-dev.sh \
    scripts/make-bootimg.py \
    scripts/check-kernel-config.sh \
    scripts/check-kernel-patches.sh \
    scripts/check-kernel-quality.sh \
    scripts/check-kernel-headers.sh \
    scripts/check-package-quality.sh \
    scripts/lib/boot-cmdline \
    scripts/lib/elf-arch.sh \
    scripts/lib/namcap-allowlist.txt \
    scripts/lib/boot-stage-inputs.sh; do
    mkdir -p "$FAKE/$(dirname "$path")"
    cp -a "$REPO/$path" "$FAKE/$path"
done
mkdir -p "$FAKE/docs" "$FAKE/configs/rootfs" "$FAKE/packages/local/elish-camera-bridge"
printf 'initial doc\n' > "$FAKE/docs/note.md"
printf 'initial rootfs\n' > "$FAKE/configs/rootfs/sample.conf"
printf 'initial pkg\n' > "$FAKE/packages/local/elish-camera-bridge/PKGBUILD"

git -C "$FAKE" init -q -b main
git -C "$FAKE" config user.email "test@example.invalid"
git -C "$FAKE" config user.name "elish-test"
git -C "$FAKE" add -A
git -C "$FAKE" commit -q -m "initial"
COMMIT_A=$(git -C "$FAKE" rev-parse HEAD)

emit "determinism and stamp format"
d1=$(bash "$HELPER" --repo "$FAKE" --print-digest)
d2=$(bash "$HELPER" --repo "$FAKE" --print-digest)
assert_eq "digest is deterministic across two calls" "$d1" "$d2"
if [[ "$d1" =~ ^[0-9a-f]{64}$ ]]; then
    pass "digest is 64-char lowercase hex"
else
    bad "digest is not 64-char lowercase hex: [$d1]"
fi

STAMP="$WORK/boot-stage.inputs"
COMMIT_FILE="$WORK/boot-stage.commit"
printf '%s\n' "$COMMIT_A" > "$COMMIT_FILE"
if bash "$HELPER" --repo "$FAKE" --write "$STAMP" >"$WORK/write.log" 2>&1; then
    pass "--write succeeds"
else
    bad "--write failed: $(cat "$WORK/write.log")"
fi
assert_contains "stamp records inputs_sha256" "inputs_sha256=$d1" "$STAMP"
assert_contains "stamp records commit" "commit=$COMMIT_A" "$STAMP"

emit "cross-commit reuse passes on unrelated edits"
printf 'updated doc\n' > "$FAKE/docs/note.md"
printf 'updated rootfs\n' > "$FAKE/configs/rootfs/sample.conf"
printf 'updated pkg\n' > "$FAKE/packages/local/elish-camera-bridge/PKGBUILD"
git -C "$FAKE" add -A
git -C "$FAKE" commit -q -m "unrelated edits"
COMMIT_B=$(git -C "$FAKE" rev-parse HEAD)
[ "$COMMIT_A" != "$COMMIT_B" ] && pass "advanced to a new commit" || bad "failed to advance commit"

d_unrel=$(bash "$HELPER" --repo "$FAKE" --print-digest)
assert_eq "unrelated edits leave digest unchanged" "$d1" "$d_unrel"
if bash "$HELPER" --repo "$FAKE" --verify "$STAMP" --commit-file "$COMMIT_FILE" >"$WORK/verify-ok.log" 2>&1; then
    pass "--verify succeeds across commits when only unrelated files changed"
else
    bad "--verify unexpectedly failed across commits: $(cat "$WORK/verify-ok.log")"
fi

emit "each boot input category invalidates the digest and fails closed"
# Pick one representative file from each category.
first_patch=$(find "$FAKE/configs/kernel/patches" -maxdepth 1 -name '*.patch' -type f | LC_ALL=C sort | head -1)
first_frag=$(find "$FAKE/configs/kernel/fragments" -maxdepth 1 -name '*.config' -type f | LC_ALL=C sort | head -1)
for target in \
    "$first_frag" \
    "$first_patch" \
    "$FAKE/packages/local/linux-elish/PKGBUILD" \
    "$FAKE/configs/uboot/elish.config" \
    "$FAKE/configs/makepkg/90-elish.conf" \
    "$FAKE/scripts/build-kernel.sh" \
    "$FAKE/scripts/lib/boot-cmdline"; do
    rel=${target#"$FAKE"/}
    bak="$WORK/backup.file"
    cp -a "$target" "$bak"
    printf '\n# e1 mutation test\n' >> "$target"
    d_mut=$(bash "$HELPER" --repo "$FAKE" --print-digest)
    if [ "$d_mut" != "$d1" ]; then
        pass "editing $rel changes digest"
    else
        bad "editing $rel did NOT change digest"
    fi
    if bash "$HELPER" --repo "$FAKE" --verify "$STAMP" --commit-file "$COMMIT_FILE" >"$WORK/verify-fail.log" 2>&1; then
        bad "--verify unexpectedly passed after editing $rel"
    else
        assert_contains "failure output names changed file $rel" "changed: $rel" "$WORK/verify-fail.log"
    fi
    cp -a "$bak" "$target"
done

# Missing required file must fail loudly (never silently hash partial list).
mv "$FAKE/scripts/build-kernel.sh" "$WORK/build-kernel.sh.bak"
if bash "$HELPER" --repo "$FAKE" --print-digest >"$WORK/missing.log" 2>&1; then
    bad "missing required file unexpectedly succeeded"
else
    assert_contains "missing required file fails loudly" "missing: scripts/build-kernel.sh" "$WORK/missing.log"
fi
mv "$WORK/build-kernel.sh.bak" "$FAKE/scripts/build-kernel.sh"

# Missing required directory must fail loudly.
mv "$FAKE/configs/uboot" "$WORK/uboot.bak"
if bash "$HELPER" --repo "$FAKE" --print-digest >"$WORK/missing-dir.log" 2>&1; then
    bad "missing required directory unexpectedly succeeded"
else
    assert_contains "missing required directory fails loudly" "missing: configs/uboot" "$WORK/missing-dir.log"
fi
mv "$WORK/uboot.bak" "$FAKE/configs/uboot"

emit "legacy fallback and corrupt stamp fail-closed behavior"
ABSENT_STAMP="$WORK/absent.inputs"
COMMIT_HEAD="$WORK/head.commit"
printf '%s\n' "$COMMIT_B" > "$COMMIT_HEAD"

if bash "$HELPER" --repo "$FAKE" --verify "$ABSENT_STAMP" --commit-file "$COMMIT_HEAD" >"$WORK/legacy-ok.log" 2>&1; then
    pass "legacy artifact without stamp passes when boot-stage.commit == HEAD"
else
    bad "legacy same-commit fallback failed: $(cat "$WORK/legacy-ok.log")"
fi

if bash "$HELPER" --repo "$FAKE" --verify "$ABSENT_STAMP" --commit-file "$COMMIT_FILE" >"$WORK/legacy-fail.log" 2>&1; then
    bad "legacy artifact unexpectedly passed across commits"
else
    assert_contains "legacy cross-commit failure explains boot-stage.inputs requirement" "boot-stage.inputs" "$WORK/legacy-fail.log"
fi

if bash "$HELPER" --repo "$FAKE" --verify "$ABSENT_STAMP" >"$WORK/legacy-nocommit.log" 2>&1; then
    bad "legacy artifact unexpectedly passed without --commit-file"
else
    pass "legacy artifact fails closed without --commit-file"
fi

EMPTY_STAMP="$WORK/empty.inputs"
: > "$EMPTY_STAMP"
if bash "$HELPER" --repo "$FAKE" --verify "$EMPTY_STAMP" --commit-file "$COMMIT_HEAD" >"$WORK/empty.log" 2>&1; then
    bad "empty stamp unexpectedly passed"
else
    pass "empty stamp fails closed"
fi

CORRUPT_STAMP="$WORK/corrupt.inputs"
printf 'inputs_sha256=not-a-valid-digest\n' > "$CORRUPT_STAMP"
if bash "$HELPER" --repo "$FAKE" --verify "$CORRUPT_STAMP" --commit-file "$COMMIT_HEAD" >"$WORK/corrupt.log" 2>&1; then
    bad "corrupt inputs_sha256 stamp unexpectedly passed"
else
    pass "corrupt inputs_sha256 stamp fails closed"
fi

DUP_STAMP="$WORK/dup.inputs"
{ printf 'inputs_sha256=%s\n' "$d1"; cat "$STAMP"; } > "$DUP_STAMP"
if bash "$HELPER" --repo "$FAKE" --verify "$DUP_STAMP" --commit-file "$COMMIT_HEAD" >"$WORK/dup.log" 2>&1; then
    bad "duplicate inputs_sha256 stamp unexpectedly passed"
else
    pass "duplicate inputs_sha256 stamp fails closed"
fi

TAMPER_STAMP="$WORK/tamper.inputs"
cp "$STAMP" "$TAMPER_STAMP"
sed -i "s|^\([0-9a-f]\{64\}\)  configs/uboot/elish.config|0000000000000000000000000000000000000000000000000000000000000000  configs/uboot/elish.config|" "$TAMPER_STAMP"
if bash "$HELPER" --repo "$FAKE" --verify "$TAMPER_STAMP" --commit-file "$COMMIT_HEAD" >"$WORK/tamper.log" 2>&1; then
    bad "tampered file list in stamp unexpectedly passed"
else
    assert_contains "tampered file list reported as inconsistent" "tampered/inconsistent" "$WORK/tamper.log"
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
on_block = doc.get(True) or doc.get("on")
inputs = on_block["workflow_dispatch"]["inputs"]
assert "reuse_boot_date" in inputs, "missing workflow_dispatch input reuse_boot_date"
assert inputs["reuse_boot_date"].get("default") == "", "reuse_boot_date default must be empty string"
PY
    pass "build-full-image.yml parses as valid YAML with reuse_boot_date input"
else
    rc=$?
    if [ "$rc" -eq 2 ]; then
        printf '  WARN PyYAML not installed; skipping yaml.safe_load check\n'
    else
        bad "build-full-image.yml YAML check failed: $(cat "$WORK/yaml.err")"
    fi
fi

assert_contains "workflow defines reuse_boot_date" "reuse_boot_date:" "$WF"
assert_contains "workflow writes boot-stage.inputs" 'boot-stage-inputs.sh --write "output/$OUTPUT_DATE/boot-stage.inputs"' "$WF"
assert_contains "workflow verifies boot-stage.inputs" 'boot-stage-inputs.sh --verify "output/$OUTPUT_DATE/boot-stage.inputs"' "$WF"
assert_contains "workflow downloads elish-boot-stage by REUSE_BOOT_DATE" 'name: elish-boot-stage-${{ env.REUSE_BOOT_DATE }}' "$WF"
assert_contains "workflow refuses reuse_boot_date without reuse_boot_run_id" 'reuse_boot_date requires reuse_boot_run_id' "$WF"
assert_not_contains "workflow no longer requires exact boot-stage.commit == HEAD" '[ "$(cat "output/$OUTPUT_DATE/boot-stage.commit")" = "$(git rev-parse HEAD)" ]' "$WF"

summary "boot stage inputs"
