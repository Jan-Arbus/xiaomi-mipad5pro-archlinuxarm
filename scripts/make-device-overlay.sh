#!/usr/bin/env bash
# Assemble the optional device overlay for build-rootfs.sh.
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=lib/elf-arch.sh
. "$REPO/scripts/lib/elf-arch.sh"
BUILD_ROOT=${BUILD_ROOT:-$REPO/.build}
OUT=$BUILD_ROOT/device-overlay
SCHEDPLACE_BIN=${SCHEDPLACE_BIN:-$BUILD_ROOT/schedplace/schedplace}
HEXAGONRPCD_DIR=${HEXAGONRPCD_DIR:-$BUILD_ROOT/hexagonrpcd}
BIN_DIRS=()
while [ $# -gt 0 ]; do
    case "$1" in
        --bin-dir) BIN_DIRS+=("$2"); shift 2 ;;
        --out) OUT=$2; shift 2 ;;
        -h|--help) echo "Usage: $0 [--bin-dir DIR] [--out DIR] (optional SCHEDPLACE_BIN and HEXAGONRPCD_DIR overrides)"; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

warn() { printf 'warning: %s\n' "$*" >&2; }

qbootctl_found=0
for dir in "${BIN_DIRS[@]}"; do
    if [ -x "$dir/qbootctl" ]; then
        if [ "$(elf_arch "$dir/qbootctl")" != "aarch64" ]; then
            echo "error: qbootctl at $dir/qbootctl is not an aarch64 ELF (got $(elf_arch "$dir/qbootctl"))" >&2
            exit 1
        fi
        install -D -m755 "$dir/qbootctl" "$OUT/usr/local/bin/qbootctl"
        qbootctl_found=1
        break
    fi
done
# qbootctl is not optional: without it the rootfs cannot switch the A/B slot back
# after an update (D-009). A missing --bin-dir used to be ignored silently, which
# is how the overlay shipped without it.
if [ "$qbootctl_found" -eq 0 ]; then
    echo 'no qbootctl found: run scripts/build-qbootctl.sh, then pass --bin-dir .build/qbootctl' >&2
    exit 1
fi

mkdir -p "$OUT"
if [ -x "$SCHEDPLACE_BIN" ] && [ "$(elf_arch "$SCHEDPLACE_BIN")" = "aarch64" ]; then
    install -D -m755 "$SCHEDPLACE_BIN" "$OUT/usr/bin/schedplace"
    if [ -f "$REPO/configs/perf/schedplace.conf" ]; then
        install -D -m644 "$REPO/configs/perf/schedplace.conf" "$OUT/etc/schedplace/schedplace.conf"
    else
        warn "missing configs/perf/schedplace.conf"
    fi
    if [ -f "$REPO/perf/schedplace/schedplace.service" ] && [ -f "$REPO/configs/perf/schedplace.conf" ]; then
        install -D -m644 "$REPO/perf/schedplace/schedplace.service" "$OUT/usr/lib/systemd/system/schedplace.service"
    else
        warn "schedplace.service skipped: unit or config missing"
        rm -f -- "$OUT/usr/lib/systemd/system/schedplace.service"
    fi
else
    warn "schedplace skipped: ARM aarch64 executable missing at $SCHEDPLACE_BIN"
    rm -f -- "$OUT/usr/bin/schedplace" "$OUT/usr/lib/systemd/system/schedplace.service"
fi
if [ -f "$HEXAGONRPCD_DIR/hexagonrpcd" ] &&
   [ "$(elf_arch "$HEXAGONRPCD_DIR/hexagonrpcd")" = "aarch64" ] &&
   [ "$(elf_arch "$HEXAGONRPCD_DIR/libhexagonrpc.so.0.5")" = "aarch64" ]; then
    install -D -m755 "$HEXAGONRPCD_DIR/libhexagonrpc.so.0.5" "$OUT/usr/lib/libhexagonrpc.so.0.5"
    install -D -m755 "$HEXAGONRPCD_DIR/hexagonrpcd" "$OUT/usr/bin/hexagonrpcd"
else
    warn "hexagonrpcd skipped: expected AArch64 daemon and libhexagonrpc in $HEXAGONRPCD_DIR"
fi
printf '%s\n' "$OUT"
