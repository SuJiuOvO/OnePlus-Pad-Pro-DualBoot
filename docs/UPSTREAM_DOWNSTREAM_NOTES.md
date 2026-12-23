# 上游回馈与下游复用整理清单（备忘与评估池）

> 🌐 **简体中文** | [English](UPSTREAM_DOWNSTREAM_NOTES.en.md)

本文档汇总我们在 OnePlus Pad Pro（`OPD2404` / SM8650 / `caihong`）双系统开发与实机排障过程中产出的**可回馈上游内核/平台仓**与**可共享给下游社区衍生仓**的技术发现、补丁候选及排坑反证结论。

> **当前状态**：P0/P1 的显示 DSC 1.2 与切频延时修复已通过全内核树面板审计与 `checkpatch.pl --strict` 校验，并作为 **[Osilvfe/linux#11](https://github.com/Osilvfe/linux/pull/11)** 提交至 `caihong-v7.4`；其余候选补丁与下游同步事项仍按评估池留档，待后续逐项推进。

---

## 一、对上游内核有价值的补丁与发现（`Osilvfe/linux` / 主线 `drm/msm` & `drm/panel`）

### 1. [P0 · 重大根因] SM8650 DPU 与 NT36532E 的 DSC 1.2 RC 参数失配及 `0x91`/`0x92` 补回
* **对应补丁**：[scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch](../scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch)
* **影响范围**：**所有**基于 `Osilvfe/linux` 的一加平板 Pro Linux 发行版（包括上游 `Osilvfe/caihong-linux-rootfs` README 记录的 *“Occasional small panel artifacts remain / 偶尔仍会出现小面积屏幕花屏”*，以及 `ABC9118` Ubuntu 26.04 GNOME 50 记录的 *“花屏（尤其选中文字时），DPU/DSI/DRM 无报错”*）。
* **实机寄存器与源码对照证据**（来源：实机 `/sys/kernel/debug/dri/0/kms` → `dce_0_0_enc`/`dce_0_1_enc` + OnePlusOSS `oneplus/sm8650_b_16.0.0_pad_pro` `sde_dsc_helper.c` & `dsi-panel-caihong-csot-nt36532-2120-3000-dual-dsc-144Hz-vid.dtsi`）：

  | 硬件寄存器 / 参数 | 原主线实测 (`DRM_DSC_1_1_PRE_SCR`) | 修复后实测 / OEM Android (`DSC 1.2 RGB 4:4:4`) | 说明 |
  | :--- | :--- | :--- | :--- |
  | `0x40` (`initial_dec_delay`) | `0x0277` (`631`) | `0x0297` (`663`) | 编码端 HRD 解码延迟偏差 |
  | `0x48` (`scale_increment_interval`) | `0x0238` (`568`) | `0x021E` (`542`) | OEM `0x91[8:10] = 02 1E` |
  | `0x4C` (`first_line_bpg_offset`) | `0x000C` (`12`) | `0x000D` (`13`) | VESA DSC 1.2 `slice_height=20` 规则；OEM `0x91[4] = D2` |
  | `0x50` (`nfl_bpg_offset`) | `0x050E` (`1294`) | `0x057A` (`1402`) | OEM `0x91[12:14] = 05 7A` |
  | `0x80` (`min_qp[10..14]`) | `[5, 5, 5, 7, 13]` | `[5, 5, 5, 9, 12]` | 低码率 `0..9` 相同，高码率区间分叉 |
  | `0x8C` (`max_qp[10..14]`) | `[11, 12, 13, 13, 15]` | `[10, 11, 11, 12, 13]` | 高对比文字/选区/20px slice 滚动时触发熵失步 |
  | NT36532E `0x91` / `0x92` | 主线未写入 | 写入 OEM 16B (`0x91`) + 2B (`0x92`) | Novatek 内部 DSC 参数寄存器 |

* **实机验证结果**：在 `7.4.0-g02579af60141` 上逐位验证 `dce_0_0_enc` / `dce_0_1_enc` 全部对齐，1px 棋盘格 / RGB 竖纹 / 高频彩噪 / 20px 步进 / 密集高亮高速滚动压测完全消除局部花屏与闪烁（`underrun: 0`）。
* **上游 PR 状态**：已拆分为 3 个通过 `scripts/checkpatch.pl --strict`（0 error / 0 warning / 0 check）的原子提交，提交至 **[Osilvfe/linux#11](https://github.com/Osilvfe/linux/pull/11)**（分支 `SuJiuOvO/linux:caihong-dsc12-fixes` → `Osilvfe/linux:caihong-v7.4`）；已同步完成全内核树 5 个 `.dsc_version_minor = 2` 面板兼容审计（`panel-novatek-nt36536.c` 同样受益，`panel-ilitek-ili9882t.c` / `panel-visionox-*` 与所有 DSC 1.1 面板零回归）。
* **后续若再往 Linux 官方主线 `dri-devel` / `linux-arm-msm` 推进时需评估**：确认是否需结合 DPU 硬件 DSC 1.2 版本位（`DPU_DSC_HW_REV_1_2`）门控，确保老款仅支持 DSC 1.1 硬件的平台不受影响。

### 2. [P1] `panel-novatek-nt36532.c` 切刷新率误写 `msleep(64)` 导致 `vblank timeout`
* **对应位置**：[scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch](../scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch)（`nt36532_mode_switch()`）
* **证据**：OnePlusOSS OEM DTSI 中切换刷新率指令为 `39 00 00 40 00 00 02 B2 xx` + `39 00 00 00 00 00 02 B3 yy`。对照高通下游 `dsi_panel.c:2755-2763`，`data[3]`（`0x40`）是 `MIPI_DSI_MSG_BATCH_COMMAND`（将 `0xB2` 和 `0xB3` 打包发送），`data[4]`（`0x00`）才是 `post_wait_ms`（**0 ms**）。主线驱动误将 `0x40`（十进制 64）写成 `mipi_dsi_msleep(&dsi_ctx, 64)`，在 atomic commit 期间阻塞 64ms 直接导致 `dpu_encoder_phys_vid_wait_for_commit_done: [dpu error]vblank timeout: 400000`。
* **实机验证**：移除 `msleep(64)` 后多档刷新率切换干脆，`dmesg` 中 `vblank timeout` 彻底归零。
* **上游 PR 状态**：已作为独立单行 commit (`drm/panel: novatek-nt36532: drop erroneous 64 ms delay in mode switch`) 一并提交至 **[Osilvfe/linux#11](https://github.com/Osilvfe/linux/pull/11)**。

### 3. [P1] PM8550 4CH Torch 步进电流修正（消除 `0x49` 过流/故障）
* **对应补丁**：[scripts/patches/leds-qcom-flash-pm8550-torch-ires.patch](../scripts/patches/leds-qcom-flash-pm8550-torch-ires.patch)
* **价值**：将 PM8550 4CH（`v0p1`）Torch 模式步进电流修正为 `12.5mA/step`，解决实机点亮手电筒触发硬件故障标志 `0x49` 导致无法稳定点亮/卡死的问题。
* **后续评估**：核对主线 `drivers/leds/flash/leds-qcom-flash.c` 中其他 PM8550/PM8350C 机型的 `ires` 定义，确保兼容后再提上游 PR。

### 4. [P2] OnePlus Pogo 动态输入设备注册
* **对应补丁**：[scripts/patches/oneplus-pogo-dynamic-input.patch](../scripts/patches/oneplus-pogo-dynamic-input.patch)
* **价值**：将 `OnePlus Pogo Tablet Mode Switch`（`SW_TABLET_MODE`）拆分为常驻开关设备，仅在物理磁吸键盘真正接通时动态创建键盘与触控板 input 节点，解决纯平板状态下幽灵键盘常驻干扰 KDE/GNOME 虚拟键盘弹出与平板模式判定的问题。
* **后续评估**：检查与 `Osilvfe/linux` 最新 `oneplus_pogo.c` 变更的兼容性及休眠唤醒场景下的热插拔竞态。

### 5. [信息同步] 官方手写笔刷新率硬件特性结论
* **事实证据**：
  * OnePlusOSS `vendor/oplus/kernel/touchpanel/oplus_touchscreen_v2/Novatek/NT36532_noflash/nvt_drivers_nt36532_noflash.c` 与 `caihong-oplus-tp-23926.dtsi` 中不存在 SPI 刷新率同步命令；NT36532E 为 TDDI 芯片，手写笔上行时序完全受 DDIC `0xB2`/`0xB3` 驱动。
  * OEM 面板配置中只有 `120Hz / 60Hz / 30Hz` 共用 `0xB2=0x91, 0xB3=0x40`（实机已验证这 3 个刷新率全部正常支持官方手写笔），而 `144Hz`（`0x00/0x00`）与 `90Hz / 50Hz / 48Hz`（`0x00/0x80`）不承载手写笔上行时序（ColorOS 原厂同样在手写笔场景锁回 120Hz/60Hz）。
* **对上下游价值**：可同步写入上游 `Osilvfe/caihong-linux-rootfs` 文档/Issue，避免开发者误以为是触摸驱动或 SPI 协议缺命令。

---

## 二、对下游发行版与社区衍生仓有价值的经验与工具

适用于 `Osilvfe/caihong-linux-rootfs`、`ABC9118`（Ubuntu 26.04 GNOME）、`buiduytan96`、`Unnho`、`onlymykazari` 等一加平板 Pro Linux 社区仓：

### 1. 蓝牙手写笔伪 HID 键盘误关闭虚拟键盘的修复模式
* **发现**：`OnePlus Pencil Pro` 蓝牙连接后会注册 `OnePlus Pencil Pro Keyboard`（`uhid 0005:22D9:386A`），带 `ID_INPUT_KEYBOARD=1` 和全量 QWERTY 键码表（`fffffffffffffffe`），会导致所有基于 `udev` / `key_caps` 探测实体键盘的虚拟键盘切换守护进程（如 `caihong-im-auto`）误认为接了物理键盘并关闭屏幕键盘。
* **复用方案**：读取 `/sys/class/input/event*/device/name` 过滤 `pencil` / `stylus` / `smart pen` / `oneplus pen` / `oppo pen` / `stylo`（实现参考 [scripts/rootfs_overlay/usr/local/bin/caihong-im-auto](../scripts/rootfs_overlay/usr/local/bin/caihong-im-auto) 与 [scripts/tests/test_caihong_im_auto.py](../scripts/tests/test_caihong_im_auto.py)）。

### 2. 建议下游移除无效的 `&pmk8550_rtc { qcom,allow-set-time; }` 设备树补丁
* **实证**：主线 `drivers/rtc/rtc-pm8xxx.c` 读取的是无前缀属性 `allow-set-time`（不会识别 `qcom,allow-set-time`），且 SM8650/PMK8550 硬件 RTC 寄存器受 SPMI 只读保护并与 Android `ats_2` 偏移共享，强行写 `/dev/rtc0` 会返回 `-ENODEV`。建议下游（如引用 `ABC9118 d6c3e44` 的分支）仅保留 `panel-novatek-nt36532` 的连续时钟改动。

### 3. Adreno 750（`FD750` / `0x43051401`）Mesa/Wayland 排坑反证结论（少走弯路）
* **`FD_MESA_DEBUG=sysmem` 不可用于 Adreno 750（Mesa 25.2.8）**：实机 `dmesg` 证实会在 Chrome GPU 进程触发 `dir=WRITE type=TRANSLATION source=CCU` 页错误与反复 6 秒级 GPU lockup（`hangcheck detected gpu lockup rb 2!`），导致页面假死与 R8/SVG 纹理错乱。
* **不可对 KWin 5.27 全局设 `MESA_LOADER_DRIVER_OVERRIDE=zink`**：KWin 5.27 在 MSM DRM/GBM 扫描输出初始化阶段会挂起。
* **Snap Firefox（WebRender + `mesa-2604` 26.0.3）单开 Zink-over-Turnip**：虽无内核报错，但工具栏与正文会大面积出现渲染白块。
* **核心经验**：在一加平板 Pro 上遇到「高对比文字局部花屏、滑动闪烁但 Wayland 截屏软件截不到」时，**优先检查内核 DPU `dce_0_0_enc` 寄存器是否为 DSC 1.2**，不要在 Mesa 环境变量上盲目折腾。

### 4. Debian/Ubuntu RootFS 与 CI 构建防坑清单
* **`power-profiles-daemon` (`qcom_cpufreq`) 源码拉取**：`gitlab.freedesktop.org` 会对普通 HTTP tarball 请求返回 Anubis 反爬 HTML，CI/脚本应改用 `git fetch --depth=1` 并按固定 commit SHA 校验；编译依赖必须包含 `libxml2-utils`（`xmllint`）、确保 `TMPDIR=/tmp` 且 `powerprofilesctl` 权限为 `0755`。
* **内核模块打包属主**：CI Runner 下 `tar --zstd` 必须加 `--owner=0 --group=0 --numeric-owner`，防止解压到实机 `/usr/lib/modules/` 后归属为构建机 UID `1001:1000`。
* **高通/一加 Fastboot Android Sparse 刷机防损坏**：[scripts/fix_sparse_zero_metadata.py](../scripts/fix_sparse_zero_metadata.py) 强制把 ext4 关键元数据区域内的 `FILL(0)` / `DONT_CARE` 转为 `CHUNK_RAW`，避免未预先 `fastboot erase` 时开机掉进 `emergency_ro`（已附 AST 审计与真实 ext4 sparse 往返单测 [scripts/tests/test_fix_sparse_zero_metadata.py](../scripts/tests/test_fix_sparse_zero_metadata.py)）。
* **Systemd / ADBD 安全重启桌面**：在 `caihong-adbd` 环境下切忌执行 `loginctl terminate-user ubuntu`（会连带杀掉调试会话），需使用 `systemctl stop sddm.service` + `systemctl stop user@1000.service` 再启动 `sddm.service`。

### 5. 与 `Osilvfe`（本仓 Issue #1）的同步记录
已于 2026-12-23 在 [Issue #1#issuecomment-7988578823](https://github.com/SuJiuOvO/OnePlus-Pad-Pro-DualBoot/issues/1#issuecomment-7988578823) 回复 `@Osilvfe`（保持 Open 以便继续交流），同步了以下内容：
1. 感谢其建议，本仓已全面切至 `caihong-v7.4`、解除 `arch.raw.img` 依赖、同步 `qbootctl` PR #8–#12、并上线原生 ARM64 CI；
2. 分享 **SM8650 / NT36532E DSC 1.2 RC 参数失配（`DRM_DSC_1_1_PRE_SCR` vs `DRM_DSC_1_2_444` + `first_line_bpg_offset=13` + `0x91`/`0x92`）** 实机寄存器证据——这正是 `caihong-linux-rootfs` README 中长期遗留的 *“Occasional small panel artifacts remain”* 的根因；
3. 分享 `nt36532_mode_switch()` 中 `msleep(64)` 误读 `MIPI_DSI_MSG_BATCH_COMMAND`（`0x40`）导致 `vblank timeout: 400000` 的修复；
4. 分享官方手写笔仅支持 `120/60/30Hz`（TDDI `0xB2=0x91, 0xB3=0x40`）与蓝牙 `OnePlus Pencil Pro Keyboard` 干扰虚拟键盘的实机结论。

---

## 三、待后续分析后推进的事项（Action Backlog）

| 优先级 | 事项 | 当前状态 | 备注 |
| :--- | :--- | :--- | :--- |
| 1 | 提交 SM8650/NT36532 DSC 1.2 与切频去延时修复至 `Osilvfe/linux` | **已提交** | [Osilvfe/linux#11](https://github.com/Osilvfe/linux/pull/11)（3 个原子提交，已过 `checkpatch.pl --strict`，待上游 Review） |
| 2 | 评估并拆分其余上游内核 PR（PM8550 Torch、Pogo 动态输入）提交至 `Osilvfe/linux` | 待分析 | 核对主线其他机型兼容性与最新 `oneplus_pogo.c` 变更后再提 |
| 3 | 回复本仓 Issue #1 给 `Osilvfe` | **已回复** | [Issue #1 评论](https://github.com/SuJiuOvO/OnePlus-Pad-Pro-DualBoot/issues/1#issuecomment-7988578823)（已附 PR #11、后续计划与手写笔结论，暂保持 Open 待上游回应） |
| 4 | 更新实机 Android 侧 `deploy/CaihongSwitcher.apk` | 待执行 | 下次切回 Android 时覆盖安装（含 PR #8–#12 `qbootctl`） |
| 5 | 为 `deploy/02_flash_ubuntu_dualboot.bat` 增加压缩镜像自动解压并发布首个正式 Release | **已发布** | [v2026.12-caihong-v7.4](https://github.com/SuJiuOvO/OnePlus-Pad-Pro-DualBoot/releases/tag/v2026.12-caihong-v7.4)（内置 `.tar.zst` 自动解压，复用实机验证版 `7.4.0-g02579af60141` 内核，含完整 RootFS/APK/SHA-256） |
