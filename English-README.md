# Arch Linux ARM + GNOME on the Xiaomi Mi Pad 5 Pro

[English](English-README.md) | [简体中文](SChinese-README.md)

> [!TIP]
> **Sponsor / Maintainer's AI Model API Router — [skylineapirouter.xyz](https://skylineapirouter.xyz)**
>
> [![Skyline API Router](docs/assets/skyline-api-router.jpg)](https://skylineapirouter.xyz)
>
> One API key for 29 active models including Claude, Gemini, ChatGPT, and DeepSeek (supporting `chat` / `messages` / `responses` endpoints, plus free GLM-4-Flash).
> **Our guarantee: 100% authentic (never watered down) · Free trial for new users · Frequent giveaways & promos** — click the banner or visit [https://skylineapirouter.xyz](https://skylineapirouter.xyz).

Turn the Xiaomi Mi Pad 5 Pro into a genuinely usable desktop-class Arch Linux + GNOME tablet, while leaving the stock Android system intact as a dual-boot fallback.

This repository builds and maintains a complete system for `xiaomi-elish` (SM8250 / Snapdragon 870): U-Boot, the kernel and devicetrees, the GNOME desktop, cameras, colour management and charging control are all produced by traceable scripts and configuration.

| Core stack | Current state |
| --- | --- |
| Device | Xiaomi Mi Pad 5 Pro (`xiaomi-elish`), ARM64 / Qualcomm SM8250 |
| OS | Arch Linux ARM, using only the drzee `core` / `extra` / `forge` repositories |
| Desktop | GNOME 51.2 / Wayland, 166% scaling by default, GDM automatic login as `elish` |
| Boot | U-Boot v2026.10 → systemd-boot → Linux slot `b`; Android remains on slot `a` |
| Kernel | `linux-elish 7.3.8-30`, ThinLTO, 37 custom patches `0001`–`0037` |
| Root filesystem | F2FS, automatically expanded on first boot after an offline fsck gate |

> [!IMPORTANT]
> Current on-device acceptance is based on a **CSOT-panel device**. A tester has also confirmed that the **BOE panel** works.

## Hardware and feature support

| Hardware / feature | Status | Implementation and current limits |
| --- | --- | --- |
| GNOME, touch and the system on-screen keyboard | **Verified on device (CSOT)** | GDM logs directly into GNOME 51.2 on Wayland; touch input and the built-in on-screen keyboard work |
| CSOT display and touch | **Verified on device** | Stock Display P3 + 500 nit EDID; 60/120 Hz switching with synchronised TDDI touch |
| Colour and HDR | **Verified on device (CSOT)** | DPU CTM/PCC hardware calibration, stock-level CABC and the `elish-display-color` graphical controls; true HDR10/PQ under GNOME 51.2 |
| Front and rear cameras | **Verified on device (CSOT)** | `libcamera` + CN3927E VCM autofocus; `elish-camera-bridge` + `v4l2loopback` support GNOME Camera and third-party applications such as WeChat |
| SC8551 fast charging and charge control | **Verified on device (CSOT)** | Dual charge-pump fast charging with thermal and over-current protection; `elish-charge-control` provides 50/80/90% charge limits, charge pause and SMB5 simulated bypass power |
| Standby and power management | **Verified on device (CSOT)** | Suspend/resume supported; offline 1 Hz fuel-gauge polling removed, with on-demand GNSS power cycling that releases the `cx` power domain |
| Speakers and microphone | **Basic paths verified; known limitations** | Eight CS35L41 amplifiers with safe protected gain, a dynamic compressor, a quadratic volume curve and microphone capture; users have provided feedback on the increased volume and the complete audio path |
| FPC fingerprint reader | **Verified on device (CSOT)** | Enrollment and `verify-match` work |
| Goodix fingerprint reader | **Merged; on-device verification pending** | The GF3626 driver, QSEE support and devicetree are merged, and a tester has confirmed that it works on hardware |
| Airoha AG3335 GPS | **Verified on device (CSOT)** | Independent GNSS with the UART/clock and firmware path integrated into GeoClue |
| Wi-Fi / Bluetooth | **Verified on device (CSOT)** | Stable MAC addresses derived from the device serial number; built-in low-latency BLE HID parameters reduce Bluetooth keyboard stutter |
| Automatic rotation | **Verified on device (CSOT)** | Sensor-driven desktop rotation works |

See the [device verification record](docs/device-verification.md) for the full acceptance evidence. Unresolved items are tracked in the [defect ledger](bug.md).

## Installation

These instructions are for a Xiaomi Mi Pad 5 Pro with an unlocked bootloader. The process is: **download and verify artefacts from the same build → identify the panel and check the partitions → preview the flash → execute it explicitly → confirm the boot slot separately**.

> [!CAUTION]
> **Back up before you begin.** A first installation overwrites the `linux` partition and erases `dtbo_b` once. A stock or Android-only tablet also requires shrinking `userdata` in Recovery, which destroys all Android user data; **Format Data** is mandatory afterwards. Preserving Android does not preserve its user data.
>
> `scripts/flash-elish.sh` is the only flashing entry point with the complete set of safeguards. It defaults to `--dry-run` and writes only `boot_b`, `esp` and `linux`; a first installation may erase `dtbo_b` only through `--erase dtbo_b --allow-dtbo-erase` + `--confirm-erase dtbo_b`. The script rejects `flashall`, `wipe`, `format`, `userdata` and every other partition. It never touches slot `a` (Android) and never repartitions the device.

### 1. Download and verify from GitHub Actions

You can use the GitHub Actions build artefacts instead of compiling locally:

1. Open the repository's [Actions page](https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/actions).
2. Select `build-full-image`, then click `Run workflow`.
3. Wait for both jobs to succeed in order: `build-boot` → `build-rootfs-and-image`.
4. Download the two delivery artefacts from **the same successful run**:
   - `elish-flashable-boot-YYYYMMDD`
   - `elish-flashable-rootfs-YYYYMMDD`
5. Extract both into **the same date directory**, preserving their relative paths.

The run also produces an internal `elish-boot-stage-YYYYMMDD` artefact to pass files between jobs; it is **not a deliverable**. Running `build-boot` alone does not produce a rootfs, F2FS image or ESP, and cannot be used to install the system.

From the artefact directory, verify the files and decompress the root filesystem in this order:

```bash
sha256sum -c SHA256SUMS.release
sha256sum -c SHA256SUMS
zstd -d gnome-rootfs/linux-rootfs-f2fs.img.zst
sha256sum -c gnome-rootfs/linux-rootfs-f2fs.img.sha256
```

> [!WARNING]
> `.img.sha256` verifies the **decompressed `.img`**, not the downloaded `.zst`. Do not flash a `.tar.zst`, `.img.zst`, `.part` or bare kernel `Image`. CI provides only the compressed `.zst`; a local build provides the uncompressed `.img`.

**[Complete GitHub Actions build guide →](docs/rebuild.md#build-on-github-actions)**

### 2. Check the prerequisites and identify the panel

Before starting, confirm that:

- the host has `fastboot` (`android-tools`) and the `adb` needed for the Recovery partitioning step, with a reliable USB data cable and connection;
- after entering bootloader / fastboot mode, `fastboot devices` shows the intended tablet's serial number;
- Android remains intact on slot `a`, and you have established a recovery path;
- a stock or Android-only tablet has already had `esp` (at least 384 MiB; 512 MiB recommended) and `linux` (at least 8 GiB) created in Recovery; an existing installation only needs its layout checked;
- TWRP or OFRP Recovery for elish is available for a first installation.

The panel marker can only be read from `/proc/cmdline` in **Android or Recovery**; the Linux installed by this project does not carry that field. Stop if you cannot identify the panel—do not guess:

```bash
adb shell cat /proc/cmdline
```

| Panel | Marker in `msm_drm.dsi_display0=` | Corresponding ESP |
| --- | --- | --- |
| CSOT | `42_02_0a` | `esp-csot.img` |
| BOE | `35_02_0b` | `esp-boe.img` |

<details>
<summary><strong>First installation on a stock tablet: complete manual Recovery partitioning steps (erases Android user data)</strong></summary>

This procedure is adapted from the downstream [Lilageau/xiaomi-elish-fedora](https://github.com/Lilageau/xiaomi-elish-fedora) installation guide (`docs/Installation-Guide.md`) for this project's F2FS layout. It runs through ADB in TWRP/OFRP Recovery and is **not** part of `scripts/flash-elish.sh`.

> [!CAUTION]
> Back up all Android data first. Shrinking `userdata` truncates its filesystem and **erases all Android user data**; you must then run **Format Data** in Recovery. Never touch slot `a` or Android/system partitions (`boot_a`, `dtbo_a`, `super`/`system_a`/`vendor_a`/`product_a`, `modem`, `persist`, `efs`, etc.). Only shrink the existing `userdata` partition and create `esp` and `linux` in the space released at the end of the disk.

1. **Enter Recovery and enable ADB.** Temporary boot is recommended because it does not flash the recovery partition: `fastboot boot <your-recovery>.img`. You can also boot an installed Recovery, or enable USB debugging in Android and run `adb reboot recovery`. Enable ADB/MTP manually if Recovery requires it; `adb devices` should show `<serial>  recovery`.

2. **Identify the panel.** Run this in the Recovery ADB shell:

   ```bash
   adb shell cat /proc/cmdline
   ```

   If `msm_drm.dsi_display0=` contains `42_02_0a`, select `esp-csot.img`; if it contains `35_02_0b`, select `esp-boe.img`. Stop if the panel cannot be identified.

3. **Verify and push the repository's `parted` binary.** `./parted-arm64` at the repository root is the only whitelisted binary tracked in the repository, enforced by `scripts/audit-hygiene.sh`: a statically linked aarch64 GNU Parted 3.8 binary for Android 21 (NDK r28c), **1,704,672 bytes**, with SHA-256 **`01f78cae475222fd96cf556eaf38b8c4fc7016138cabd2bbd6cf1cf6fca54609`**. Take it from the root of the [canonical repository](https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm), then verify and push it from the host:

   ```bash
   sha256sum parted-arm64
   # expected: 01f78cae475222fd96cf556eaf38b8c4fc7016138cabd2bbd6cf1cf6fca54609
   file parted-arm64
   # expected: ELF 64-bit LSB executable, ARM aarch64, version 1 (SYSV), statically linked, for Android 21, built by NDK r28c (13676358), stripped
   adb push parted-arm64 /tmp/parted
   adb shell chmod 755 /tmp/parted
   adb shell /tmp/parted --version
   ```

   The final command should print `parted (GNU parted) 3.8`. Do not continue if either the hash or the `file` result differs.

4. **Inspect the partition table.** Enter `adb shell` in Recovery and run:

   ```bash
   /tmp/parted -s /dev/block/sda unit GiB print
   ```

   Confirm that `/dev/block/sda` is the tablet's internal disk; unmount `data` first if Recovery mounted it. If `parted` warns that a partition is in use, stop, unmount it and retry. Record the partition number, start and end of the `userdata` row. The example below (`34`, `11.0GiB` to `117.0GiB`) is illustrative only; use your own device's `print` output.

5. **Shrink `userdata` and create `esp` + `linux`.** Use whole MiB/GiB boundaries to match the 4096-byte logical sectors (parted's default alignment is 1 MiB). Leave enough space for Android; following the downstream guide, split the old extent in half with `new_end = start + (end − start) ÷ 2`, allocate 512 MiB to `esp`, and give the remainder to `linux`.

   - `esp` must be at least **384 MiB (402,653,184 bytes)** to hold the 384 MiB FAT32 ESP image with 4096-byte sectors; **512 MiB** is recommended.
   - `linux` must be at least **8 GiB (8,589,934,592 bytes)**. Allocate all remaining space to it (`100%`): after the first-boot fsck gate, F2FS expands to fill the partition. A partition of exactly 8 GiB leaves no room to grow.

   ```bash
   # Shrinking requires interactive confirmation; omit -s and type Yes when prompted
   /tmp/parted /dev/block/sda unit GiB resizepart 34 64.0GiB
   /tmp/parted -s /dev/block/sda unit GiB mkpart esp fat32 64.0GiB 64.5GiB
   /tmp/parted -s /dev/block/sda unit GiB mkpart linux ext4 64.5GiB 100%
   ```

   `mkpart` creates partition-table entries only; it does not format the partitions. `ext4` is only the GPT Linux-filesystem type hint. The actual root filesystem is F2FS; do not format it on the device.

6. **Set the ESP flag, verify the layout, then format data.** Find the new `esp` partition number in the `print` output (`35` in this example; use your actual output):

   ```bash
   /tmp/parted -s /dev/block/sda unit GiB print
   /tmp/parted -s /dev/block/sda set 35 esp on
   # If Name is not exactly esp / linux, correct it using the partition numbers from print:
   /tmp/parted -s /dev/block/sda name 35 esp
   /tmp/parted -s /dev/block/sda name 36 linux
   /tmp/parted -s /dev/block/sda unit GiB print
   ```

   Confirm that `userdata` is smaller, `esp` has the correct name and flag, `linux` is at least 8 GiB, all boundaries use whole MiB/GiB values (optionally run `parted ... align-check optimal <partition-number>`), and slot `a` is untouched. Still in Recovery, select **Wipe → Format Data** and enter `yes` to confirm. Exit the shell and reboot to the bootloader:

   ```bash
   exit
   adb reboot bootloader
   ```

See the [flashing guide](docs/flash-guide.md) and [GPT partition layout](docs/partitioning.md) for the complete specification.

</details>

### 3. Preview and execute the flash

From the repository root, set the extracted artefact directory and select the confirmed panel:

```bash
D=output/YYYYMMDD
read -r -p 'Confirmed panel (csot or boe): ' panel
```

A first installation must erase `dtbo_b`, otherwise Android's dtbo overlay prevents the panel DTB from taking effect. Do this **only once**, as a separate operation, with both erase gates:

```bash
args=(--release-dir "$D" --manifest "$D/MANIFEST" --panel "$panel" \
      --erase dtbo_b --allow-dtbo-erase)
bash scripts/flash-elish.sh "${args[@]}" --dry-run
bash scripts/flash-elish.sh "${args[@]}" --execute --confirm-erase dtbo_b
```

Routine flashing and re-flashing use only the following arguments, **without** `--erase`:

```bash
args=(--release-dir "$D" --panel "$panel" --manifest "$D/MANIFEST")
bash scripts/flash-elish.sh "${args[@]}" --dry-run
bash scripts/flash-elish.sh "${args[@]}" --execute
```

`--confirm-erase` is required only for non-interactive execution; with a terminal, the script asks you to type `dtbo_b`.

> [!IMPORTANT]
> If you already have a working Linux installation, do not perform the full flash above for routine maintenance. Use [`update.sh`](#existing-installation-one-command-update) or `pacman -U` instead. Do not repartition, erase `dtbo_b` again or overwrite the entire `linux` partition.

Check the dry-run output: the panel must be correct, the only write targets must be `boot_b` / `esp` / `linux`, a first installation must erase only `dtbo_b`, and every line must report `sha256 ok`. If you see `WARN no expected sha256`, provide `--boot-sha256` / `--esp-sha256` / `--root-sha256` or the missing sidecar first; `--execute` refuses unverified images.

Partition capacity is **not checked during the dry run**: `--execute` compares it using `fastboot getvar partition-size:<part>`. The dry run does not access the device and therefore cannot prove that the partitions are large enough. Stop on any failure, keep the terminal output and `FLASH-LOG`, and do not repeat writes just to see what happens.

> [!WARNING]
> A bare `fastboot flash` sequence in the Release notes bypasses image verification, capacity checks and erase confirmation even when it targets the same partitions. Always use `scripts/flash-elish.sh` with its complete safeguards.

### 4. Select the Linux slot or return to Android

Writing `boot_b` does not automatically make it the active slot. After flashing, confirm the slot before authorising a reboot separately:

- In fastboot mode, run `fastboot getvar current-slot` and confirm that it reports `b`; if not, run `fastboot set_active b` with separate authorisation, then check again.
- In a running Linux system, use `qbootctl -a` to inspect the active slot and `sudo /usr/local/bin/qbootctl -s 1` to select `b` (0 = `a` = Android, 1 = `b` = Linux).

`qbootctl -s` changes only priority / active / retry; it **does not set the success bit**. The `elish-abl-mark-success.service` in the image runs `qbootctl -m 1` after mounting the root filesystem, which stops ABL from decrementing the retry counter. After booting, confirm:

```bash
systemctl is-enabled elish-abl-mark-success.service
sudo /usr/local/bin/qbootctl -n 1
```

To return to Android, do not reflash anything: run `sudo /usr/local/bin/qbootctl -s 0` in Linux or `fastboot set_active a` in fastboot, verify the slot again, then authorise a reboot separately. Stop if you cannot establish the slot or Android's state.

## First boot and routine updates

> [!CAUTION]
> **The image enables `sshd` by default and ships with public default passwords: `elish` / `elish` and `root` / `1234`. Before connecting the tablet to a network after its first boot, change both passwords immediately; if you do not need remote login, stop and disable `sshd`.**

```bash
passwd
sudo passwd root
# If you do not use SSH:
sudo systemctl mask --now sshd
```

The `elish` user has passwordless sudo by default, so changing the default passwords is not something to postpone.

The first boot also automatically handles:

- **F2FS expansion:** the initramfs `elish-f2fs-resize` hook runs an offline `fsck.f2fs` gate and only then executes `resize.f2fs -f -F`. Logs are written to `/tmp/resize.log` and persisted to `/var/log/resize.log`; if the check fails, the root filesystem is not mounted read-write.
- **pacman keyring:** `elish-pacman-keyring.service` initialises the Arch Linux, drzee and `[elish]` repository keys and writes `/etc/pacman.d/gnupg/.elish-initialized`. Check it with `systemctl status elish-pacman-keyring --no-pager`; a successful oneshot may appear inactive.
- **GNOME desktop:** GDM logs in as `elish` and starts GNOME 51.2 on Wayland. See the [GNOME desktop guide](docs/gnome-desktop.md) for initial configuration.

<details>
<summary>Boot menu, panel and fingerprint variants</summary>

`loader/loader.conf` uses `timeout 3` and boots `arch-elish-<panel>.conf` by default. Each panel image contains only three boot entries:

- Standard boot: `arch-elish-<panel>.conf`
- Debug Mode: `arch-elish-<panel>-debug.conf`, gated by the `elish.debug=1` cmdline parameter
- Fallback initramfs: `arch-elish-<panel>-fallback.conf`

All three use the panel's FPC devicetree `sm8250-xiaomi-elish-<panel>-fpc.dtb` by default. Pass `--fp-variant goodix` at build time to switch all of them to the Goodix devicetree. If you flashed the wrong panel image, reflash the matching `esp-<panel>.img`.

</details>

### Existing installation: one-command update

A device that already runs this project does not need a full reflash. Run:

```bash
curl -fsSL https://raw.githubusercontent.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/main/update.sh | bash
```

The script first verifies that `/boot` is mounted, asks interactively whether to overwrite old configuration files that have migrated into packages, synchronises the `[elish]` repository and public key in `/etc/pacman.conf`, then runs `pacman -Syu` while preserving the optional package choices for `elish-speaker-dsp` / `mesa-turnip-git`. Reboot when it finishes.

The independently GPG-signed `[elish]` pacman repository currently publishes **21 packages**, including the kernel, device-specific libraries and applications, plus the optional `mesa-turnip-git` and `elish-speaker-dsp` packages. See [docs/pacman-repo.md](docs/pacman-repo.md) for repository policy and maintenance details.

<details>
<summary>Offline kernel update and verification</summary>

Confirm that the ESP is mounted at `/boot` (`findmnt --mountpoint /boot`), then install the packages:

```bash
sudo pacman -U linux-elish*.pkg.tar.zst
```

This glob matches only the `linux-elish` and `linux-elish-headers` packages, not the `*.pkg.tar.zst.sha256` checksum files. Using `*.pkg.tar.*` passes sidecars to pacman and aborts the entire transaction.

`linux-elish` ships `80-elish-boot-kernel.hook`: it first copies `/usr/lib/modules/<krel>/vmlinuz` to `/boot/vmlinuz-linux-elish`, after which `90-mkinitcpio-install` rebuilds the initramfs. Verify the installation with:

```bash
ls -l /boot/vmlinuz-linux-elish
sudo pacman -Q linux-elish linux-elish-headers
```

After rebooting, `uname -r` should report the new version. If `/boot` is not the mounted ESP, the hook emits a warning rather than silently succeeding. See [docs/kernel-update.md](docs/kernel-update.md) for update and rollback details.

</details>

> [!WARNING]
> For all other maintenance, synchronise only the affected files and restart the relevant services. Do not repartition or overwrite the entire `linux` partition. **Never maintain an existing installation by reflashing its rootfs.**

## Local builds and development

Local builds and GitHub Actions use the same scripts and configuration and produce the same artefact layout. A full build never flashes a device automatically.

**Host requirements:**

- Arch Linux x86_64, or Ubuntu 26.04 (x86_64 / aarch64);
- `sudo`, working mount namespaces, loop devices and F2FS kernel support;
- on x86_64, enable `qemu-aarch64` binfmt first (`systemctl restart systemd-binfmt`); aarch64 hosts do not need QEMU, but both architectures require `.build/aarch64-chroot`;
- allow tens of GiB: an 8 GiB system image, a probe copy of the same size (default `/var/tmp`, configurable with `--probe-dir`), and approximately 13 GiB for `.build/` (a measured reference, not a hard limit).

```bash
git clone https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm.git
cd xiaomi-mipad5pro-archlinuxarm
```

<details>
<summary><strong>Complete local build sequence and artefact directory</strong></summary>

See the [clean-host build guide](docs/rebuild.md#clean-host-build) for the exact commands and host dependencies. The order is fixed:

1. `bash scripts/build-rootfs.sh --resolve-only`: download and verify the bootstrap signature and resolve the package closure without producing a rootfs.
2. `sudo bash scripts/make-aarch64-chroot.sh --chroot "$CHROOT" --packages '…'`: create the ARM64 chroot; the guide contains the complete package list.
3. `bash scripts/build-kernel.sh`: produce the kernel `Image`, `Image.gz`, four panel/fingerprint DTBs (CSOT/BOE × Goodix/FPC), `modules.tar.zst` and the headers archive.
4. `PKG_BACKEND=chroot bash scripts/build-kernel-pkg.sh`: package `linux-elish` and `linux-elish-headers`.
5. `bash scripts/build-uboot.sh`: produce `u-boot.img` with the elish patches and landscape console.
6. `build-local-pkgs.sh` / `build-hexagonrpcd.sh` / `build-schedplace.sh` / `build-qbootctl.sh`: build the device-specific programs, then use `sudo … bash scripts/build-rootfs.sh …` to assemble the GNOME rootfs, initramfs and both ESP images (calling `make-esp-image.sh` internally).
7. `make-f2fs-image-root.sh`: produce the F2FS system image with the first-boot fsck gate.
8. `bash scripts/collect-manifest.sh --date YYYYMMDD`: aggregate `MANIFEST` and `SHA256SUMS`.

The complete artefacts are placed in:

```text
output/YYYYMMDD/
├── boot/
│   ├── u-boot.img
│   ├── vmlinuz-linux-elish
│   ├── initramfs-linux-elish.img
│   ├── initramfs-linux-elish-fallback.img
│   ├── dtbs/qcom/*.dtb
│   ├── esp-csot.img
│   ├── esp-boe.img
│   └── u-boot.inputs
├── kernel/
│   ├── Image / Image.gz
│   ├── dtbs/qcom/*.dtb
│   ├── modules.tar.zst
│   ├── config-7.3.8
│   ├── elish-patchset
│   ├── headers/ and linux-headers-7.3.8.tar.zst
│   ├── linux-elish-*.pkg.tar.zst
│   ├── linux-elish-headers-*.pkg.tar.zst
│   └── SHA256SUMS
├── gnome-rootfs/
│   ├── ArchLinux-aarch64-elish-gnome-rootfs.tar.zst
│   ├── linux-rootfs-f2fs.img
│   └── linux-rootfs-f2fs.img.sha256
├── MANIFEST.kernel
├── MANIFEST.boot
├── MANIFEST.rootfs
├── MANIFEST
└── SHA256SUMS
```

- `u-boot.img`: the U-Boot image, written only to `boot_b`.
- `vmlinuz-linux-elish`, the two `initramfs` images and `dtbs/qcom/*.dtb`: ESP contents packaged into `esp-<panel>.img`.
- `esp-csot.img` / `esp-boe.img`: the 384 MiB CSOT / BOE ESP images, written to the `esp` partition.
- `linux-rootfs-f2fs.img`: the system image written to the `linux` partition; do not bypass the safeguards by running `fastboot flash linux` directly.
- `ArchLinux-aarch64-elish-gnome-rootfs.tar.zst`: a rootfs archive that **cannot** be flashed as a partition image.
- `kernel/linux-headers-*.tar.zst`: a kernel-headers source archive, not a pacman package.
- `elish-patchset` and `config-7.3.8`: the patch set and final configuration for auditing and reproducing the build.

</details>

> [!NOTE]
> The local workflow does not publish a Release. `scripts/build-release.sh` publishes by default; pass `--no-publish` when you only want to build. The GitHub Release source archive for the default kernel baseline `elish-7.3.8` has not been uploaded yet (D-022): before a clean build, publish that Release asset or pre-populate `.build/dl/linux-elish-7.3.8.tar.gz` locally.

## Architecture and source map

```text
boot_b       mainline U-Boot v2026.10
   │ EFI loader
   ▼
esp          4K-sector FAT32, mounted at /boot, systemd-boot
   │ vmlinuz-linux-elish + initramfs + panel/fingerprint DTB
   ▼
mkinitcpio   elish-firmware → elish-f2fs-resize → block → filesystems
   │ fsck gate → resize.f2fs → switch_root
   ▼
linux        F2FS → systemd → GDM (Wayland) → GNOME 51.2 automatic login
```

| Path | Contents |
| --- | --- |
| `configs/kernel/` | Kernel baseline configuration, patches `0001`–`0037`, configuration fragments and quality gates |
| `configs/uboot/elish.config` | U-Boot configuration delta |
| `configs/rootfs/` | Package manifest and rootfs overlay; the single source of truth for system configuration |
| `packages/local/` | Kernel, device libraries, desktop control applications and locally patched packages |
| `scripts/` | Build, verification, packaging, publishing and safe-flashing scripts |
| `output/YYYYMMDD/` | Deliverables with `MANIFEST` and checksums; untracked build caches live in `.build/` |

## Documentation

| Topic | Document |
| --- | --- |
| Local builds and GitHub Actions | [docs/rebuild.md](docs/rebuild.md) |
| Build performance and resource usage | [docs/build-performance.md](docs/build-performance.md) |
| Flashing, kernel upgrades and returning to Android | [docs/flash-guide.md](docs/flash-guide.md) |
| GPT partition layout and filesystems | [docs/partitioning.md](docs/partitioning.md) |
| On-device kernel updates and rollback | [docs/kernel-update.md](docs/kernel-update.md) |
| `[elish]` signed repository and `update.sh` | [docs/pacman-repo.md](docs/pacman-repo.md) |
| GNOME desktop configuration and first boot | [docs/gnome-desktop.md](docs/gnome-desktop.md) |
| Stock colour calibration, CABC and 60/120 Hz | [docs/display-color.md](docs/display-color.md) |
| HDR10/PQ and colour modes | [docs/hdr.md](docs/hdr.md) |
| Cameras, autofocus and the bridge layer | [docs/camera-bringup.md](docs/camera-bringup.md) |
| SC8551 fast charging, charge limits and bypass power | [docs/power-charging.md](docs/power-charging.md) |
| Speaker/microphone drivers, UCM and the protection compressor | [docs/audio.md](docs/audio.md) |
| FPC / Goodix fingerprint readers | [docs/fingerprint.md](docs/fingerprint.md) |
| Airoha AG3335 GPS and GeoClue | [docs/gps.md](docs/gps.md) |
| Optional `mesa-turnip-git` | [docs/gpu-turnip.md](docs/gpu-turnip.md) |
| Stable Wi-Fi / Bluetooth MAC addresses | [docs/network-mac.md](docs/network-mac.md) |
| tmpfs logging and storage protection | [docs/log2ram.md](docs/log2ram.md) |
| Device verification record | [docs/device-verification.md](docs/device-verification.md) |
| Architecture decisions and rationale | [docs/decisions.md](docs/decisions.md) |
| Known issues and defect ledger | [bug.md](bug.md) |

## License

This project is licensed under the **GNU General Public License v2.0 (GPL-2.0)**. You may use, modify and redistribute it under the terms of that license.

See [LICENSE](LICENSE) for the full license text.
