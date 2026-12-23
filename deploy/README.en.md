# OnePlus Pad Pro (caihong) Dual-Boot Deployment Directory

> 🌐 [简体中文](README.md) | **English**

This directory holds the flashing scripts, partitioning guide, and lightweight helper binaries required to deploy **Stock Android (ColorOS, Slot A) + Ubuntu 24.04 LTS ARM64 KDE Plasma Wayland (Slot B)** dual boot on the OnePlus Pad Pro (Snapdragon 8 Gen 3 / `OPD2404` / codename `caihong`).

---

## Files and Subdirectories

### Included in Repository (Ready to Use)

| Path | Description |
| :--- | :--- |
| [00_repartition_guide.en.md](00_repartition_guide.en.md) | Step-by-step guide to non-destructively shrink UFS `userdata` and create the `linux` partition |
| [02_flash_ubuntu_dualboot.bat](02_flash_ubuntu_dualboot.bat) | Windows Fastboot one-click flash script (erases `dtbo_b`, flashes `boot_b` and `linux`, activates Slot B) |
| [switch_to_android.bat](switch_to_android.bat) | Fastboot helper to switch active slot back to Slot A (Android) and reboot |
| [switch_to_ubuntu.bat](switch_to_ubuntu.bat) | Fastboot helper to switch active slot back to Slot B (Ubuntu) and reboot |
| [CaihongSwitcher.apk](CaihongSwitcher.apk) | Android dual-boot switcher app (requires Root) for one-tap reboot into Ubuntu |
| [vbmeta_disabled_b.img](vbmeta_disabled_b.img) | `vbmeta_b` image with Slot B AVB disabled (flags=`0x3`); flash only if AVB blocks Slot B boot |
| `tools/qbootctl` | Prebuilt ARM64 UFS A/B slot control CLI utility |
| `packages/` | Prebuilt Ubuntu 24.04 packages (`libcamera` camera ISP, Qualcomm Iris `VA-API` driver, `caihong-flashlight-gui`) |

### Large Images (Download Directly from GitHub Releases — No Compilation Required)

Before running [02_flash_ubuntu_dualboot.bat](02_flash_ubuntu_dualboot.bat), download these prebuilt images from **[GitHub Releases](https://github.com/SuJiuOvO/OnePlus-Pad-Pro-DualBoot/releases)** (or build them via [../docs/BUILD_FROM_SOURCE.en.md](../docs/BUILD_FROM_SOURCE.en.md)) and place them in the paths below:

* **`boot/caihong-boot-linux.img`**: Mainline Linux 7.4 (`caihong-v7.4`) kernel + native DTB Android boot image (built via `scripts/build_kernel_snapd.sh` or GitHub Actions `build-kernel.yml`; flashed to `boot_b`).
* **`rootfs/caihong-ubuntu24-rootfs.ext4.sparse.img.tar.zst`** (or already extracted `.ext4.sparse.img`): Android Sparse Ubuntu 24.04 KDE RootFS image (built via `scripts/build_ubuntu24_kde_clean.sh` or GitHub Actions `build-rootfs.yml`; flashed to the `linux` partition. Place the `.tar.zst` directly into `deploy/rootfs/` and `02_flash_ubuntu_dualboot.bat` will extract it automatically using built-in Windows `tar`; raw `.zst` and split `.part-*` archives are also supported).

---

## Mandatory Stock Partition Backup Before Flashing

Before modifying any partitions or slots, dump critical stock partitions from an **Android Root Shell or Recovery** to your PC for safe rollback:

```sh
adb shell "su -c 'dd if=/dev/block/by-name/boot_b of=/sdcard/stock_boot_b.img'"
adb shell "su -c 'dd if=/dev/block/by-name/dtbo_b of=/sdcard/stock_dtbo_b.img'"
adb shell "su -c 'dd if=/dev/block/by-name/vbmeta_a of=/sdcard/stock_vbmeta_a.img'"
adb shell "su -c 'dd if=/dev/block/by-name/vbmeta_b of=/sdcard/stock_vbmeta_b.img'"
adb pull /sdcard/stock_boot_b.img deploy/
adb pull /sdcard/stock_dtbo_b.img deploy/
adb pull /sdcard/stock_vbmeta_a.img deploy/
adb pull /sdcard/stock_vbmeta_b.img deploy/
```

---

## Default Ubuntu System Credentials & Configuration

* **Default user**: `ubuntu` (password: `ubuntu`, passwordless `sudo`)
* **Root user**: `root` (password: `root`)
* **Hostname**: `OnePlus-Pad-Pro`
* **Desktop environment**: KDE Plasma 5.27 Wayland (200% HiDPI scaling by default)
* **Debug channels**: SSH (port `22`) and USB ADB (`caihong-adbd`) enabled on boot (supports pre-installing your PC's ADB public key for automatic authorization)
