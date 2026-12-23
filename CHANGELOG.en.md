# Changelog & Engineering Log

> 🌐 [简体中文](CHANGELOG.md) | **English**

Reverse-chronological record of recent architecture upgrades, hardware bug investigations, CI builds, and real-device verification milestones in `SuJiuOvO/OnePlus-Pad-Pro-DualBoot`. For upstream PR candidates and downstream community notes, see [docs/UPSTREAM_DOWNSTREAM_NOTES.en.md](docs/UPSTREAM_DOWNSTREAM_NOTES.en.md).

---

## 2026-12-23 — DSC 1.2 Display Root-Cause Fix, Stylus Audit & Lossless On-Device Upgrade

### 1. Eliminated High-Contrast Text Artifacts, Scroll Flicker & Mode-Switch Timeouts (`2fff69a`, `f51080b`, `ee5509a`)
* **Symptoms**: Even after upgrading to `caihong-v7.4`, browsers (Firefox/Chrome) and desktop apps still showed localized horizontal text artifacts and scroll flicker, and refresh-rate switches logged `dpu error: vblank timeout: 400000` in `dmesg`.
* **Hardware Root Cause** (verified via live `/sys/kernel/debug/dri/0/kms` `dce_0_0_enc`/`dce_0_1_enc` register dumps against OnePlusOSS SM8650 Android 16 `sde_dsc_helper.c` and OEM panel DTSI):
  1. Mainline `drivers/gpu/drm/msm/dsi/dsi_host.c` (`dsi_populate_dsc_params()`) unconditionally called `drm_dsc_setup_rc_params(dsc, DRM_DSC_1_1_PRE_SCR)` for DSC 1.2 panels, programming the SM8650 DPU encoder with PRE-SCR parameters (`first_line_bpg_offset=12`, `nfl_bpg_offset=0x050E`, `scale_inc=0x0238`, `initial_dec_delay=0x0277`, `min_qp[13..14]=[7,13]`, `max_qp[10..14]=[11,12,13,13,15]`) while NT36532E expects DSC 1.2 RGB 4:4:4 (`first_line_bpg_offset=13`, `nfl_bpg_offset=0x057A`, `scale_inc=0x021E`, `initial_dec_delay=0x0297`, `min_qp[13..14]=[9,12]`, `max_qp[10..14]=[10,11,11,12,13]`). Because RC ranges `0..9` match while ranges `10..14` and `nfl_bpg_offset` diverge, smooth backgrounds looked normal while sharp text and scrolling across 20px slice boundaries triggered VESA DSC entropy desync.
  2. Mainline `drivers/gpu/drm/panel/panel-novatek-nt36532.c` (`csot_init_sequence()`) omitted OEM Novatek internal DSC 1.2 registers `0x91` (16 bytes) and `0x92` (2 bytes).
  3. `nt36532_mode_switch()` misinterpreted OEM `39 00 00 40 00 00 02 B2 xx` byte 3 (`0x40` = `MIPI_DSI_MSG_BATCH_COMMAND`, `post_wait_ms=0`) as `mipi_dsi_msleep(&dsi_ctx, 64)`, triggering `vblank timeout: 400000` during commits.
