# 变更日志与工程记录（Changelog）

> 🌐 **简体中文** | [English](CHANGELOG.en.md)

本文档按时间倒序整理 `SuJiuOvO/OnePlus-Pad-Pro-DualBoot` 近期完成的架构升级、硬件 Bug 根因排查、CI 建设与实机验证动作。关于可供上游（`Osilvfe/linux`、`Osilvfe/caihong-linux-rootfs`、主线 `drm/msm`）及下游社区复用的发现与补丁候选，另见 [docs/UPSTREAM_DOWNSTREAM_NOTES.md](docs/UPSTREAM_DOWNSTREAM_NOTES.md)。

---

## 2026-12-23 — 显示 DSC 1.2 根治、手写笔定性与无损实机升级验证

### 1. 根治高对比文字花屏、滑动闪烁与切频超时（`2fff69a`, `f51080b`）
* **问题现象**：升级至 `caihong-v7.4` 后，浏览器（Firefox / Chrome）与桌面应用在显示锐利文字、高亮选区及高速滚动时仍偶发局部水平彩条/花屏与闪烁；切换刷新率时 `dmesg` 报 `dpu error: vblank timeout: 400000`。
* **根因实锤**（活体 `/sys/kernel/debug/dri/0/kms` `dce_0_0_enc`/`dce_0_1_enc` 寄存器转储对照 OnePlusOSS SM8650 Android 16 `sde_dsc_helper.c` 与 OEM 面板 DTSI）：
  1. 主线 `drivers/gpu/drm/msm/dsi/dsi_host.c` 中 `dsi_populate_dsc_params()` 无条件硬编码 `DRM_DSC_1_1_PRE_SCR`，导致 SM8650 DPU DSC 1.2 编码器被写成 PRE-SCR 参数（`first_line_bpg_offset=12`、`nfl_bpg_offset=0x050E`、`scale_inc=0x0238`、`initial_dec_delay=0x0277`、`min_qp[13..14]=[7,13]`、`max_qp[10..14]=[11,12,13,13,15]`），而 NT36532E 屏幕解码器使用 DSC 1.2 RGB 4:4:4（`first_line_bpg_offset=13`、`nfl_bpg_offset=0x057A`、`scale_inc=0x021E`、`initial_dec_delay=0x0297`、`min_qp[13..14]=[9,12]`、`max_qp[10..14]=[10,11,11,12,13]`）。由于 RC 区间 `0..9` 完全相同而区间 `10..14` 与 `nfl_bpg_offset` 失配，平滑画面正常，高对比文字与跨 20px slice 滚动触发 VESA DSC 熵解码失步。
  2. 主线 `drivers/gpu/drm/panel/panel-novatek-nt36532.c` 在 `csot_init_sequence()` 中遗漏了 OEM 写入的 Novatek 内部 DSC 寄存器 `0x91`（16 字节）和 `0x92`（2 字节）。
  3. `nt36532_mode_switch()` 将 OEM 帧 `39 00 00 40 00 00 02 B2 xx` 中的 `data[3]=0x40`（`MIPI_DSI_MSG_BATCH_COMMAND` 批处理标志，实际 `post_wait_ms` 为 `0ms`）误写为 `mipi_dsi_msleep(&dsi_ctx, 64)`，导致切频卡死触发 `vblank timeout: 400000`。
