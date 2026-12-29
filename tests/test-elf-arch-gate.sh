#!/usr/bin/env bash
# Test suite for Feature E2: full-chain aarch64 ELF architecture enforcement.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
# shellcheck source=../scripts/lib/elf-arch.sh
. "$REPO/scripts/lib/elf-arch.sh"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/test-elf-arch-gate.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

pass() { printf '  ok  %s\n' "$1"; }
fail() { printf '  FAIL %s\n' "$1" >&2; exit 1; }

# ------------------------------------------------- synthetic ELF fixtures -----
python3 - "$WORK/bins" <<'PY'
import os
import struct
import sys

out = sys.argv[1]
os.makedirs(out, exist_ok=True)

def make_elf(path, ei_class, ei_data, e_machine, size=64):
    ident = bytearray(16)
    ident[0:4] = b"\x7fELF"
    ident[4] = ei_class  # 1=ELF32, 2=ELF64
    ident[5] = ei_data   # 1=LE, 2=BE
    ident[6] = 1         # EV_CURRENT
    endian = "<" if ei_data == 1 else ">"
    hdr = bytes(ident) + struct.pack(endian + "HH", 2, e_machine)
    data = hdr + b"\x00" * max(0, size - len(hdr))
    with open(path, "wb") as fh:
        fh.write(data)
    os.chmod(path, 0o755)

make_elf(os.path.join(out, "aarch64-le"), 2, 1, 183)
make_elf(os.path.join(out, "x86-64-le"),  2, 1, 62)
make_elf(os.path.join(out, "arm32-le"),   1, 1, 40)
make_elf(os.path.join(out, "aarch64-be"), 2, 2, 183)
make_elf(os.path.join(out, "qdsp6-le"),   1, 1, 164)
with open(os.path.join(out, "trunc-elf"), "wb") as fh:
    fh.write(b"\x7fELF\x02\x01\x01\x00")
os.chmod(os.path.join(out, "trunc-elf"), 0o755)
with open(os.path.join(out, "script.sh"), "w", encoding="utf-8") as fh:
    fh.write("#!/bin/sh\necho hi\n")
os.chmod(os.path.join(out, "script.sh"), 0o755)
PY

BINS="$WORK/bins"

# ------------------------------------------------------- unit: elf_arch() -----
[ "$(elf_arch "$BINS/aarch64-le")" = "aarch64" ] || fail "elf_arch aarch64-le"
[ "$(elf_arch "$BINS/x86-64-le")"  = "x86-64" ]  || fail "elf_arch x86-64-le"
[ "$(elf_arch "$BINS/arm32-le")"   = "unknown" ] || fail "elf_arch arm32-le should be unknown"
[ "$(elf_arch "$BINS/aarch64-be")" = "unknown" ] || fail "elf_arch aarch64-be should be unknown"
[ "$(elf_arch "$BINS/qdsp6-le")"   = "unknown" ] || fail "elf_arch qdsp6-le should be unknown"
[ "$(elf_arch "$BINS/trunc-elf")"  = "unknown" ] || fail "elf_arch trunc-elf should be unknown"
[ "$(elf_arch "$BINS/script.sh")"  = "unknown" ] || fail "elf_arch script.sh should be unknown"
[ "$(elf_arch "$BINS/missing")"    = "unknown" ] || fail "elf_arch missing should be unknown"
[ "$(elf_arch "$BINS")"            = "unknown" ] || fail "elf_arch directory should be unknown"
pass "elf_arch() handles AArch64 LE, x86-64 LE, ARM32 LE, AArch64 BE, QDSP6, truncated ELF, script, missing, dir"

# ---------------------------------------------- unit: assert_aarch64_elf() ----
assert_aarch64_elf "$BINS/aarch64-le" "good-bin" || fail "assert_aarch64_elf rejected valid aarch64 ELF"
if assert_aarch64_elf "$BINS/x86-64-le" "bad-x86" >/dev/null 2>&1; then
    fail "assert_aarch64_elf accepted x86-64 ELF"
fi
if assert_aarch64_elf "$BINS/aarch64-be" "bad-be" >/dev/null 2>&1; then
    fail "assert_aarch64_elf accepted AArch64 BE ELF"
fi
if assert_aarch64_elf "$BINS/arm32-le" "bad-arm" >/dev/null 2>&1; then
    fail "assert_aarch64_elf accepted ARM32 ELF"
fi
if assert_aarch64_elf "$BINS/script.sh" "bad-script" >/dev/null 2>&1; then
    fail "assert_aarch64_elf accepted shell script"
