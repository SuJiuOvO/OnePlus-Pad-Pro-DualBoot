# OnePlus Pad Pro (caihong) Dual Boot

> 🌐 [简体中文](README.md) | **English**
>
> Bare-metal dual-boot engineering suite for **OnePlus Pad Pro** (`OPD2404`, codename `caihong`, Qualcomm Snapdragon 8 Gen 3 / SM8650): **Stock ColorOS Android (Slot A)** + **Mainline Linux 7.4 (`caihong-v7.4`) Ubuntu 24.04 LTS ARM64 KDE Plasma Wayland (Slot B)**.

This repository lets OnePlus Pad Pro run **stock ColorOS Android and full desktop Ubuntu 24.04 LTS side-by-side natively on bare metal** without VMs or modifying Android system partitions, while shipping kernel and userspace fixes for real hardware issues (PM8550 rear flashlight `0x49` fault, SM8650/NT36532E DSC 1.2 rate-control mismatch causing high-contrast text/scroll artifacts, mode-switch `vblank timeout`, and Pogo/stylus fake HID keyboards breaking the touch virtual keyboard and IME switching).

---

## ⚠️ Supported Hardware & Risk Notice

- **Device**: OnePlus Pad Pro (`OPD2404`, SM8650, `caihong`) only. **Do not flash onto other tablets or phones.**
- **Prerequisites**: Unlocked Bootloader and Root access on Android (Magisk / KernelSU / APatch).
- **Risk Warning**: Shrinking UFS `userdata` via `parted` and flashing `boot_b` / `dtbo_b` carries data-loss risk. **Back up personal data and stock partition images before proceeding.**

---

## 1. How Dual Boot Works (Architecture)

Qualcomm SM8650 devices natively support **A/B boot slots**. This suite isolates both operating systems across the two slots without sharing kernels or root partitions:

```mermaid
flowchart LR
    UFS["Internal UFS 4.0 (/dev/block/sda)"] --> SlotA["Slot A (boot_a + dtbo_a)"]
    UFS --> SlotB["Slot B (boot_b, dtbo_b erased)"]
    SlotA --> UserData["userdata partition -> ColorOS Android"]
    SlotB --> LinuxPart["PARTLABEL=linux -> Ubuntu 24.04 KDE"]

    UserData -- "CaihongSwitcher.apk (qbootctl)" --> SwitchB["Activate Slot B & Reboot"]
    LinuxPart -- "sudo caihong-slot android --reboot / Desktop icon" --> SwitchA["Activate Slot A & Reboot"]
    Fastboot["PC Fastboot (switch_to_*.bat)"] --> SlotA
    Fastboot --> SlotB
```

- **Slot A (Android)**: Keeps stock `boot_a`, `dtbo_a`, `super`, and the resized `userdata` untouched; ColorOS boots normally.
- **Slot B (Ubuntu)**: Flashes the mainline Linux 7.4 (`caihong-v7.4`) kernel with `sm8650-oneplus-caihong.dtb` into `boot_b`, erases `dtbo_b` so Android DTBO does not override the mainline DTB, and boots `root=PARTLABEL=linux` directly into KDE Plasma Wayland.

---

## 2. Hardware Support & Included Fixes

