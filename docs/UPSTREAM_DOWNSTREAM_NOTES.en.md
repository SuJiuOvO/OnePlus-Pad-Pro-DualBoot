# Upstream Contribution & Downstream Community Notes

> 🌐 [简体中文](UPSTREAM_DOWNSTREAM_NOTES.md) | **English**

Structured engineering notes collected during OnePlus Pad Pro (`OPD2404` / SM8650 / `caihong`) dual-boot bring-up and hardware debugging — covering **upstream kernel PR candidates** (`Osilvfe/linux`, mainline `drm/msm` & `drm/panel`) and **reusable findings / anti-patterns for downstream distros** (`Osilvfe/caihong-linux-rootfs`, `ABC9118`, `buiduytan96`, `Unnho`, `onlymykazari`).

> **Current Status**: The P0/P1 display DSC 1.2 & mode-switch fixes passed full-tree panel auditing and `scripts/checkpatch.pl --strict` and have been submitted upstream as **[Osilvfe/linux#11](https://github.com/Osilvfe/linux/pull/11)** (`caihong-v7.4`). Remaining candidates and downstream sync items are tracked below for staged review.

---

## 1. Upstream Kernel Candidates (`Osilvfe/linux` / Mainline `drm/msm` & `drm/panel`)

### 1. [P0 · Root Cause] SM8650 DPU vs NT36532E DSC 1.2 RC Mismatch & Missing `0x91`/`0x92` Registers
* **Patch**: [scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch](../scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch)
* **Upstream PR**: **[Osilvfe/linux#11](https://github.com/Osilvfe/linux/pull/11)** (3 atomic commits on `SuJiuOvO/linux:caihong-dsc12-fixes` → `Osilvfe/linux:caihong-v7.4`, `checkpatch.pl --strict` 0 errors / 0 warnings / 0 checks).
* **Cross-Distro Impact**: Fixes the shared hardware bug observed across **all** OnePlus Pad Pro Linux distros — including `Osilvfe/caihong-linux-rootfs` (*"Occasional small panel artifacts remain"*) and `ABC9118` Ubuntu 26.04 GNOME 50 (*"text selection artifacts with zero DPU/DSI/DRM errors"*).
* **Live Hardware Register Proof** (`/sys/kernel/debug/dri/0/kms` → `dce_0_0_enc`/`dce_0_1_enc` vs OnePlusOSS `oneplus/sm8650_b_16.0.0_pad_pro` `sde_dsc_helper.c` & OEM panel DTSI):

  | Register / Field | Before (`DRM_DSC_1_1_PRE_SCR`) | After / OEM Android (`DSC 1.2 RGB 4:4:4`) | Notes |
  | :--- | :--- | :--- | :--- |
  | `0x40` (`initial_dec_delay`) | `0x0277` (`631`) | `0x0297` (`663`) | Encoder HRD decode delay mismatch |
  | `0x48` (`scale_increment_interval`) | `0x0238` (`568`) | `0x021E` (`542`) | OEM `0x91[8:10] = 02 1E` |
  | `0x4C` (`first_line_bpg_offset`) | `0x000C` (`12`) | `0x000D` (`13`) | VESA DSC 1.2a `slice_height=20`; OEM `0x91[4] = D2` |
  | `0x50` (`nfl_bpg_offset`) | `0x050E` (`1294`) | `0x057A` (`1402`) | OEM `0x91[12:14] = 05 7A` |
  | `0x80` (`min_qp[10..14]`) | `[5, 5, 5, 7, 13]` | `[5, 5, 5, 9, 12]` | Ranges `0..9` match; high-bitrate ranges diverge |
  | `0x8C` (`max_qp[10..14]`) | `[11, 12, 13, 13, 15]` | `[10, 11, 11, 12, 13]` | Causes DSC entropy desync on sharp text / 20px slices |
  | NT36532E `0x91` / `0x92` | Omitted in mainline | Programmed (16B + 2B, matching upstream `panel-novatek-nt36536.c`) | Novatek internal DSC decoder registers |

* **Panel Audit Summary**: Audited all 5 `.dsc_version_minor = 2` panels in `drivers/gpu/drm/panel/` — `panel-novatek-nt36536.c` already programs `0x91` with `0xd2 0x00 ... 0x05 0x7a` (`first_line_bpg_offset=13`) and benefits directly; `panel-ilitek-ili9882t.c` (`slice_height=8`, `first_line_bpg_offset=12`), `panel-visionox-r66451.c`, `panel-visionox-vtdr6130.c`, and all DSC 1.1 panels remain cleanly aligned.
* **Note for Future Mainline `dri-devel` Submission**: Consider gating on DPU DSC 1.2 hardware capability (`DPU_DSC_HW_REV_1_2`) if any older DSC 1.1-only DPU ever pairs with a panel declaring `dsc_version_minor == 2`.

### 2. [P1] Drop Erroneous `msleep(64)` in `nt36532_mode_switch()`
* **Upstream PR**: Included as an independent atomic commit in **[Osilvfe/linux#11](https://github.com/Osilvfe/linux/pull/11)**.
* **Evidence**: OEM DTSI `39 00 00 40 00 00 02 B2 xx` has `data[3]=0x40` (`MIPI_DSI_MSG_BATCH_COMMAND`) and `data[4]=0x00` (`post_wait_ms = 0 ms`). Sleeping 64 ms mid-commit triggered `dpu error: vblank timeout: 400000` (`-110`); removing it reduced `vblank timeout` to **0** across 144/120/90/60/30 Hz switches.

### 3. [P1] PM8550 4CH Torch Current Step Fix (`12.5 mA/step`)
* **Patch**: [scripts/patches/leds-qcom-flash-pm8550-torch-ires.patch](../scripts/patches/leds-qcom-flash-pm8550-torch-ires.patch)
* **Value**: Fixes `0x49` over-current/fault flag on PM8550 4CH (`v0p1`) torch enablement. Needs cross-device `ires` audit before submitting upstream.

### 4. [P2] OnePlus Pogo Dynamic Input Registration
* **Patch**: [scripts/patches/oneplus-pogo-dynamic-input.patch](../scripts/patches/oneplus-pogo-dynamic-input.patch)
* **Value**: Splits persistent `SW_TABLET_MODE` switch from dynamically registered keyboard/touchpad input devices so undocked tablet mode does not expose ghost keyboards. Needs suspend/resume hotplug race review against latest `Osilvfe/linux` `oneplus_pogo.c`.

### 5. [Reference Finding] Official Stylus Refresh-Rate Hardware Behavior
* **Evidence**: OnePlusOSS `nvt_drivers_nt36532_noflash.c` & `caihong-oplus-tp-23926.dtsi` contain zero SPI refresh-rate sync commands; NT36532E TDDI pen uplink timing is controlled solely by DDIC `0xB2`/`0xB3`. Only **`120 / 60 / 30 Hz`** (`0xB2=0x91, 0xB3=0x40`) carry stylus timing (verified on-device at all 3 rates), while `144 Hz` (`0x00/0x00`) and `90 / 50 / 48 Hz` (`0x00/0x80`) do not (matching ColorOS).

---

## 2. Reusable Notes & Anti-Patterns for Downstream Distros

For `Osilvfe/caihong-linux-rootfs`, `ABC9118` (Ubuntu 26.04 GNOME), `buiduytan96`, `Unnho`, and `onlymykazari`:

1. **Filter Bluetooth Stylus Pseudo-HID Keyboards in OSK Switchers**: `OnePlus Pencil Pro` registers `OnePlus Pencil Pro Keyboard` (`uhid 0005:22D9:386A`) with `ID_INPUT_KEYBOARD=1` and full QWERTY `key_caps`, fooling physical-keyboard detectors into disabling Maliit/GNOME OSK. Filter device names matching `pencil` / `stylus` / `smart pen` / `oneplus pen` / `oppo pen` / `stylo` (see [caihong-im-auto](../scripts/rootfs_overlay/usr/local/bin/caihong-im-auto)).
2. **Drop No-Op `&pmk8550_rtc { qcom,allow-set-time; }`**: Mainline `rtc-pm8xxx.c` only checks `allow-set-time` (no `qcom,` prefix), and SM8650/PMK8550 RTC hardware registers are SPMI read-only and shared with Android `ats_2` offset (writing `/dev/rtc0` returns `-ENODEV`). Keep only the NT36532 continuous clock change from `ABC9118 d6c3e44`.
3. **Adreno 750 (`FD750` / `0x43051401`) Mesa Pitfalls (Verified Anti-Patterns)**:
   - **Do NOT set `FD_MESA_DEBUG=sysmem`** on Mesa 25.2.8: triggers `source=CCU` write translation faults and repeated 6-second GPU lockups (`hangcheck detected gpu lockup rb 2!`) in Chrome, freezing the UI and scrambling alpha-mask/SVG textures.
   - **Do NOT set global `MESA_LOADER_DRIVER_OVERRIDE=zink`** on KWin 5.27: hangs DRM/GBM compositor initialization.
   - **Do NOT force Zink-over-Turnip on Snap Firefox (WebRender + `mesa-2604` 26.0.3)**: produces blank white toolbar and content tiles.
   - **Takeaway**: When sharp text artifacts appear on screen while Wayland screenshots remain clean, check live DPU `dce_0_0_enc` DSC 1.2 registers first rather than chasing Mesa debug flags.
4. **Debian/Ubuntu RootFS & CI Hardening**:
   - `gitlab.freedesktop.org` serves Anubis anti-bot HTML to raw HTTP tarball fetches — fetch `power-profiles-daemon` via `git fetch --depth=1` verified by commit SHA, install `libxml2-utils` (`xmllint`), set `TMPDIR=/tmp`, and `chmod 0755 powerprofilesctl`.
   - Pack kernel module archives with `tar --owner=0 --group=0 --numeric-owner --zstd` so extracted `/usr/lib/modules/*` are owned by `root:root`.
   - Use [scripts/fix_sparse_zero_metadata.py](../scripts/fix_sparse_zero_metadata.py) on Android sparse ext4 RootFS images to prevent Qualcomm/OnePlus Fastboot from skipping zeroed metadata blocks.
   - Never run `loginctl terminate-user ubuntu` when debugging over `caihong-adbd`; restart desktop cleanly via `systemctl stop sddm.service` + `systemctl stop user@1000.service` + `systemctl start sddm.service`.
5. **Reply to `Osilvfe` on Issue #1**: Replied on 2026-12-23 ([Issue #1 comment](https://github.com/SuJiuOvO/OnePlus-Pad-Pro-DualBoot/issues/1#issuecomment-7988578823), kept Open for follow-up) covering v7.4 migration & `arch.raw.img` removal, `qbootctl` PR #8–#12 sync, native ARM64 CI, [Osilvfe/linux#11](https://github.com/Osilvfe/linux/pull/11) (DSC 1.2 + `msleep(64)` fix), planned PM8550 torch / Pogo PRs, and stylus `120/60/30 Hz` + Pencil Pro HID findings.

---

## 3. Action Backlog

| Priority | Task | Status | Notes |
| :--- | :--- | :--- | :--- |
| 1 | Submit SM8650/NT36532 DSC 1.2 & mode-switch fix to `Osilvfe/linux` | **Submitted** | [Osilvfe/linux#11](https://github.com/Osilvfe/linux/pull/11) (3 atomic commits, `checkpatch.pl --strict` clean, awaiting review) |
| 2 | Review & split remaining kernel PRs (PM8550 Torch, Pogo dynamic input) | Pending review | Audit cross-device `ires` & latest `oneplus_pogo.c` first |
| 3 | Reply to `Osilvfe` on Issue #1 | **Replied** | [Issue #1 comment](https://github.com/SuJiuOvO/OnePlus-Pad-Pro-DualBoot/issues/1#issuecomment-7988578823) (referenced PR #11, next kernel PRs & stylus findings; kept Open) |
| 4 | Update `deploy/CaihongSwitcher.apk` on real device Android slot | Pending | Install next time device switches to Slot A (adds PR #8–#12 `qbootctl`) |
| 5 | Add compressed RootFS auto-extraction to `deploy/02_flash_ubuntu_dualboot.bat` & publish first Release | **Published** | [v2026.12-caihong-v7.4](https://github.com/SuJiuOvO/OnePlus-Pad-Pro-DualBoot/releases/tag/v2026.12-caihong-v7.4) (built-in Windows `tar` `.tar.zst` extraction, verified `7.4.0-g02579af60141` kernel, RootFS/APK/SHA-256) |
