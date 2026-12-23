# OnePlus Pad Pro (caihong) Non-Destructive Repartition Guide

> 🌐 [简体中文](00_repartition_guide.md) | **English**

This guide explains how to carve out a dedicated `linux` partition on the internal UFS flash of a bootloader-unlocked, rooted OnePlus Pad Pro so **Stock Android (ColorOS)** and **Ubuntu 24.04 ARM64** coexist independently.

---

## 1. How Partitioning & Slot Isolation Work

1. **A/B Slot Isolation**:
   * **Slot A**: Keeps the stock Android boot chain (`boot_a`, `init_boot_a`, `dtbo_a`).
   * **Slot B**: Holds the Ubuntu 24.04 mainline kernel (`boot_b`) with `dtbo_b` erased.
2. **Storage Layout**:
   * The primary UFS LUN on OnePlus Pad Pro is `/dev/block/sda`, ending with the `userdata` (Android user storage) partition.
   * Using `parted`, we shrink `userdata` (for example, freeing 64 GB) and create a new `ext4` partition named `linux` at the tail of the disk.
   * Android continues mounting `userdata` normally; Ubuntu automatically mounts `linux` via the kernel command line `root=PARTLABEL=linux`.

---

## 2. Partitioning Steps (via Recovery or Root ADB Shell)

### 1. Open a Root Shell on the Tablet
Connect the tablet to your PC with USB debugging enabled, then run:
```sh
adb reboot recovery
# Or obtain a root shell directly while booted into Android:
adb shell
su
```

### 2. Launch `parted`
```sh
parted /dev/block/sda
```

### 3. Inspect the Current GPT Table
At the `(parted)` prompt, run:
```text
unit GB
print
```
Locate the final entry (typically the highest partition number, named `userdata`) and record its:
* **Number**: e.g. `31`
* **Start**: e.g. `18.5GB`
* **End**: e.g. `256GB`

### 4. Resize `userdata` and Create the `linux` Partition
Assuming a 256 GB device where `userdata` starts at `18.5GB` and you want 64 GB for Ubuntu, set the split boundary at `192GB`:

```text
rm <userdata_number>
mkpart userdata ext4 <original_start> 192GB
mkpart linux ext4 192GB 100%
name <new_linux_number> linux
print
quit
```

*Note: `rm <number>` only updates GPT table entries. Keeping the exact original start offset can preserve the filesystem in some cases, but you should always back up all important data beforehand.*

### 5. Reboot to Bootloader and Flash Ubuntu
```sh
adb reboot bootloader
```
Once in Fastboot mode, run `02_flash_ubuntu_dualboot.bat` inside `deploy/` to flash and boot Ubuntu 24.04.

---

## 3. Switching Between Android and Ubuntu

1. **From a PC (Fastboot)**:
   * Switch back to Android: run `deploy/switch_to_android.bat`
   * Switch back to Ubuntu: run `deploy/switch_to_ubuntu.bat`
2. **From inside Ubuntu -> Android**:
   * Run in a terminal:
     ```bash
     sudo caihong-slot android --reboot
     ```
   * Or click **"Switch to Android" ("切换到 Android")** in the application menu / desktop to activate Slot A and reboot into ColorOS.
3. **From inside Android -> Ubuntu**:
   * Open the prebuilt **CaihongSwitcher** app (recommended), or run in a rooted Android terminal (Termux / Magisk shell):
     ```bash
     su
     bootctl set-active-boot-slot 1
     reboot
     ```