| Subsystem | Status & Technical Details | Implementation |
| :--- | :--- | :--- |
| **Display & High Refresh** | 3000×2120 panel supporting 30/48/50/60/90/120/144 Hz (default 120 Hz); aligns SM8650 DPU and NT36532E **DSC 1.2 RC parameters** (`DRM_DSC_1_2_444`, `first_line_bpg_offset=13`, OEM `0x91`/`0x92` registers) to eliminate high-contrast text/scroll artifacts; drops erroneous `msleep(64)` fixing mode-switch `vblank timeout`; uses continuous DSI clock + ROCKNIX `msm_gem` lock fix + DPU RPM guard | [0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch](scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch), [patch_nt36532_144hz.py](scripts/patch_nt36532_144hz.py), [scripts/patches/](scripts/patches) |
| **Touch, Stylus & Power** | Novatek NT36532E touchscreen + official stylus (**120 / 60 / 30 Hz** supported, matching ColorOS & TDDI `0xB2=0x91, 0xB3=0x40` hardware timing); upstream `caihong-ssc` auto-brightness, `power-profiles-daemon` (`qcom_cpufreq`), `caihong-perf-tune`, zstd zram, and power-button sleep policy | [install_caihong_ubuntu_tools.sh](scripts/install_caihong_ubuntu_tools.sh), [build_ubuntu24_kde_clean.sh](scripts/build_ubuntu24_kde_clean.sh) |
| **IME & Virtual Keyboard** | Kernel registers Pogo keyboard/touchpad only when physically attached; `caihong-im-auto` monitors real QWERTY hardware keyboards (filtering out Bluetooth stylus fake HID keyboards like `OnePlus Pencil Pro Keyboard`), auto-switches between **Maliit OSK** and **Fcitx5 Wayland Pinyin**, and integrates `buiduytan96`'s KWin `waitForFinished` 30s stall-breaker | [oneplus-pogo-dynamic-input.patch](scripts/patches/oneplus-pogo-dynamic-input.patch), [caihong-im-auto](scripts/rootfs_overlay/usr/local/bin/caihong-im-auto) |
| **Rear Flashlight** | Fixes PM8550 4CH Torch current step to `12.5 mA/step` (eliminating `0x49` fault); sysfs-first control script (`yellow:flash-0`) plus Qt6 brightness GUI | [leds-qcom-flash-pm8550-torch-ires.patch](scripts/patches/leds-qcom-flash-pm8550-torch-ires.patch), [caihong-flashlight](scripts/rootfs_overlay/usr/local/sbin/caihong-flashlight), [main.cpp](scripts/caihong_flashlight_gui/main.cpp) |
| **Camera & Video Accel** | Front/rear cameras via `libcamera 0.7.2` + `qcam`, Qualcomm Iris VA-API hardware decode, and BPS striping firmware filter | [libcamera-bps-striping-filter.patch](scripts/patches/libcamera-bps-striping-filter.patch), [deploy/packages/](deploy/packages) |
| **Wi-Fi / BT / ADB** | Upstream `v7.4` WCN7850 5 GHz fix + UFS 3.1 `OCS=4` fix, BlueZ `btmgmt` FIFO wrapper for systemd, NVRAM factory MAC, boot-time USB ADB and SSH | [patch_hardware_mac_btmgmt.py](scripts/patch_hardware_mac_btmgmt.py) |
| **Hardened Slot Switching** | Android Jetpack Compose switcher and Linux CLI share **`linux-msm/qbootctl` PR #8–#12** (SM8550/SM8650 Type GUID fix, multi-LUN UEFI GPT CRC validation, backup-first atomic commits); Linux `caihong-slot` adds a `PARTLABEL=userdata` safety guard | [android_switcher/](android_switcher/README.en.md), [caihong-slot](scripts/rootfs_overlay/usr/local/sbin/caihong-slot), [deploy/](deploy/README.en.md) |

---

## 3. Repository Layout

```text
├── .github/workflows/                 # GitHub Actions CI & native ARM64 cloud builds (APK / Kernel / RootFS)
├── CHANGELOG.md / CHANGELOG.en.md     # Chronological engineering log & real-device verification records
├── NOTICE                             # Third-party open-source attributions & community patch credits
├── README.md / README.en.md           # Project overview, deployment guide, and FAQ (ZH / EN)
├── docs/
│   ├── BUILD_FROM_SOURCE.md (.en.md)  # Developer guide: building kernel, Ubuntu RootFS, and APK from source
│   └── UPSTREAM_DOWNSTREAM_NOTES.md (.en.md) # Upstream PR tracker & downstream community engineering notes
├── android_switcher/                  # Android slot switcher app (Kotlin Compose + JNI qbootctl)
│   ├── README.md / README.en.md       # Architecture & build instructions
│   ├── build_qbootctl.ps1             # Compiles libqbootctl.so with Android NDK
│   └── app/src/main/cpp/              # Hardened qbootctl C sources (PR #8-#12 SM8550/SM8650 GPT fixes)
├── deploy/                            # Flashing scripts, partitioning guide, and lightweight helper binaries
│   ├── README.md / README.en.md       # Deployment inventory, image placement, and default credentials
│   ├── 00_repartition_guide.md (.en.md) # Step-by-step guide to shrink userdata and create PARTLABEL=linux
│   ├── 02_flash_ubuntu_dualboot.bat   # Windows Fastboot one-click flasher for Slot B Ubuntu
│   ├── switch_to_android.bat          # Fastboot switch back to Slot A (Android)
│   ├── switch_to_ubuntu.bat           # Fastboot switch back to Slot B (Ubuntu)
│   ├── CaihongSwitcher.apk            # Prebuilt Android slot switcher APK
│   ├── vbmeta_disabled_b.img          # Slot B AVB-disabled vbmeta image (flags=0x3)
│   ├── tools/qbootctl                 # Prebuilt ARM64 Linux qbootctl binary (with PR #8-#12)
│   └── packages/                      # Prebuilt libcamera, Iris VA-API, and Qt6 flashlight GUI
└── scripts/                           # Kernel, RootFS build, hardening, and verification scripts
    ├── clone_and_inspect_kernel.sh    # Fetches upstream Osilvfe/linux (caihong-v7.4) & mkbootimg
    ├── build_kernel_snapd.sh          # Patches & builds kernel, modules tarball, and Android boot v2 image
    ├── verify_and_sync_kernel.sh      # Verifies built boot image and syncs modules into RootFS cache
    ├── install_caihong_ubuntu_tools.sh # Builds/installs qbootctl, nvram-mac, npu-info & qcom_cpufreq PPD
    ├── build_ubuntu24_kde_clean.sh    # Builds Ubuntu 24.04 KDE RootFS directly from official Base + upstream
    ├── fast_pack_and_verify.sh        # Incrementally syncs overlays and repacks/verifies sparse RootFS
    ├── verify_ubuntu_kde_rootfs.sh    # Full RootFS health audit (ldd, SSC/NPU/ADBD, PPD, IM, LF, sparse)
    ├── fix_sparse_zero_metadata.py    # Converts ext4 metadata FILL(0)/DONT_CARE chunks to CHUNK_RAW
    ├── patch_nt36532_144hz.py         # Enables OEM 144 Hz timing & seamless clock-match check on NT36532
    ├── patch_hardware_mac_btmgmt.py   # Wraps BlueZ 5.72 btmgmt stdin with FIFO to avoid systemd hangs
    ├── caihong_flashlight_gui/        # Qt6 flashlight brightness GUI source (main.cpp)
    ├── rootfs_overlay/                # Custom RootFS overlay binaries (flashlight / im-auto / slot guard)
    ├── tests/                         # Python unit tests (test_caihong_im_auto.py, test_fix_sparse_zero_metadata.py)
    └── patches/                       # Kernel & userspace patches (DRM/DPU/DSC 1.2/144Hz/torch/Pogo/libcamera)
```