* **修复与实机验收**：
  * 新增 [scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch](scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch) 并接入 `scripts/build_kernel_snapd.sh`。
  * GitHub Actions `Build Mainline Kernel (caihong-v7.4)` Run `#2`（`51295631804`）2m 18s 编出 `7.4.0-g02579af60141`，无损刷入实机 `boot_b`（SHA-256 逐字节回读一致）。
  * 实机 `dce_0_0_enc` / `dce_0_1_enc` 寄存器逐位核验与 OnePlusOSS Android 完全一致；通过 1px 棋盘格、1px RGB 竖纹、高频彩噪、20px slice 逐像素步进、高亮长页高速滚动及多刷新率切换压测，**零花屏、零白块、`underrun: 0`、`vblank timeout: 0`**。
  * 已将上述修复按内核规范拆分为 3 个原子提交并通过 `scripts/checkpatch.pl --strict`（0 error / 0 warning / 0 check），向上游提交 **[Osilvfe/linux#11](https://github.com/Osilvfe/linux/pull/11)**（目标分支 `caihong-v7.4`）。

### 2. 修复连官方手写笔时虚拟键盘消失的 Bug & 定性手写笔刷新率（`2fff69a`, `f51080b`）
* **虚拟键盘消失根因**：官方蓝牙手写笔连接后会虚拟出一个带完整 QWERTY 键码掩码的快捷键设备 `OnePlus Pencil Pro Keyboard`（`0005:22D9:386A`），触发 `caihong-im-auto` 误判为接入实体物理键盘并关闭 Maliit 虚拟键盘。
* **修复**：在 [scripts/rootfs_overlay/usr/local/bin/caihong-im-auto](scripts/rootfs_overlay/usr/local/bin/caihong-im-auto) 中新增 `is_ignored_virtual_or_stylus_keyboard()` 过滤手写笔伪 HID 键盘，并在 [scripts/tests/test_caihong_im_auto.py](scripts/tests/test_caihong_im_auto.py) 补齐回归单测（9/9 通过），实机确认连笔状态下 Maliit 虚拟键盘正常弹出。
* **官方手写笔刷新率硬件定性**：核对 OnePlusOSS `nvt_drivers_nt36532_noflash.c`（无 SPI 刷新率同步命令）与 OEM DTSI 三组 `0xB2/0xB3` 寄存器并实机验证 30Hz/60Hz/120Hz 均可用（`pen_stats`: `reports=9543, checksum_errors=0`），确认手写笔上行时序仅在 `120Hz / 60Hz / 30Hz`（`0xB2=0x91, 0xB3=0x40`）基频族生效（与 ColorOS 硬件策略一致）。确定保持默认 **120Hz + 文档说明**，不引入多余自动切换守护进程。

### 3. 实机无损原地升级至 `caihong-v7.4` 与多项工具/打包加固（`640ccb5`, `2088867`）
* **实机无损升级**：备份旧 `boot_b`（192 MiB）与 `/var/backups/caihong-pre-v74/`，保留旧 `7.3.0` 模块并列安装 `7.4.0` 模块，完整保留 `/home/ubuntu` 个人应用与数据；冷启动实机逐项验证通过：
  * `qbootctl`（PR #8–#12）+ `caihong-slot` / `caihong-mark-boot-successful`；
  * `power-profiles-daemon`（`qcom_cpufreq` 实测三档调频：`performance` 3.30GHz/834MHz、`balanced` 3.05GHz/834MHz、`power-saver` 2.11GHz/366MHz）；
  * `caihong-perf-tune`、`caihong-zram`（10.9G zstd）、UFS 3.1 `OCS=4` 修复（`queue_depth=63`, `scheduler=[none]`）；
  * WCN7850 5GHz Wi-Fi、蓝牙工厂 MAC、双 `sc8547a` 快充泵、更新版 `iio-sensor-proxy`+`libssc.so.2`、PM8550 手电筒、`SM8650-MTP` 音频、`libcamera 0.7.2` 双摄 + BPS ISP。
* **剔除无效 RTC DT 补丁块（`2088867`）**：实机 `hwclock` / `/dev/rtc0` ioctl 与主线 `rtc-pm8xxx.c` 验证确认 `ABC9118` 补丁中的 `&pmk8550_rtc { qcom,allow-set-time; }` 为无效属性（主线无 `qcom,` 前缀，且 SM8650/PMK8550 RTC 寄存器受 SPMI 只读保护并与 Android `ats_2` 偏移共享），已从 `0003` 补丁移除并重命名为 [scripts/patches/0003-panel-nt36532-continuous-clock.patch](scripts/patches/0003-panel-nt36532-continuous-clock.patch)。
* **RootFS & PPD 构建加固（`640ccb5`, `2088867`）**：
  * 修复 `scripts/fix_sparse_zero_metadata.py` 中 `hd` → `hdr` 的 `NameError` 与 28 字节稀疏头校验，新增 [scripts/tests/test_fix_sparse_zero_metadata.py](scripts/tests/test_fix_sparse_zero_metadata.py)（含全仓 Python AST 未定义变量审计与真实 ext4 sparse 往返验证）。
  * 修复 `scripts/verify_ubuntu_kde_rootfs.sh` 在 chroot 内校验 `regulatory.db`、以及 `scripts/build_ubuntu24_kde_clean.sh` 使用 `find -mindepth 1 -delete` 清理 `/run` 与 `/tmp`。
  * 修复 `scripts/install_caihong_ubuntu_tools.sh` 与 `.github/workflows/build-rootfs.yml`：`gitlab.freedesktop.org` Anubis 拦截 HTTP tarball 下载时回退至 `git fetch --depth=1`（按固定 SHA 校验），补装 `libxml2-utils`（`xmllint`），固定 `TMPDIR=/tmp`，补齐 `powerprofilesctl` `0755` 权限；内核模块归档增加 `--owner=0 --group=0 --numeric-owner`。

---

## 近期基线里程碑（`cbd8a06` → `0f77251`）

* **`0f77251`** — 建立 3 条原生 ARM64 GitHub Actions 工作流（`ci-verify.yml`、`build-kernel.yml`、`build-rootfs.yml`）与 `NOTICE` 社区署名，全线跑绿（Run `51267094981`、`51259399685`、`51267552133`）。
* **`aaf57ba`** — 重构 `build_ubuntu24_kde_clean.sh` 与 `install_caihong_ubuntu_tools.sh`，彻底解耦并移除对 2GB `arch.raw.img` 参考镜像的依赖，直接消费官方 Ubuntu Base 24.04.5 与上游 `Osilvfe/caihong-linux-rootfs` 资产。
* **`af8a481`** — 将内核编译链路升级至上游 `Osilvfe/linux` (`caihong-v7.4`)，并集成 ROCKNIX/`Unnho` `msm_gem`（`0001`）、`buiduytan96` DPU RPM 保护（`0002`）、`ABC9118` 高刷连续时钟（`0003`）。
* **`42e535d`** — 升级 `caihong-im-auto` 合入 `buiduytan96` KWin `waitForFinished` 30s 假死破除看门狗与单测。
* **`79f7218`** — 在 Android 切换器 JNI 与 Linux `deploy/tools/qbootctl` 同步集成 `linux-msm/qbootctl` PR #8–#12（SM8550/SM8650 UEFI GPT 安全修复），并为 `caihong-slot` 增加 `onlymykazari` `PARTLABEL=userdata` 防误切护栏。
* **`cbd8a06` / `f5f4d57`** — 完成仓库结构整理、PM8550 手电筒（12.5mA/step + Qt6 GUI）、Pogo 动态输入分离、NT36532 144Hz 支持及全套中英文/部署文档初版。
