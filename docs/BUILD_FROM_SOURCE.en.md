# Build From Source Guide (Kernel / Ubuntu RootFS / Android App)

> 🌐 [简体中文](BUILD_FROM_SOURCE.md) | **English**

This guide targets developers who want to **compile the mainline kernel, rebuild the Ubuntu 24.04 KDE RootFS image, or modify system scripts/overlays** from scratch.

> If you only need to deploy prebuilt images, read [deploy/README.en.md](../deploy/README.en.md) and [deploy/00_repartition_guide.en.md](../deploy/00_repartition_guide.en.md) first.

---

## 1. Host Build Requirements

Recommended host: **WSL2 (Ubuntu 24.04 x86_64)** or native **Ubuntu 24.04 x86_64 / ARM64**:

```bash
sudo apt-get update
sudo apt-get install -y \
  alsa-utils bc bison build-essential cpio flex git kmod libarchive-tools \
  libelf-dev libssl-dev gcc-aarch64-linux-gnu g++-aarch64-linux-gnu \
  qemu-user-static binfmt-support debootstrap rsync zstd xz-utils \
  e2fsprogs dosfstools parted android-sdk-libsparse-utils \
  python3 curl wget
```

> Note: On x86_64 hosts, the RootFS build runs ARM64 binaries inside `chroot` via `qemu-aarch64-static` + `binfmt_misc`. On WSL2, if ARM64 `chroot` fails, run `sudo systemctl restart systemd-binfmt` and verify `/usr/bin/qemu-aarch64-static` exists.

---

## 2. Build Pipeline Overview

```text
1. Upstream Kernel (Osilvfe/linux:caihong-v7.4)
   + Repo & community patches (msm_gem / DPU RPM / continuous DSI clock / DSC 1.2 & mode-switch fix / 144Hz / PM8550 torch / dynamic Pogo)
   --> [build_kernel_snapd.sh] --> deploy/boot/caihong-boot-linux.img + modules-current + caihong-kernel-modules.tar.zst

2. Official Ubuntu Base ARM64 (24.04.5, auto-fetched if absent)
   + Upstream platform repo (Osilvfe/caihong-linux-rootfs: firmware / SSC / NPU / Debian ADBD / UCM2 / PPD patch)
   + Stage 1 kernel modules (modules-current or caihong-kernel-modules.tar.zst — no arch.raw.img needed)
   + Repo tools & overlays (PR#12 qbootctl / caihong-im-auto / caihong-slot / deploy/packages/*)
   --> [build_ubuntu24_kde_clean.sh] --> /var/cache/ubuntu_kde_build (RootFS) + caihong-ubuntu24-rootfs.ext4.sparse.img

3. Fast iteration after editing only the kernel or overlays (skips apt install):
   --> [verify_and_sync_kernel.sh] syncs new modules into /var/cache/ubuntu_kde_build
   --> [fast_pack_and_verify.sh]   repacks & verifies sparse image
   --> [verify_ubuntu_kde_rootfs.sh] runs full RootFS health checks

4. Cloud builds (optional, recommended) via GitHub Actions:
   --> .github/workflows/ci-verify.yml     (syntax checks, unit tests & CaihongSwitcher.apk)
   --> .github/workflows/build-kernel.yml  (native ARM64 caihong-v7.4 boot_b + modules archive)
   --> .github/workflows/build-rootfs.yml  (native ARM64 Ubuntu 24.04 KDE RootFS build & verify)
```

---

## 3. Stage 1: Fetch Upstream Platform & Kernel Sources

Run from the repository root (WSL / Linux):

```bash
# 1) Clone upstream Caihong platform assets, firmware & verifier
git clone --depth=1 https://github.com/Osilvfe/caihong-linux-rootfs.git

# 2) Clone mainline 7.4 kernel (caihong-v7.4) & mkbootimg into /var/cache/caihong_kernel_build
bash scripts/clone_and_inspect_kernel.sh
```

> Large build caches default to `/var/cache/` to keep the repository clean. The build pipeline no longer depends on the 2 GB `arch.raw.img` reference image, and `ubuntu-base-24.04.5-base-arm64.tar.gz` is downloaded automatically if missing (pass `UBUNTU_MIRROR=http://mirrors.aliyun.com/ubuntu-ports` if desired).

