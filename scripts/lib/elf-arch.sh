#!/usr/bin/env bash
# ELF architecture helpers for kernel-headers, packages, device overlay, and
# rootfs payload gates. Source, do not execute.
#
# od instead of readelf/file keeps binutils out of the minimal build dependency
# list for single-file checks. Package archive inspection streams via bsdtar
# into python3 so large packages do not get extracted to disk.

elf_arch() { # $1=file -> aarch64 | x86-64 | unknown
    local file=${1-} hdr IFS=$' \t\n'
    [ -n "$file" ] && [ -f "$file" ] && [ -r "$file" ] || { printf 'unknown\n'; return 0; }
    # Need at least 20 bytes: e_ident[0..15], e_type[16..17], e_machine[18..19].
    hdr=$(od -An -tu1 -N20 -- "$file" 2>/dev/null) || { printf 'unknown\n'; return 0; }
    set -- $hdr
    [ "$#" -ge 20 ] || { printf 'unknown\n'; return 0; }
    # Magic: 0x7f 'E' 'L' 'F' (127 69 76 70)
    [ "$1:$2:$3:$4" = "127:69:76:70" ] || { printf 'unknown\n'; return 0; }
    # EI_CLASS ($5) must be 2 (ELF64) and EI_DATA ($6) must be 1 (ELFDATA2LSB).
    [ "$5:$6" = "2:1" ] || { printf 'unknown\n'; return 0; }
    # e_machine is little-endian u16 at offsets 18..19 ($19 and $20).
    case "${19}:${20}" in
        183:0) printf 'aarch64\n' ;;   # EM_AARCH64
        62:0)  printf 'x86-64\n' ;;    # EM_X86_64
        *)     printf 'unknown\n' ;;
    esac
}

assert_aarch64_elf() { # $1=file [$2=label] -> 0 if ELF64 LE EM_AARCH64, else 1
    local file=${1-} label=${2:-${1-}} got
    if [ -z "$file" ] || [ ! -f "$file" ]; then
        printf 'elf-arch: %s: missing or not a regular file\n' "$label" >&2
        return 1
    fi
    got=$(elf_arch "$file")
    if [ "$got" != "aarch64" ]; then
        printf 'elf-arch: %s: expected aarch64 ELF64 LE, got %s\n' "$label" "$got" >&2
        return 1
    fi
    return 0
}

check_pkg_aarch64_elfs() { # $1=pkgfile -> 0 if arch=any or all non-firmware ELFs are aarch64 ELF64 LE
    local pkgfile=${1-} info pkgarch rc=0
    if [ -z "$pkgfile" ] || [ ! -f "$pkgfile" ] || [ ! -r "$pkgfile" ]; then
        printf 'elf-arch: %s: package file missing or unreadable\n' "${pkgfile:-<empty>}" >&2
        return 1
    fi
    command -v bsdtar >/dev/null 2>&1 || {
        printf 'elf-arch: bsdtar is required to inspect %s\n' "$pkgfile" >&2
        return 1
    }
    command -v python3 >/dev/null 2>&1 || {
        printf 'elf-arch: python3 is required to inspect %s\n' "$pkgfile" >&2
        return 1
    }
    if ! info=$(bsdtar -xOf "$pkgfile" .PKGINFO 2>/dev/null); then
        printf 'elf-arch: %s: cannot read .PKGINFO\n' "$pkgfile" >&2
        return 1
    fi
    pkgarch=$(printf '%s\n' "$info" | sed -n 's/^arch = //p' | head -n 1 | tr -d '[:space:]')
    if [ "$pkgarch" = "any" ]; then
        return 0
    fi

    # Wrap in a subshell with set +e so PIPESTATUS captures both sides cleanly
    # even when the caller runs under `set -euo pipefail`. Pass the script via
    # -c (not a heredoc on stdin) so python3's sys.stdin.buffer receives the
    # bsdtar stream.
    local py_script
    IFS= read -r -d '' py_script <<'PYEOF' || true
import sys
import tarfile

SKIP_FILES = {".PKGINFO", ".BUILDINFO", ".MTREE", ".INSTALL"}
SKIP_PREFIXES = ("usr/lib/firmware/", "lib/firmware/")
CLASS_NAMES = {1: "ELF32", 2: "ELF64"}
MACHINE_NAMES = {
    3: "EM_386(3)",
    40: "EM_ARM(40)",
    62: "EM_X86_64(62)",
    164: "EM_QDSP6(164)",
    183: "EM_AARCH64(183)",
    243: "EM_RISCV(243)",
}

pkgfile = sys.argv[1]
bad = []

try:
    with tarfile.open(fileobj=sys.stdin.buffer, mode="r|") as tf:
        for member in tf:
            if not member.isfile():
                continue
            norm = member.name
            while norm.startswith("./"):
                norm = norm[2:]
            if norm in SKIP_FILES or norm.startswith(SKIP_PREFIXES):
                continue
            fobj = tf.extractfile(member)
            if fobj is None:
                continue
            header = fobj.read(20)
            if not header.startswith(b"\x7fELF"):
                continue
            if len(header) < 20:
                bad.append(f"{norm}: truncated ELF header ({len(header)} bytes)")
                continue
            ei_class = header[4]
            ei_data = header[5]
            if ei_data == 1:
                e_machine = int.from_bytes(header[18:20], "little")
                endian_desc = "little-endian"
            elif ei_data == 2:
                e_machine = int.from_bytes(header[18:20], "big")
                endian_desc = "big-endian"
            else:
                e_machine = int.from_bytes(header[18:20], "little")
                endian_desc = f"unknown-endian({ei_data})"
            if ei_class != 2 or ei_data != 1 or e_machine != 183:
                class_desc = CLASS_NAMES.get(ei_class, f"class={ei_class}")
                mach_desc = MACHINE_NAMES.get(e_machine, f"e_machine={e_machine}")
                bad.append(f"{norm}: {class_desc} {endian_desc} {mach_desc} (expected ELF64 little-endian EM_AARCH64(183))")
except (tarfile.TarError, OSError, EOFError) as exc:
    print(f"elf-arch: {pkgfile}: failed to read tar stream: {exc}", file=sys.stderr)
    sys.exit(1)

if bad:
    for msg in bad:
        print(f"elf-arch: {pkgfile}: {msg}", file=sys.stderr)
    sys.exit(1)
PYEOF
    (
        set +e
        bsdtar -cf - "@$pkgfile" | python3 -c "$py_script" "$pkgfile"
        local ps=("${PIPESTATUS[@]}")
        if [ "${ps[0]}" -ne 0 ]; then
            printf 'elf-arch: %s: bsdtar failed reading archive (rc=%d)\n' "$pkgfile" "${ps[0]}" >&2
            exit 1
        fi
        exit "${ps[1]}"
    ) || rc=$?
    return "$rc"
}