* **Fix, On-Device Verification & Upstream PR**:
  * Added [scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch](scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch) and wired it into `scripts/build_kernel_snapd.sh`.
  * Built `7.4.0-g02579af60141` via GitHub Actions Run `#2` (`51295631804`, 2m 18s with warm ccache) and flashed `boot_b` losslessly with byte-for-byte SHA-256 readback verification.
  * Confirmed live `dce_0_0_enc`/`dce_0_1_enc` registers match OnePlusOSS Android bit-for-bit; passed VESA DSC high-entropy stress tests (1px checkerboards, 1px RGB stripes, random noise, 20px slice-boundary single-pixel stepping, fast highlighted scrolling, multi-rate switching) with **zero artifacts, zero white blocks, `underrun: 0`, and `vblank timeout: 0`**.
  * Split into 3 atomic, `scripts/checkpatch.pl --strict`-clean commits (0 errors / 0 warnings / 0 checks) and submitted upstream as **[Osilvfe/linux#11](https://github.com/Osilvfe/linux/pull/11)** targeting `caihong-v7.4`.

### 2. Fixed Missing Touch OSK When Stylus Is Connected & Audited Stylus Refresh Rates (`2fff69a`, `f51080b`)
* **Root Cause**: Connecting the official Bluetooth stylus registers a shortcut HID keyboard (`OnePlus Pencil Pro Keyboard`, `0005:22D9:386A`) advertising full QWERTY key bits, tricking `caihong-im-auto` into thinking a physical keyboard was attached and disabling Maliit OSK.
* **Fix**: Added `is_ignored_virtual_or_stylus_keyboard()` in [scripts/rootfs_overlay/usr/local/bin/caihong-im-auto](scripts/rootfs_overlay/usr/local/bin/caihong-im-auto) with unit tests in [scripts/tests/test_caihong_im_auto.py](scripts/tests/test_caihong_im_auto.py) (9/9 passing); verified Maliit OSK works on-device with the stylus connected.
* **Stylus Refresh-Rate Hardware Audit**: Cross-checked OnePlusOSS `nvt_drivers_nt36532_noflash.c` (no SPI refresh-rate sync) + OEM panel DTSI `0xB2/0xB3` groups and verified on-device that `120 Hz / 60 Hz / 30 Hz` (`0xB2=0x91, 0xB3=0x40`) all support the official stylus (`pen_stats`: `reports=9543, checksum_errors=0`), while `144 Hz` and `90/50/48 Hz` do not carry stylus uplink (matching ColorOS). Kept default **120 Hz + documentation**.

### 3. Lossless In-Place Upgrade to `caihong-v7.4` & Build Hardening (`640ccb5`, `2088867`)
* **Real-Device Lossless Upgrade**: Backed up pre-v7.4 `boot_b` (192 MiB) and `/var/backups/caihong-pre-v74/`, preserved old `7.3.0` modules alongside `7.4.0`, kept all `/home/ubuntu` apps/data intact, and verified cold boot: `qbootctl` PR #8–#12, `power-profiles-daemon` (`qcom_cpufreq` 3-profile frequency scaling), `caihong-perf-tune`, `caihong-zram` (10.9G zstd), UFS 3.1 `OCS=4` fix, WCN7850 5 GHz Wi-Fi, BT factory MAC, dual `sc8547a` charge pumps, updated `iio-sensor-proxy`/`libssc.so.2`, PM8550 flashlight, `SM8650-MTP` audio, and `libcamera 0.7.2` + BPS ISP.
* **Dropped Invalid RTC DT Hunk (`2088867`)**: Verified via mainline `rtc-pm8xxx.c` and live `/dev/rtc0` ioctl that `ABC9118`'s `&pmk8550_rtc { qcom,allow-set-time; }` is a no-op (mainline checks `allow-set-time` without `qcom,`, and PMK8550 RTC hardware registers are SPMI read-only & shared with Android `ats_2`); dropped it and renamed to [scripts/patches/0003-panel-nt36532-continuous-clock.patch](scripts/patches/0003-panel-nt36532-continuous-clock.patch).
* **RootFS & PPD Hardening (`640ccb5`, `2088867`)**:
  * Fixed `NameError` (`hd` → `hdr`) and 28-byte header validation in `scripts/fix_sparse_zero_metadata.py`; added [scripts/tests/test_fix_sparse_zero_metadata.py](scripts/tests/test_fix_sparse_zero_metadata.py) (sparse metadata unit tests + repo-wide Python AST undefined-name audit + real ext4 sparse roundtrip check).
  * Fixed `regulatory.db` chroot check in `scripts/verify_ubuntu_kde_rootfs.sh` and `/run`/`/tmp` cleanup in `scripts/build_ubuntu24_kde_clean.sh`.
  * Hardened `scripts/install_caihong_ubuntu_tools.sh` & `.github/workflows/build-rootfs.yml` against `gitlab.freedesktop.org` Anubis HTML responses (switched to `git fetch --depth=1` verified by exact SHA), added `libxml2-utils` (`xmllint`), pinned `TMPDIR=/tmp`, enforced `chmod 0755 powerprofilesctl`, and added `--owner=0 --group=0 --numeric-owner` to kernel module tarballs.

---

## Earlier Baseline Milestones (`cbd8a06` → `0f77251`)

* **`0f77251`** — Added 3 native ARM64 GitHub Actions workflows (`ci-verify.yml`, `build-kernel.yml`, `build-rootfs.yml`) and `NOTICE` attributions; all 3 workflows green (`51267094981`, `51259399685`, `51267552133`).
* **`aaf57ba`** — Refactored `build_ubuntu24_kde_clean.sh` and `install_caihong_ubuntu_tools.sh` to drop the 2 GB `arch.raw.img` dependency, consuming official Ubuntu Base 24.04.5 + upstream `Osilvfe/caihong-linux-rootfs` directly.
* **`af8a481`** — Upgraded kernel pipeline to `Osilvfe/linux` (`caihong-v7.4`) with ROCKNIX/`Unnho` `msm_gem` (`0001`), `buiduytan96` DPU RPM guard (`0002`), and `ABC9118` continuous clock (`0003`).
* **`42e535d`** — Upgraded `caihong-im-auto` with `buiduytan96`'s KWin `waitForFinished` 30s stall-breaker watchdog and unit tests.
* **`79f7218`** — Integrated `linux-msm/qbootctl` PR #8–#12 (SM8550/SM8650 UEFI GPT safety fixes) into Android JNI and Linux `deploy/tools/qbootctl`, plus `onlymykazari`'s `PARTLABEL=userdata` slot guard.
* **`cbd8a06` / `f5f4d57`** — Initial organized dual-boot suite: PM8550 12.5 mA Torch + Qt6 GUI, dynamic Pogo input, NT36532 144 Hz, and comprehensive user/developer documentation.