---

## 4. Stage 2: Build Mainline Kernel & `boot.img`

```bash
bash scripts/build_kernel_snapd.sh
```

The script auto-detects native `aarch64` vs `x86_64` cross-compilation and performs:
1. Verifies `caihong-linux-rootfs/firmware/SHA256SUMS`.
2. Idempotently applies vetted kernel patches:
   - `scripts/patches/0001-drm-msm-gem-lock-before-put-iova-spaces.patch` (ROCKNIX / `Unnho`): fixes `msm_gem_close` / `msm_gem_vma_put` race preventing `kwin_wayland` Oops.
   - `scripts/patches/0002-drm-msm-dpu-enable-commit-rpm-guard.patch` (`buiduytan96`): propagates DPU `enable_commit` RPM errors and guards vblank/counter register access.
   - `scripts/patches/0003-panel-nt36532-continuous-clock.patch` (`ABC9118`): removes `MIPI_DSI_CLOCK_NON_CONTINUOUS` to prevent high-refresh short-vblank scanline drops.
   - `scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch`: aligns `dsi_populate_dsc_params()` to `DRM_DSC_1_2_444` + VESA DSC 1.2 `first_line_bpg_offset=13` for DSC 1.2 panels, restores OEM `0x91`/`0x92` registers in `panel-novatek-nt36532.c`, and drops the erroneous `msleep(64)` in `nt36532_mode_switch()` (upstreamed as [Osilvfe/linux#11](https://github.com/Osilvfe/linux/pull/11)).
   - `scripts/patches/leds-qcom-flash-pm8550-torch-ires.patch`: fixes PM8550 4CH (`v0p1`) Torch step to `12.5 mA/step` (eliminates `0x49` hardware fault).
   - `scripts/patches/oneplus-pogo-dynamic-input.patch`: separates persistent `OnePlus Pogo Tablet Mode Switch` (`SW_TABLET_MODE`) and dynamically registers keyboard/touchpad only when physically attached.
   - `scripts/patch_nt36532_144hz.py`: adds OEM 144 Hz mode and clock-match seamless switch check on CSOT NT36532.
3. Configures `caihong_defconfig` + `CONFIG_SQUASHFS` (`XZ/LZ4/LZO/XATTR`) and builds `Image`, modules, and `sm8650-oneplus-caihong.dtb`.
4. Installs modules to `/var/cache/caihong_kernel_build/modules-current` and packs `caihong-kernel-modules.tar.zst` (with `--owner=0 --group=0 --numeric-owner`), builds Android Boot v2 image with `mkbootimg`, verifies via `verify-caihong-release.py`, and writes `deploy/boot/caihong-boot-linux.img`.

> To re-verify and sync only updated kernel modules into the RootFS cache: `sudo bash scripts/verify_and_sync_kernel.sh`.

---

## 5. Stage 3: Build Ubuntu 24.04 KDE RootFS Image

```bash
# 1) Full RootFS build (optionally pass UBUNTU_MIRROR=...)
sudo ADB_PUBKEY=/mnt/c/Users/<YourUser>/.android/adbkey.pub \
     bash scripts/build_ubuntu24_kde_clean.sh

# 2) Full health verification (ldd, SSC/NPU/ADBD, PPD qcom_cpufreq, caihong-im-auto, LF, sparse metadata)
sudo bash scripts/verify_ubuntu_kde_rootfs.sh
```

> For incremental overlay/kernel updates without re-running `apt-get install`: run `sudo bash scripts/verify_and_sync_kernel.sh` (if kernel changed) followed by `sudo bash scripts/fast_pack_and_verify.sh`.

Key steps inside `build_ubuntu24_kde_clean.sh`:
- **Base & Desktop**: Extracts `ubuntu-base-24.04.5-base-arm64.tar.gz`, installs KDE Plasma 5.27 Wayland (`kwin-wayland`, `sddm`, `maliit-keyboard`, `fcitx5`, `fcitx5-chinese-addons`, `pipewire`, `network-manager`, `bluez`).
- **Qualcomm / Caihong Platform Services**: Installs `/var/lib/caihong-ssc`, Iris VA-API (`qcom_drv_video.so`), `power-profiles-daemon` with `qcom_cpufreq` (`install_caihong_ubuntu_tools.sh`), FIFO-wrapped BlueZ 5.72 `btmgmt` (`patch_hardware_mac_btmgmt.py`), `80-caihong-android-udisks.rules` (hides Android partitions without setting `SYSTEMD_READY=0`), `caihong-wifi-regdom`, and sleep/power-key defaults.
- **Display, IME & Hardware Overlays**: Configures `/etc/environment.d/90-caihong-display.conf` (`KWIN_DRM_PREFER_COLOR_DEPTH=24`, `FD_MESA_DEBUG=noubwc`, `WEBKIT_DISABLE_DMABUF_RENDERER=1`, `QT_QPA_PLATFORM=wayland;xcb`) and `kwinrc` (`AllowTearing=false`), installs `/usr/local/bin/caihong-im-auto` (filters Bluetooth stylus pseudo-keyboards and includes the KWin 30s stall-breaker), and overlays `caihong-flashlight` + prebuilt `libcamera` / `VA-API` / `caihong-flashlight-gui`.
- **Sparse Ext4 Metadata Hardening**: Runs `scripts/fix_sparse_zero_metadata.py` so every ext4 metadata block (superblock, GDT, bitmaps, inode tables, journal) is written as explicit `CHUNK_RAW`.

---

## 6. Stage 4: Optional Helper Tools

### 1. Android Switcher APK (`android_switcher/`)
See [android_switcher/README.en.md](../android_switcher/README.en.md).

### 2. Qt6 Flashlight GUI (`scripts/caihong_flashlight_gui/`)
Compile natively on the tablet or inside an ARM64 chroot with `qt6-base-dev`:

```bash
g++ -O2 -std=c++17 -fPIC scripts/caihong_flashlight_gui/main.cpp \
  $(pkg-config --cflags --libs Qt6Widgets) -o deploy/packages/caihong-flashlight-gui
```

---

## 7. Patch Inventory (`scripts/patches/`)

| Patch | Target | Purpose |
| :--- | :--- | :--- |
| `0001-drm-msm-gem-lock-before-put-iova-spaces.patch` | Kernel `drivers/gpu/drm/msm/msm_gem*.c` | (ROCKNIX / `Unnho`) Fix `put_iova_spaces` locking race & VMA snapshot to stop `kwin_wayland` Oops |
| `0002-drm-msm-dpu-enable-commit-rpm-guard.patch` | Kernel `drivers/gpu/drm/msm/disp/dpu1/*` | (`buiduytan96`) Propagate `enable_commit` RPM failure and guard vblank/counter register reads |
| `0003-panel-nt36532-continuous-clock.patch` | Kernel `panel-novatek-nt36532.c` | (`ABC9118`) Continuous DSI clock lane for 120/144 Hz short vblank stability |
| `0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch` | Kernel `dsi_host.c`, `panel-novatek-nt36532.c` | Align SM8650 DPU & NT36532E DSC 1.2 RC/QP params + `0x91`/`0x92` (fixes text/scroll artifacts), drop bogus `msleep(64)` (fixes `vblank timeout`) |
| `leds-qcom-flash-pm8550-torch-ires.patch` | Kernel `drivers/leds/flash/leds-qcom-flash.c` | Use `12.5 mA/step` for PM8550 4CH `v0p1` Torch mode to eliminate `0x49` fault |
| `oneplus-pogo-dynamic-input.patch` | Kernel `drivers/input/keyboard/oneplus_pogo.c` | Separate `SW_TABLET_MODE` switch; create keyboard/touchpad only when physically docked |
| `caihong-flashlight-sysfs-first.patch` | `caihong-linux-rootfs` `caihong-flashlight` | Prefer `yellow:flash-0` sysfs control, skip open-circuit `white:flash` and avoid V4L2 hangs |
| `libcamera-bps-striping-filter.patch` | `libcamera` (`simple.cpp`) | Filter resolutions requiring missing SM8650 `bps-striping-*.bin` firmware |
