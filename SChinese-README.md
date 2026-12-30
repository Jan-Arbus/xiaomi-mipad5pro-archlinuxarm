# 小米平板 5 Pro 上的 Arch Linux ARM + GNOME

[English](English-README.md) | [简体中文](SChinese-README.md)

> [!TIP]
> **赞助 / 站长自营 AI 模型 API 中转站 — [skylineapirouter.xyz](https://skylineapirouter.xyz)**
>
> [![Skyline API Router](docs/assets/skyline-api-router.jpg)](https://skylineapirouter.xyz)
>
> 一个 API Key 接入 Claude、Gemini、ChatGPT、DeepSeek 等 29 个已启用模型（支持 `chat` / `messages` / `responses` 三种协议，GLM-4-Flash 免费调用）。
> **郑重保证：永不掺水 · 新人试用 · 常做福利** — 点击图片或访问 [https://skylineapirouter.xyz](https://skylineapirouter.xyz) 体验。

把小米平板 5 Pro 打造成真正可用的桌面级 Arch Linux + GNOME 平板，同时无损保留原厂 Android 双系统退路。

这是一套面向 `xiaomi-elish`（SM8250 / 骁龙 870）的完整系统镜像与维护仓库：从 U-Boot、内核和设备树，到 GNOME 桌面、相机、色彩管理与充电控制，均由可追溯的脚本和配置构建。

| 核心栈     | 当前状态                                                                 |
| ---------- | ------------------------------------------------------------------------ |
| 设备       | Xiaomi Mi Pad 5 Pro（`xiaomi-elish`），ARM64 / Qualcomm SM8250           |
| 系统       | Arch Linux ARM，仅使用 drzee `core` / `extra` / `forge` 源               |
| 桌面       | GNOME 51.2 / Wayland，默认 166% 缩放，GDM 自动登录 `elish`               |
| 引导       | U-Boot v2026.10 → systemd-boot → Linux slot `b`；Android 保留在 slot `a` |
| 内核       | `linux-elish 7.3.8-30`，ThinLTO，37 个定制补丁 `0001`–`0037`             |
| 根文件系统 | F2FS，首次启动通过离线 fsck 门禁后自动扩容                               |

> [!IMPORTANT]
> 当前实机验收以 **CSOT 面板设备**为准。**BOE面板**已有测试者确认可用。

## 硬件与特性支持

| 硬件 / 特性               | 状态                         | 当前实现与边界                                                                                                 |
| ------------------------- | ---------------------------- | -------------------------------------------------------------------------------------------------------------- |
| GNOME、触控与系统触屏键盘 | **已实机验收（CSOT）**       | GDM 自动登录 GNOME 51.2 Wayland；触控输入与系统内置触屏键盘可用                                                |
| CSOT 显示与触控           | **已实机验收**               | 原厂 Display P3 + 500 nit EDID；60/120 Hz 切换并联动 TDDI 触控同步                                             |
| 色彩与 HDR                | **已实机验收（CSOT）**       | DPU CTM/PCC 硬件校准、原厂级 CABC、`elish-display-color` 图形控制；GNOME 51.2 下真 HDR10/PQ                    |
| 前后摄像头                | **已实机验收（CSOT）**       | `libcamera` + CN3927E VCM 自动对焦；`elish-camera-bridge` + `v4l2loopback` 支持 GNOME 相机与微信等第三方应用。 |
| SC8551 快充与充电控制     | **已实机验收（CSOT）**       | 双电荷泵快充，含温控/过流保护；`elish-charge-control` 支持 50/80/90% 限充、暂停充电与 SMB5 模拟旁路供电        |
| 待机与电源管理            | **已实机验收（CSOT）**       | 支持挂起/恢复；移除离线 1 Hz 电量计轮询，GNSS 按需上下电并释放 `cx` 电源域                                     |
| 扬声器与麦克风            | **基础路径已验收；已知限制** | 8 功放 CS35L41 安全保护增益、动态压缩器、二次方音量曲线与麦克风采集；音量提升、完整音频已有用户反馈            |
| FPC 指纹                  | **已实机验收（CSOT）**       | 指纹录入与 `verify-match` 可用                                                                                 |
| Goodix 指纹               | **已合入待实机验证**         | GF3626 驱动、QSEE 支持与设备树已合入，已有测试者硬件实测可用                                                   |
| Airoha AG3335 GPS         | **已实机验收（CSOT）**       | 独立 GNSS、UART/时钟与固件链路，已接入 GeoClue                                                                 |
| Wi-Fi / 蓝牙              | **已实机验收（CSOT）**       | 基于设备序列号派生稳定 MAC；内置 BLE 低延迟 HID 参数，改善蓝牙键盘卡顿                                         |
| 自动旋转                  | **已实机验收（CSOT）**       | 传感器与桌面方向联动可用                                                                                       |

完整验收证据见 [实机验收记录](docs/device-verification.md)，未解决项集中记录在 [缺陷台账](bug.md)。

## 安装系统

适用于已经解锁 Bootloader 的小米平板 5 Pro。整个流程分为：**下载并校验同一次构建的产物 → 确认面板和分区 → 预演刷写 → 显式执行 → 单独确认启动槽位**。

> [!CAUTION]
> **先备份，再操作。** 首次安装会覆盖 `linux` 分区并擦除一次 `dtbo_b`。原厂/仅 Android 平板还需要在 Recovery 中缩小 `userdata`，这会破坏并清空全部 Android 用户数据，分区后必须执行 **Format Data**。保留 Android 系统不等于保留 Android 用户数据。
>
> `scripts/flash-elish.sh` 是唯一带完整门禁的刷机入口：默认 `--dry-run`，仅写 `boot_b`、`esp`、`linux`；首次安装仅通过 `--erase dtbo_b --allow-dtbo-erase` + `--confirm-erase dtbo_b` 擦除 `dtbo_b`。脚本拒绝 `flashall`、`wipe`、`format`、`userdata` 及其他分区，绝不触碰 slot `a`（Android），也绝不重新分区。

### 1. 从 GitHub Actions 下载并校验

不想本地编译时，可直接使用 GitHub Actions 构建产物：

1. 打开仓库的 [Actions 页面](https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/actions)。
2. 选择 `build-full-image`，点击 `Run workflow`。
3. 等待两个作业依次成功：`build-boot` → `build-rootfs-and-image`。
4. 下载**同一次成功构建**产生的两个交付 Artifact：
   - `elish-flashable-boot-YYYYMMDD`
   - `elish-flashable-rootfs-YYYYMMDD`
5. 将两者解压到**同一个日期目录**，保持相对路径不变。

同一次运行还会附带内部工件 `elish-boot-stage-YYYYMMDD`，仅供作业之间传递，**不是交付物**。单独运行 `build-boot` 也不会生成 rootfs、F2FS 镜像和 ESP，不能据此装机。

在产物目录中按顺序校验并解压根文件系统：

```bash
sha256sum -c SHA256SUMS.release
sha256sum -c SHA256SUMS
zstd -d gnome-rootfs/linux-rootfs-f2fs.img.zst
sha256sum -c gnome-rootfs/linux-rootfs-f2fs.img.sha256
```

> [!WARNING]
> `.img.sha256` 校验的是**解压后的 `.img`**，不是下载得到的 `.zst`。不要刷写 `.tar.zst`、`.img.zst`、`.part` 或裸内核 `Image`。CI 只提供压缩后的 `.zst`，本地构建提供未压缩的 `.img`。

**[GitHub Actions 完整构建指南 →](docs/rebuild.md#build-on-github-actions)**

### 2. 核对前置条件与面板

开始前确认：

- 主机已安装 `fastboot`（`android-tools`）和 Recovery 分区步骤所需的 `adb`，USB 数据线与连接稳定；
- 设备进入 bootloader / fastboot 模式后，`fastboot devices` 能看到目标设备序列号；
- Android 仍完整保留在槽位 `a`，并已准备可验证的恢复路径；
- 原厂/仅 Android 平板已先在 Recovery 创建 `esp`（至少 384 MiB，推荐 512 MiB）与 `linux`（至少 8 GiB）；已有安装只需核对布局；
- 首次安装已准备适用于 elish 的 TWRP 或 OFRP Recovery。

面板标识只能从 **Android 或 Recovery** 的 `/proc/cmdline` 读取；本项目安装的 Linux cmdline 没有该字段。无法确认面板时停止，不要猜测：

```bash
adb shell cat /proc/cmdline
```

| 面板 | `msm_drm.dsi_display0=` 中的标识 | 对应 ESP       |
| ---- | -------------------------------- | -------------- |
| CSOT | `42_02_0a`                       | `esp-csot.img` |
| BOE  | `35_02_0b`                       | `esp-boe.img`  |

<details>
<summary><strong>原厂平板首次安装：Recovery 手动分区完整步骤（会清空 Android 用户数据）</strong></summary>

本流程改编自下游 [Lilageau/xiaomi-elish-fedora](https://github.com/Lilageau/xiaomi-elish-fedora) 安装指南（`docs/Installation-Guide.md`），适配本项目的 F2FS 布局。它通过 ADB 在 TWRP/OFRP Recovery 中执行，**不是** `scripts/flash-elish.sh` 的一部分。

> [!CAUTION]
> 务必先完整备份 Android 数据。缩小 `userdata` 会截断其文件系统并**清除全部 Android 用户数据**，随后必须在 Recovery 中执行 **Format Data / 格式化 data**。绝不触碰槽位 `a` 或 Android/系统分区（`boot_a`、`dtbo_a`、`super`/`system_a`/`vendor_a`/`product_a`、`modem`、`persist`、`efs` 等）。只缩小现有 `userdata`，并在释放出的尾部空间新建 `esp` 和 `linux`。

1. **进入 Recovery 并启用 ADB。** 推荐临时启动，不会刷入 recovery 分区：`fastboot boot <your-recovery>.img`。也可启动已安装的 Recovery，或在 Android 中开启 USB 调试后执行 `adb reboot recovery`。如 Recovery 需要，手动开启 ADB/MTP；`adb devices` 应显示 `<serial>  recovery`。

2. **确认面板。** 在 Recovery 的 ADB shell 中执行：

   ```bash
   adb shell cat /proc/cmdline
   ```

   `msm_drm.dsi_display0=` 的值包含 `42_02_0a` 选择 `esp-csot.img`；包含 `35_02_0b` 选择 `esp-boe.img`。无法确认面板时停止。

3. **校验并推送仓库自带的 `parted`。** 仓库根目录的 `./parted-arm64` 是唯一列入白名单的受跟踪二进制，由 `scripts/audit-hygiene.sh` 强制检查：面向 Android 21（NDK r28c）的静态链接 aarch64 GNU Parted 3.8，大小 **1,704,672 字节**，SHA-256 **`01f78cae475222fd96cf556eaf38b8c4fc7016138cabd2bbd6cf1cf6fca54609`**。从[规范仓库](https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm)根目录取用，在主机上校验并推送：

   ```bash
   sha256sum parted-arm64
   # 预期：01f78cae475222fd96cf556eaf38b8c4fc7016138cabd2bbd6cf1cf6fca54609
   file parted-arm64
   # 预期：ELF 64-bit LSB executable, ARM aarch64, version 1 (SYSV), statically linked, for Android 21, built by NDK r28c (13676358), stripped
   adb push parted-arm64 /tmp/parted
   adb shell chmod 755 /tmp/parted
   adb shell /tmp/parted --version
   ```

   最后一条命令应输出 `parted (GNU parted) 3.8`；任一哈希或 `file` 结果不符时不要继续。

4. **查看分区表。** 在 Recovery 中进入 `adb shell` 并执行：

   ```bash
   /tmp/parted -s /dev/block/sda unit GiB print
   ```

   确认 `/dev/block/sda` 是平板内部磁盘；如果 Recovery 已挂载 `data`，先卸载。若 `parted` 警告分区正在使用，停止、卸载后重试。记下 `userdata` 行的分区号、起始和结束位置。下面的示例（`34`，`11.0GiB` 到 `117.0GiB`）仅供说明，必须使用自己设备的 `print` 输出。

5. **缩小 `userdata` 并新建 `esp` + `linux`。** 起止点使用整 MiB/GiB，以适配 4096 字节逻辑扇区（parted 默认 1 MiB 对齐）。给 Android 保留足够空间；参照下游指南对半切分：`new_end = start + (end − start) ÷ 2`，然后 `esp` 分配 512 MiB，其余全部给 `linux`。

   - `esp` 至少需要 **384 MiB（402,653,184 字节）**，以容纳 384 MiB、4096 字节扇区的 FAT32 ESP 镜像；推荐 **512 MiB**。
   - `linux` 至少需要 **8 GiB（8,589,934,592 字节）**；请将剩余空间全部分配给它（`100%`），首次启动通过 fsck 门禁后会把 F2FS 扩展到整个分区。恰好 8 GiB 没有增长空间。

   ```bash
   # 缩小分区需交互确认，去掉 -s 并在提示时输入 Yes
   /tmp/parted /dev/block/sda unit GiB resizepart 34 64.0GiB
   /tmp/parted -s /dev/block/sda unit GiB mkpart esp fat32 64.0GiB 64.5GiB
   /tmp/parted -s /dev/block/sda unit GiB mkpart linux ext4 64.5GiB 100%
   ```

   `mkpart` 只创建分区表项，不格式化分区。`ext4` 只是 GPT 的 Linux 文件系统类型提示；实际根文件系统是 F2FS，不要在设备上格式化它。

6. **设置 ESP 标志、复查，然后格式化 data。** 从 `print` 输出找到新建 `esp` 的分区号（示例 `35`，以实际输出为准）：

   ```bash
   /tmp/parted -s /dev/block/sda unit GiB print
   /tmp/parted -s /dev/block/sda set 35 esp on
   # 若 Name 列不是精确的 esp / linux，用 print 中的分区号修正：
   /tmp/parted -s /dev/block/sda name 35 esp
   /tmp/parted -s /dev/block/sda name 36 linux
   /tmp/parted -s /dev/block/sda unit GiB print
   ```

   确认 `userdata` 已缩小、`esp` 名称与标志正确、`linux` 不小于 8 GiB、边界为整 MiB/GiB（可选执行 `parted ... align-check optimal <分区号>`），并且槽位 `a` 完全未动。仍在 Recovery 中执行 **Wipe → Format Data / 清除 → 格式化 data** 并输入 `yes` 确认。退出 shell 并重启到 bootloader：

   ```bash
   exit
   adb reboot bootloader
   ```

完整规范见 [刷机指南](docs/flash-guide.md)与 [GPT 分区布局](docs/partitioning.md)。

</details>

### 3. 预演并执行刷写

进入仓库根目录，指定解压好的产物目录并选择已确认的面板：

```bash
D=output/YYYYMMDD
read -r -p 'Confirmed panel (csot or boe): ' panel
```

首次安装必须先擦除 `dtbo_b`，否则 Android 的 dtbo 覆盖层会让面板 DTB 不生效。这一步**只做一次**，单独执行，并同时携带两个擦除门禁：

```bash
args=(--release-dir "$D" --manifest "$D/MANIFEST" --panel "$panel" \
      --erase dtbo_b --allow-dtbo-erase)
bash scripts/flash-elish.sh "${args[@]}" --dry-run
bash scripts/flash-elish.sh "${args[@]}" --execute --confirm-erase dtbo_b
```

日常刷写与再次刷写只使用下面这组参数，**不得**包含 `--erase`：

```bash
args=(--release-dir "$D" --panel "$panel" --manifest "$D/MANIFEST")
bash scripts/flash-elish.sh "${args[@]}" --dry-run
bash scripts/flash-elish.sh "${args[@]}" --execute
```

`--confirm-erase` 只在非交互运行时必需；有终端时脚本会要求手输 `dtbo_b`。

> [!IMPORTANT]
> 已有可用 Linux 系统时，不要为了日常维护执行上述完整刷写。请改用 [`update.sh`](#已有系统一行更新) 或 `pacman -U`，不要重新分区，也不要再次擦除 `dtbo_b` 或整块覆盖 `linux`。

检查预演结果，确认目标面板正确、只有 `boot_b` / `esp` / `linux` 三个写入目标、首次安装仅擦除 `dtbo_b`，且每行出现 `sha256 ok`。出现 `WARN no expected sha256` 时，先用 `--boot-sha256` / `--esp-sha256` / `--root-sha256` 或补齐 sidecar；`--execute` 会拒绝无校验镜像。

分区容量**不在预演中检查**：`--execute` 时才用 `fastboot getvar partition-size:<part>` 比较，预演不读设备，因此预演不能证明容量足够。任一步骤失败都应停止，保留终端输出与 `FLASH-LOG`，不要重复写入来“试试看”。

> [!WARNING]
> Release 说明中的裸 `fastboot flash` 序列即使写入相同分区，也会放弃镜像校验、容量检查与擦除确认。请始终使用带完整门禁的 `scripts/flash-elish.sh`。

### 4. 选择 Linux 槽位，或切回 Android

写入 `boot_b` 不会自动让它成为活动槽位。刷写完成后先确认槽位，再单独授权重启：

- fastboot 模式：`fastboot getvar current-slot` 确认是 `b`；若不是，单独授权后执行 `fastboot set_active b`，再复核一次。
- 已启动的 Linux：`qbootctl -a` 查看活动槽位，`sudo /usr/local/bin/qbootctl -s 1` 切到 `b`（0 = `a` = Android，1 = `b` = Linux）。

`qbootctl -s` 只改 priority / active / retry，**不设置 success 位**。镜像内的 `elish-abl-mark-success.service` 会在挂载根文件系统后执行 `qbootctl -m 1`，ABL 才停止递减重试计数。开机后确认：

```bash
systemctl is-enabled elish-abl-mark-success.service
sudo /usr/local/bin/qbootctl -n 1
```

需要回到 Android 时，不要重刷任何镜像：在 Linux 中执行 `sudo /usr/local/bin/qbootctl -s 0`，或在 fastboot 下执行 `fastboot set_active a`，复核槽位后再单独授权重启。无法确认槽位或 Android 状态时停止操作。

## 首次启动与日常更新

> [!CAUTION]
> **镜像默认启用 `sshd`，并带公开默认密码：`elish` / `elish`，`root` / `1234`。首次开机连网前，务必立即修改两个密码；不需要远程登录时关闭并禁用 `sshd`。**

```bash
passwd
sudo passwd root
# 不使用 SSH 时：
sudo systemctl mask --now sshd
```

`elish` 用户默认具有免密 sudo 权限，因此修改默认密码不是可推迟的可选项。

首次启动还会自动完成：

- **F2FS 扩容：** initramfs 的 `elish-f2fs-resize` 钩子先运行离线 `fsck.f2fs` 门禁，通过后才执行 `resize.f2fs -f -F`。日志从 `/tmp/resize.log` 持久化到 `/var/log/resize.log`；检查失败时不会以读写方式挂载根文件系统。
- **pacman keyring：** `elish-pacman-keyring.service` 初始化 Arch Linux、drzee 与 `[elish]` 源密钥，并写入 `/etc/pacman.d/gnupg/.elish-initialized`。可用 `systemctl status elish-pacman-keyring --no-pager` 检查；成功的 oneshot 可能显示 inactive。
- **GNOME 桌面：** GDM 自动登录 `elish`，进入 Wayland 上的 GNOME 51.2。首次配置见 [GNOME 桌面指南](docs/gnome-desktop.md)。

<details>
<summary>引导菜单、面板与指纹变体</summary>

`loader/loader.conf` 使用 `timeout 3`，默认启动 `arch-elish-<panel>.conf`。每个面板镜像只保留三个引导项：

- 标准启动：`arch-elish-<panel>.conf`
- Debug Mode：`arch-elish-<panel>-debug.conf`，由 cmdline `elish.debug=1` 门控
- fallback initramfs：`arch-elish-<panel>-fallback.conf`

三项默认都使用该面板的 FPC 设备树 `sm8250-xiaomi-elish-<panel>-fpc.dtb`；构建时传 `--fp-variant goodix` 可统一切换为 Goodix 设备树。刷错面板镜像时，应重刷匹配的 `esp-<panel>.img`。

</details>

### 已有系统：一行更新

已经安装本项目的设备不需要重刷完整镜像。运行：

```bash
curl -fsSL https://raw.githubusercontent.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/main/update.sh | bash
```

脚本会先校验 `/boot` 已挂载，再交互式询问是否覆盖已迁移到软件包内的旧版配置，同步 `/etc/pacman.conf` 中的 `[elish]` 源与公钥，随后执行 `pacman -Syu`，并保留 `elish-speaker-dsp` / `mesa-turnip-git` 的可选包选择。完成后重启设备。

独立 GPG 签名的 `[elish]` pacman 源目前发布 **21 个包**，包括内核、设备专用库和应用，以及可选 `mesa-turnip-git` 与 `elish-speaker-dsp`。软件源策略与维护细节见 [docs/pacman-repo.md](docs/pacman-repo.md)。

<details>
<summary>离线内核更新与核验</summary>

先确认 ESP 已挂载到 `/boot`（`findmnt --mountpoint /boot`），再安装软件包：

```bash
sudo pacman -U linux-elish*.pkg.tar.zst
```

该通配符只匹配 `linux-elish` 与 `linux-elish-headers` 两个包，不会匹配 `*.pkg.tar.zst.sha256` 校验文件；使用 `*.pkg.tar.*` 会把 sidecar 交给 pacman，导致整笔事务失败。

`linux-elish` 携带 `80-elish-boot-kernel.hook`：先把 `/usr/lib/modules/<krel>/vmlinuz` 复制到 `/boot/vmlinuz-linux-elish`，再由 `90-mkinitcpio-install` 重建 initramfs。安装后确认：

```bash
ls -l /boot/vmlinuz-linux-elish
sudo pacman -Q linux-elish linux-elish-headers
```

重启后 `uname -r` 应显示新版本；若 `/boot` 没有挂载 ESP，钩子会告警而不会静默成功。更新与回滚细节见 [docs/kernel-update.md](docs/kernel-update.md)。

</details>

> [!WARNING]
> 其他维护操作只同步对应文件并重启相关服务，不要重新分区或整块覆盖 `linux` 分区。**已有系统严禁通过重刷 rootfs 维护。**

## 本地构建与二次开发

本地与 GitHub Actions 使用同一批脚本、同一份配置，产物布局一致。完整构建不会自动刷写设备。

**主机要求：**

- Arch Linux x86_64，或 Ubuntu 26.04（x86_64 / aarch64）；
- 需要 `sudo`、可用的 mount namespace、loop 设备与 F2FS 内核支持；
- x86_64 主机先启用 `qemu-aarch64` binfmt（`systemctl restart systemd-binfmt`）；aarch64 主机不需要 QEMU，但两种架构都需要 `.build/aarch64-chroot`；
- 预留数十 GiB：8 GiB 系统镜像、一份同样大小的探测副本（默认 `/var/tmp`，可用 `--probe-dir` 改路径），以及约 13 GiB `.build/`（实测参考，非硬性上限）。

```bash
git clone https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm.git
cd xiaomi-mipad5pro-archlinuxarm
```

<details>
<summary><strong>完整本地构建顺序与产物目录</strong></summary>

准确命令与主机依赖见 [本地完整构建指南](docs/rebuild.md#clean-host-build)，顺序固定：

1. `bash scripts/build-rootfs.sh --resolve-only`：下载并验签 bootstrap、解析软件包闭包，不生成 rootfs。
2. `sudo bash scripts/make-aarch64-chroot.sh --chroot "$CHROOT" --packages '…'`：建立 ARM64 chroot，完整软件包列表见指南。
3. `bash scripts/build-kernel.sh`：生成内核 `Image`、`Image.gz`、四份面板/指纹 DTB（CSOT/BOE × Goodix/FPC）、`modules.tar.zst` 与 headers 归档。
4. `PKG_BACKEND=chroot bash scripts/build-kernel-pkg.sh`：打包 `linux-elish` 与 `linux-elish-headers`。
5. `bash scripts/build-uboot.sh`：生成含 elish 补丁与横屏控制台的 `u-boot.img`。
6. `build-local-pkgs.sh` / `build-hexagonrpcd.sh` / `build-schedplace.sh` / `build-qbootctl.sh`：构建设备专用程序，随后由 `sudo … bash scripts/build-rootfs.sh …` 组装 GNOME rootfs、initramfs 与两个 ESP 镜像（内部调用 `make-esp-image.sh`）。
7. `make-f2fs-image-root.sh`：生成带首次启动 fsck 门禁的 F2FS 系统镜像。
8. `bash scripts/collect-manifest.sh --date YYYYMMDD`：聚合 `MANIFEST` 与 `SHA256SUMS`。

完整产物位于：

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
│   ├── headers/ 与 linux-headers-7.3.8.tar.zst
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

- `u-boot.img`：U-Boot 引导镜像，只写 `boot_b`。
- `vmlinuz-linux-elish`、两个 `initramfs` 与 `dtbs/qcom/*.dtb`：ESP 内容，打包进 `esp-<panel>.img`。
- `esp-csot.img` / `esp-boe.img`：CSOT / BOE 对应的 384 MiB ESP 镜像，写 `esp` 分区。
- `linux-rootfs-f2fs.img`：写 `linux` 分区的系统镜像；不要绕过门禁直接执行 `fastboot flash linux`。
- `ArchLinux-aarch64-elish-gnome-rootfs.tar.zst`：rootfs 归档，**不能**当分区镜像刷写。
- `kernel/linux-headers-*.tar.zst`：内核头文件源码归档，不是 pacman 包。
- `elish-patchset` 与 `config-7.3.8`：补丁集和最终配置，用于审计与复现。

</details>

> [!NOTE]
> 本地流程不发布 Release。`scripts/build-release.sh` 默认会发布，只需构建时加 `--no-publish`。默认内核基线 `elish-7.3.8` 的 GitHub Release 源码归档尚未上传（D-022）：干净环境构建前需先发布该 Release 资产，或在本地预置 `.build/dl/linux-elish-7.3.8.tar.gz`。

## 架构与源码索引

```text
boot_b       mainline U-Boot v2026.10
   │ EFI loader
   ▼
esp          4K-sector FAT32，挂载 /boot，systemd-boot
   │ vmlinuz-linux-elish + initramfs + 面板/指纹 DTB
   ▼
mkinitcpio   elish-firmware → elish-f2fs-resize → block → filesystems
   │ fsck 门禁 → resize.f2fs → switch_root
   ▼
linux        F2FS → systemd → GDM（Wayland）→ GNOME 51.2 自动登录
```

| 路径                         | 内容                                                                     |
| ---------------------------- | ------------------------------------------------------------------------ |
| `configs/kernel/`            | 内核基线配置、`0001`–`0037` 补丁、配置片段与质量门禁                     |
| `configs/uboot/elish.config` | U-Boot 配置增量                                                          |
| `configs/rootfs/`            | 软件包清单与 rootfs overlay，系统配置的唯一事实来源                      |
| `packages/local/`            | 内核、设备库、桌面控制应用及本地补丁包                                   |
| `scripts/`                   | 构建、校验、打包、发布与安全刷写脚本                                     |
| `output/YYYYMMDD/`           | 带 `MANIFEST` 与校验和的交付产物；不参与版本跟踪的构建缓存位于 `.build/` |

## 文档导航

| 主题                                | 文档                                                       |
| ----------------------------------- | ---------------------------------------------------------- |
| 本地构建与 GitHub Actions           | [docs/rebuild.md](docs/rebuild.md)                         |
| 构建性能与资源占用                  | [docs/build-performance.md](docs/build-performance.md)     |
| 刷机、内核升级与切回 Android        | [docs/flash-guide.md](docs/flash-guide.md)                 |
| GPT 分区布局与文件系统              | [docs/partitioning.md](docs/partitioning.md)               |
| 设备端内核更新与回滚                | [docs/kernel-update.md](docs/kernel-update.md)             |
| `[elish]` 签名软件源与 `update.sh`  | [docs/pacman-repo.md](docs/pacman-repo.md)                 |
| GNOME 桌面配置与首次启动            | [docs/gnome-desktop.md](docs/gnome-desktop.md)             |
| 原厂调色、CABC 与 60/120 Hz         | [docs/display-color.md](docs/display-color.md)             |
| HDR10/PQ 与色彩模式                 | [docs/hdr.md](docs/hdr.md)                                 |
| 相机、自动对焦与桥接层              | [docs/camera-bringup.md](docs/camera-bringup.md)           |
| SC8551 快充、限充与旁路供电         | [docs/power-charging.md](docs/power-charging.md)           |
| 扬声器/麦克风驱动、UCM 与保护压缩器 | [docs/audio.md](docs/audio.md)                             |
| FPC / Goodix 指纹                   | [docs/fingerprint.md](docs/fingerprint.md)                 |
| Airoha AG3335 GPS 与 GeoClue        | [docs/gps.md](docs/gps.md)                                 |
| 可选 `mesa-turnip-git`              | [docs/gpu-turnip.md](docs/gpu-turnip.md)                   |
| Wi-Fi / 蓝牙稳定 MAC                | [docs/network-mac.md](docs/network-mac.md)                 |
| tmpfs 日志与存储保护                | [docs/log2ram.md](docs/log2ram.md)                         |
| 实机验收记录                        | [docs/device-verification.md](docs/device-verification.md) |
| 架构决策与设计依据                  | [docs/decisions.md](docs/decisions.md)                     |
| 已知问题与缺陷台账                  | [bug.md](bug.md)                                           |

## 开源协议

本项目采用 **GNU General Public License v2.0（GPL-2.0）**。你可以在遵守协议条款的前提下使用、修改和分发本项目。

完整协议见 [LICENSE](LICENSE)。
