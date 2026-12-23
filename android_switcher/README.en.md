# CaihongSwitcher (Android Dual-Boot Slot Switcher)

> 🌐 [简体中文](README.md) | **English**

Companion app running on **rooted Android (Slot A / ColorOS)** that displays the active/next A/B boot slot, `linux` partition capacity, and battery info, and provides **one-tap switching to Slot B to reboot into Ubuntu**.

---

## How It Works

- On Android, the app invokes its bundled native UFS BSG / GPT utility `libqbootctl.so` via Root (`Magisk` / `KernelSU` / `APatch`).
- `libqbootctl.so` is compiled from `app/src/main/cpp/` (`qbootctl.c`, `bootctrl_impl.c`, `gpt-utils.c`, `ufs-bsg.c`) as an **ARM64 PIE executable** integrating all critical SM8550/SM8650 safety fixes from upstream [`linux-msm/qbootctl` PR #8–#12](https://github.com/linux-msm/qbootctl/pull/12) (active-slot Type GUID swapping, dual Boot LUN `xbl_config` power-loss protection, `0x3F` retry counts, pre-write multi-LUN UEFI primary/backup GPT CRC verification with backup-first commit, and Android `/dev/block/sd*` path support).
- Packaging the binary as `app/src/main/jniLibs/arm64-v8a/libqbootctl.so` with `useLegacyPackaging = true` lets Android extract it automatically into the app's executable native library directory, avoiding SELinux/W^X restrictions on extracting custom binaries into app data.
- If `qbootctl` is unavailable, the app automatically falls back to Android's built-in `bootctl` (`set-active-boot-slot`), verifies the slot change, calls `sync`, and reboots the tablet.

---

## Directory Layout

- `app/src/main/cpp/`: Low-level C/C++ UFS slot read/write sources (derived from `qbootctl`).
- `app/src/main/jniLibs/arm64-v8a/libqbootctl.so`: Prebuilt `libqbootctl.so` ARM64 PIE executable.
- `app/src/main/java/com/caihong/switcher/`:
  - `MainActivity.kt`: Main activity entry point.
  - `ui/SwitcherScreen.kt`: Jetpack Compose UI showing current slot, next boot slot, `linux` partition detection, and one-tap switch/reboot controls.
  - `data/SlotManager.kt`: Wraps `qbootctl` / `bootctl` status queries, slot switching, and readback verification.
  - `data/RootShell.kt`: `su -c` executor with an 8-second timeout guard.
  - `data/DeviceStatsReader.kt`: Reads device properties and battery status.
- `build_qbootctl.ps1`: Windows script invoking Android NDK (`aarch64-linux-android31-clang`) to rebuild and strip `libqbootctl.so`.

---

## Install Prebuilt APK or Build from Source

### Direct Installation (Recommended)

The prebuilt APK is included at [deploy/CaihongSwitcher.apk](../deploy/CaihongSwitcher.apk):

```powershell
adb install deploy\CaihongSwitcher.apk
```

Grant **Root permission** on first launch, then tap the switch button to activate Slot B (Ubuntu) and reboot.

### Build from Source

Prerequisites: Android SDK (API 35), Android NDK, JDK 17.

```powershell
cd android_switcher

# 1. (Optional) Rebuild native libqbootctl.so if C sources changed
.\build_qbootctl.ps1

# 2. Build the Release APK (or open in Android Studio and run Gradle Sync)
gradle assembleRelease
# Or use the Gradle Wrapper script: ./gradlew.bat assembleRelease
```