fi
if assert_aarch64_elf "$BINS/does-not-exist" "missing-bin" >/dev/null 2>&1; then
    fail "assert_aarch64_elf accepted missing file"
fi
pass "assert_aarch64_elf() accepts only valid aarch64 ELF64 LE regular files"

# ------------------------------------------------- synthetic packages ---------
make_pkg() { # $1=out_path $2=pkgname $3=arch $4=stage_cb (optional)
    local out=$1 pkgname=$2 arch=$3 stage
    stage="$WORK/pkg-stage-$pkgname-$$-$(basename "$out")"
    rm -rf -- "$stage"
    mkdir -p "$stage"
    cat > "$stage/.PKGINFO" <<EOF
pkgname = $pkgname
pkgbase = $pkgname
pkgver = 1.0.0-1
pkgdesc = Synthetic test package $pkgname
url = https://example.invalid/$pkgname
license = MIT
arch = $arch
EOF
    if [ $# -ge 4 ] && [ -n "$4" ]; then
        "$4" "$stage"
    fi
    local ext_flags=()
    case "$out" in
        *.zst) ext_flags=(--zstd) ;;
        *.xz)  ext_flags=(--xz) ;;
        *.gz)  ext_flags=(--gzip) ;;
        *) fail "unsupported package extension: $out" ;;
    esac
    (cd "$stage" && bsdtar "${ext_flags[@]}" -cf "$out" .)
}

stage_good_aarch64() {
    install -D -m755 "$BINS/aarch64-le" "$1/usr/bin/good"
    install -D -m755 "$BINS/script.sh"  "$1/usr/bin/helper.sh"
    ln -s good "$1/usr/bin/good-link"
}

stage_bad_x86_ladspa() {
    install -D -m755 "$BINS/aarch64-le" "$1/usr/bin/good"
    install -D -m755 "$BINS/x86-64-le"  "$1/usr/lib/ladspa/bad.so"
}

stage_bad_be() {
    install -D -m755 "$BINS/aarch64-be" "$1/usr/bin/bad-be"
}

stage_bad_arm32() {
    install -D -m755 "$BINS/arm32-le" "$1/usr/bin/bad-arm"
}

stage_firmware_skip() {
    install -D -m755 "$BINS/aarch64-le" "$1/usr/bin/good"
    install -D -m644 "$BINS/arm32-le"   "$1/usr/lib/firmware/airoha/fw.elf"
    install -D -m644 "$BINS/qdsp6-le"   "$1/lib/firmware/qcom/dsp.elf"
}

stage_any_pkg() {
    install -D -m755 "$BINS/script.sh" "$1/usr/bin/any-script"
    install -D -m644 "$BINS/x86-64-le" "$1/usr/share/doc/sample.elf"
}

PKG_GOOD="$WORK/good-aarch64-1.0.0-1-aarch64.pkg.tar.zst"
PKG_BAD_X86="$WORK/bad-x86-1.0.0-1-aarch64.pkg.tar.zst"
PKG_BAD_BE="$WORK/bad-be-1.0.0-1-aarch64.pkg.tar.zst"
PKG_BAD_ARM="$WORK/bad-arm-1.0.0-1-aarch64.pkg.tar.zst"
PKG_FW="$WORK/fw-skip-1.0.0-1-aarch64.pkg.tar.zst"
PKG_ANY="$WORK/any-pkg-1.0.0-1-any.pkg.tar.zst"
PKG_GOOD_XZ="$WORK/good-xz-1.0.0-1-aarch64.pkg.tar.xz"
PKG_BAD_GZ="$WORK/bad-gz-1.0.0-1-aarch64.pkg.tar.gz"
PKG_CORRUPT="$WORK/corrupt-1.0.0-1-aarch64.pkg.tar.zst"

make_pkg "$PKG_GOOD"    "good-aarch64" "aarch64" stage_good_aarch64
make_pkg "$PKG_BAD_X86" "bad-x86"      "aarch64" stage_bad_x86_ladspa
make_pkg "$PKG_BAD_BE"  "bad-be"       "aarch64" stage_bad_be
make_pkg "$PKG_BAD_ARM" "bad-arm"      "aarch64" stage_bad_arm32
make_pkg "$PKG_FW"      "fw-skip"      "aarch64" stage_firmware_skip
make_pkg "$PKG_ANY"     "any-pkg"      "any"     stage_any_pkg
make_pkg "$PKG_GOOD_XZ" "good-xz"      "aarch64" stage_good_aarch64
make_pkg "$PKG_BAD_GZ"  "bad-gz"       "aarch64" stage_bad_x86_ladspa
printf 'not a valid zstd tar archive\n' > "$PKG_CORRUPT"