> Note: Large flashable images exceed GitHub's 100 MB Git file limit and are distributed directly via **[GitHub Releases](https://github.com/SuJiuOvO/OnePlus-Pad-Pro-DualBoot/releases)** (ready to flash, no compilation required), or can be built from scratch via [docs/BUILD_FROM_SOURCE.en.md](docs/BUILD_FROM_SOURCE.en.md).

---

## 4. Quick Start (Deployment Workflow)

### Step 1: Prepare Images & Back Up Stock Partitions

1. Install Android Platform Tools (`adb` / `fastboot`) and Qualcomm/OnePlus Fastboot drivers on your PC.
2. Back up stock partitions (at least `boot_b`, `dtbo_b`, `vbmeta_a`, `vbmeta_b`); see [deploy/README.en.md](deploy/README.en.md).
3. Download the prebuilt release images from **[GitHub Releases](https://github.com/SuJiuOvO/OnePlus-Pad-Pro-DualBoot/releases)** and place them under `deploy/` (no compilation required; see [docs/BUILD_FROM_SOURCE.en.md](docs/BUILD_FROM_SOURCE.en.md) if building yourself):
   - `deploy/boot/caihong-boot-linux.img`
   - `deploy/rootfs/caihong-ubuntu24-rootfs.ext4.sparse.img.tar.zst` (or an already extracted `.ext4.sparse.img`; `02_flash_ubuntu_dualboot.bat` auto-extracts `.tar.zst` via built-in Windows `tar`)

### Step 2: Create the `linux` Partition on UFS

Follow [deploy/00_repartition_guide.en.md](deploy/00_repartition_guide.en.md) to shrink `userdata` on `/dev/block/sda` via `parted` (e.g., freeing 64 GB) and create an `ext4` partition named **`linux`**.

### Step 3: Flash Slot B via Fastboot and Boot Ubuntu

Boot into Fastboot (`adb reboot bootloader`) and run on Windows:

```bat
cd deploy
02_flash_ubuntu_dualboot.bat
```

The script automatically:
1. Erases `dtbo_b`
2. Flashes `deploy/boot/caihong-boot-linux.img` to `boot_b`
3. Flashes `deploy/rootfs/caihong-ubuntu24-rootfs.ext4.sparse.img` to `linux`
4. Switches active slot to Slot B and reboots into Ubuntu 24.04 KDE

> Default credentials: user `ubuntu` / password `ubuntu` (passwordless `sudo`), `root` / `root`, hostname `OnePlus-Pad-Pro`. The root filesystem automatically expands to fill the `linux` partition on first boot.

### Step 4: Install the Android Switcher App

Once back in ColorOS, install the switcher APK and grant Root access:

```bat
adb install deploy\CaihongSwitcher.apk
```

Day-to-day switching loop:
- **Android → Ubuntu**: Open **CaihongSwitcher** → switch to **Slot B** and reboot.
- **Ubuntu → Android**: Tap the **"切换到 Android"** desktop shortcut, or run `sudo caihong-slot android --reboot`.
- **PC recovery / manual switch**: Enter Fastboot and run `deploy/switch_to_android.bat` or `deploy/switch_to_ubuntu.bat`.

---

## 5. FAQ & Troubleshooting

<details>
<summary><b>1. Stuck at boot, black screen, or AVB error — how to recover Android?</b></summary>

Hold Power + Volume Down to force Fastboot mode, then run:
```bat
fastboot --set-active=a
fastboot reboot
```
Or run `deploy\switch_to_android.bat` to return safely to stock ColorOS. If Slot B fails AVB verification, flash `deploy\vbmeta_disabled_b.img`:
```bat
fastboot --disable-verity --disable-verification flash vbmeta_b deploy\vbmeta_disabled_b.img
```
</details>

<details>
<summary><b>2. Why not flash a plain <code>img2simg</code> sparse image directly to <code>linux</code>?</b></summary>

Without an explicit `fastboot erase linux`, Qualcomm/OnePlus bootloaders may skip `CHUNK_TYPE_FILL(0)` and `DONT_CARE` sparse chunks, leaving stale bytes inside ext4 metadata blocks and causing `emergency_ro` read-only mounts. Our build pipeline runs [fix_sparse_zero_metadata.py](scripts/fix_sparse_zero_metadata.py) to rewrite all superblock / GDT / bitmap / inode table / journal chunks as explicit `CHUNK_RAW`.
</details>

<details>
<summary><b>3. Flashlight, IME/OSK, display artifacts, or stylus issues after booting Ubuntu?</b></summary>

- **Rear Flashlight**: Ensure the booted kernel includes `scripts/patches/leds-qcom-flash-pm8550-torch-ires.patch` and `/usr/local/sbin/caihong-flashlight` uses the sysfs-first implementation.
- **Virtual Keyboard / Pinyin IME**: Verify `systemctl --user status caihong-im-auto.service` is `active (running)`. It relies on [oneplus-pogo-dynamic-input.patch](scripts/patches/oneplus-pogo-dynamic-input.patch) to hide detached Pogo input nodes and filters out Bluetooth stylus pseudo-keyboards (`OnePlus Pencil Pro Keyboard`) so KDE `maliit-keyboard` stays active until a real hardware keyboard is connected.
- **Text Corruption / Scroll Flicker**: Verify the booted kernel includes [0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch](scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch) (fixes the SM8650/NT36532E DSC 1.2 RC mismatch and missing `0x91`/`0x92` registers), and check `/etc/environment.d/90-caihong-display.conf` (`KWIN_DRM_PREFER_COLOR_DEPTH=24`, `FD_MESA_DEBUG=noubwc`, `WEBKIT_DISABLE_DMABUF_RENDERER=1`, `QT_QPA_PLATFORM=wayland;xcb`) plus `AllowTearing=false` in `kwinrc`.
- **Official Stylus Unresponsive at 144 Hz / 90 Hz**: This is an NT36532E TDDI hardware timing constraint — only **`120 Hz / 60 Hz / 30 Hz`** (DDIC `0xB2=0x91, 0xB3=0x40`, the 120 Hz base-clock family) carry stylus uplink timing; `144 Hz` (`0x00/0x00`) and `90 / 50 / 48 Hz` (`0x00/0x80`) do not (stock ColorOS likewise drops to 120/60 Hz for stylus input). Keep the default **120 Hz** (or switch to 60/30 Hz) when using the stylus.
</details>

---

## 6. Acknowledgements & Upstream Projects

- Mainline kernel & hardware bring-up baseline: [Osilvfe/caihong-linux-rootfs](https://github.com/Osilvfe/caihong-linux-rootfs) and `Osilvfe/linux` (`caihong-v7.4`)
- UFS A/B slot control & SM8550/SM8650 UEFI GPT safety fixes: [linux-msm/qbootctl](https://github.com/linux-msm/qbootctl) & Jure Rebernik (PR #8–#12)
- Community stability & hardware references: `Unnho/linux` (ROCKNIX `msm_gem`), `buiduytan96` (`dpu` RPM guard & KWin `waitForFinished` stall-breaker), `ABC9118` (continuous DSI clock), `onlymykazari` (single-system slot guard); see [NOTICE](NOTICE) for complete attributions.