# Direct check_pkg_aarch64_elfs() checks
check_pkg_aarch64_elfs "$PKG_GOOD"    || fail "check_pkg_aarch64_elfs rejected good aarch64 zst package"
check_pkg_aarch64_elfs "$PKG_FW"      || fail "check_pkg_aarch64_elfs rejected firmware ELF blobs"
check_pkg_aarch64_elfs "$PKG_ANY"     || fail "check_pkg_aarch64_elfs rejected arch=any package"
check_pkg_aarch64_elfs "$PKG_GOOD_XZ" || fail "check_pkg_aarch64_elfs rejected good aarch64 xz package"

out=$(check_pkg_aarch64_elfs "$PKG_BAD_X86" 2>&1) && fail "check_pkg_aarch64_elfs accepted x86_64 .so"
grep -qF 'usr/lib/ladspa/bad.so' <<< "$out" || fail "expected usr/lib/ladspa/bad.so in error: $out"

out=$(check_pkg_aarch64_elfs "$PKG_BAD_BE" 2>&1) && fail "check_pkg_aarch64_elfs accepted AArch64 BE ELF"
grep -qF 'usr/bin/bad-be' <<< "$out" || fail "expected usr/bin/bad-be in error: $out"
grep -qi 'big-endian' <<< "$out" || fail "expected big-endian in error: $out"

out=$(check_pkg_aarch64_elfs "$PKG_BAD_ARM" 2>&1) && fail "check_pkg_aarch64_elfs accepted ARM32 ELF"
grep -qF 'usr/bin/bad-arm' <<< "$out" || fail "expected usr/bin/bad-arm in error: $out"
grep -qi 'ELF32\|EM_ARM' <<< "$out" || fail "expected ELF32/EM_ARM in error: $out"

out=$(check_pkg_aarch64_elfs "$PKG_BAD_GZ" 2>&1) && fail "check_pkg_aarch64_elfs accepted bad gz package"
grep -qF 'usr/lib/ladspa/bad.so' <<< "$out" || fail "expected usr/lib/ladspa/bad.so in gz error: $out"

if check_pkg_aarch64_elfs "$PKG_CORRUPT" >/dev/null 2>&1; then
    fail "check_pkg_aarch64_elfs accepted corrupt archive"
fi
pass "check_pkg_aarch64_elfs() passed all zst/xz/gz, firmware skip, arch=any, and corrupt archive cases"

# ---------------------------------- check-package-quality.sh integration ------
run_cpq() {
    NAMCAP=/nonexistent CHROOT="$WORK/no-chroot" \
        bash "$REPO/scripts/check-package-quality.sh" --allow-missing-namcap --pkg "$1"
}

out=$(run_cpq "$PKG_GOOD" 2>&1) || fail "check-package-quality.sh rejected good aarch64 package: $out"
grep -qF 'ok   good-aarch64: ELF architecture aarch64 verified' <<< "$out" \
    || fail "missing ok ELF message in check-package-quality.sh output: $out"

out=$(run_cpq "$PKG_BAD_X86" 2>&1) && fail "check-package-quality.sh accepted x86_64 .so even with --allow-missing-namcap"
grep -qF 'FAIL bad-x86:' <<< "$out" || fail "missing FAIL line for bad-x86: $out"
grep -qF 'usr/lib/ladspa/bad.so' <<< "$out" || fail "missing usr/lib/ladspa/bad.so in cpq output: $out"

out=$(run_cpq "$PKG_BAD_BE" 2>&1) && fail "check-package-quality.sh accepted AArch64 BE ELF"
grep -qF 'usr/bin/bad-be' <<< "$out" || fail "missing usr/bin/bad-be in cpq output: $out"

out=$(run_cpq "$PKG_BAD_ARM" 2>&1) && fail "check-package-quality.sh accepted ARM32 ELF"
grep -qF 'usr/bin/bad-arm' <<< "$out" || fail "missing usr/bin/bad-arm in cpq output: $out"

out=$(run_cpq "$PKG_FW" 2>&1) || fail "check-package-quality.sh rejected firmware package: $out"
out=$(run_cpq "$PKG_ANY" 2>&1) || fail "check-package-quality.sh rejected arch=any package: $out"
pass "check-package-quality.sh runs ELF gate before namcap check even under --allow-missing-namcap"

# ---------------------------------- make-device-overlay.sh functional ---------
mkdir -p "$WORK/qb-bad" "$WORK/qb-good" "$WORK/hex-bad" "$WORK/hex-good"
cp "$BINS/x86-64-le"  "$WORK/qb-bad/qbootctl"
cp "$BINS/aarch64-le" "$WORK/qb-good/qbootctl"
cp "$BINS/x86-64-le"  "$WORK/hex-bad/hexagonrpcd"
cp "$BINS/x86-64-le"  "$WORK/hex-bad/libhexagonrpc.so.0.5"
cp "$BINS/aarch64-le" "$WORK/hex-good/hexagonrpcd"
cp "$BINS/aarch64-le" "$WORK/hex-good/libhexagonrpc.so.0.5"

if SCHEDPLACE_BIN="$BINS/aarch64-le" HEXAGONRPCD_DIR="$WORK/hex-good" \
    bash "$REPO/scripts/make-device-overlay.sh" --bin-dir "$WORK/qb-bad" --out "$WORK/ov-bad-qb" >/dev/null 2>&1; then
    fail "make-device-overlay.sh accepted x86_64 qbootctl"
fi

out=$(SCHEDPLACE_BIN="$BINS/x86-64-le" HEXAGONRPCD_DIR="$WORK/hex-bad" \
    bash "$REPO/scripts/make-device-overlay.sh" --bin-dir "$WORK/qb-good" --out "$WORK/ov-bad-extras" 2>&1) \
    || fail "make-device-overlay.sh failed when optional schedplace/hexagonrpcd were foreign-arch: $out"
[ -x "$WORK/ov-bad-extras/usr/local/bin/qbootctl" ] || fail "missing qbootctl in ov-bad-extras"
[ ! -e "$WORK/ov-bad-extras/usr/bin/schedplace" ] || fail "x86_64 schedplace should have been refused"
[ ! -e "$WORK/ov-bad-extras/usr/bin/hexagonrpcd" ] || fail "x86_64 hexagonrpcd should have been refused"
[ ! -e "$WORK/ov-bad-extras/usr/lib/libhexagonrpc.so.0.5" ] || fail "x86_64 libhexagonrpc.so.0.5 should have been refused"

out=$(SCHEDPLACE_BIN="$BINS/aarch64-le" HEXAGONRPCD_DIR="$WORK/hex-good" \
    bash "$REPO/scripts/make-device-overlay.sh" --bin-dir "$WORK/qb-good" --out "$WORK/ov-good" 2>&1) \
    || fail "make-device-overlay.sh rejected valid aarch64 overlay binaries: $out"
[ -x "$WORK/ov-good/usr/local/bin/qbootctl" ] || fail "missing qbootctl in ov-good"
[ -x "$WORK/ov-good/usr/bin/schedplace" ] || fail "missing schedplace in ov-good"
[ -x "$WORK/ov-good/usr/bin/hexagonrpcd" ] || fail "missing hexagonrpcd in ov-good"
[ -x "$WORK/ov-good/usr/lib/libhexagonrpc.so.0.5" ] || fail "missing libhexagonrpc.so.0.5 in ov-good"
pass "make-device-overlay.sh enforces aarch64 ELF via elf_arch() for qbootctl, schedplace, hexagonrpcd, and libhexagonrpc"

# ---------------------------------- static wiring assertions ------------------
grep -q 'scripts/lib/elf-arch\.sh' "$REPO/scripts/build-local-pkgs.sh" \
    || fail "build-local-pkgs.sh does not source scripts/lib/elf-arch.sh"
grep -q 'check_pkg_aarch64_elfs' "$REPO/scripts/build-local-pkgs.sh" \
    || fail "build-local-pkgs.sh does not invoke check_pkg_aarch64_elfs"

grep -q 'scripts/lib/elf-arch\.sh' "$REPO/scripts/build-rootfs.sh" \
    || fail "build-rootfs.sh does not source scripts/lib/elf-arch.sh"
grep -q 'assert_aarch64_elf "\$TREE/\$file"' "$REPO/scripts/build-rootfs.sh" \
    || fail "build-rootfs.sh does not assert aarch64 ELF for overlay binaries"
grep -q 'libhexagonrpc\.so\.0\.5' "$REPO/scripts/build-rootfs.sh" \
    || fail "build-rootfs.sh does not check libhexagonrpc.so.0.5"
grep -q 'usr/lib/ladspa' "$REPO/scripts/build-rootfs.sh" \
    || fail "build-rootfs.sh does not check usr/lib/ladspa/*.so"
pass "build-local-pkgs.sh and build-rootfs.sh static wiring verified"

printf '[test-elf-arch-gate] ALL PASSED\n'
