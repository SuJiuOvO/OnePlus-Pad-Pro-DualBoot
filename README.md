# OnePlus Pad Pro (caihong) Dual Boot

> 🌐 **简体中文** | [English](README.en.md)
>
> 一加平板 Pro（型号 `OPD2404` / 代号 `caihong`，高通 SM8650 骁龙 8 Gen 3）的 **ColorOS Android (Slot A) + 主线 Linux 7.4 (`caihong-v7.4`) Ubuntu 24.04 LTS ARM64 KDE Plasma Wayland (Slot B)** 裸机双系统完整工程套件。
>
> *Bare-metal dual-boot engineering suite for OnePlus Pad Pro (`OPD2404` / SM8650): Stock ColorOS Android (Slot A) + Mainline Linux 7.4 Ubuntu 24.04 LTS KDE Plasma Wayland (Slot B). See [README.en.md](README.en.md) for English documentation.*

这个仓库解决的问题是：**在不破坏原版 ColorOS、不使用虚拟机的前提下，让一加平板 Pro 实现原汁原味的原厂安卓与完整桌面级 Ubuntu 24.04 双系统独立共存**，并针对真实平板硬件与日常使用中的顽固 Bug（手电筒 `0x49` 故障、SM8650/NT36532E DSC 1.2 参数失配导致的高对比文字花屏与滚动闪烁、切频 `vblank timeout`、以及磁吸键盘与手写笔伪 HID 键盘干扰虚拟键盘和输入法切换）做了系统级内核与用户态适配。

---

## ⚠️ 适用设备与风险提示

- **仅限机型**：OnePlus Pad Pro / 一加平板 Pro（`OPD2404`，SM8650，`caihong`）。**请勿直接刷入其他平板或手机。**
- **前置要求**：已解锁 Bootloader，且 Android 端已获取 Root 权限（Magisk / KernelSU / APatch）。
- **操作风险**：涉及 `parted` 修改 UFS `userdata` 分区与刷写 `boot_b` / `dtbo_b`；虽然方案保留原 Slot A 系统分区，但修改分区表仍有数据丢失风险，**务必在动手前完整备份重要个人数据及原厂分区镜像**。

---

## 一、 双系统是如何工作的？（架构原理）

高通 SM8650 设备天然支持 **A/B 双启动槽位**。本方案利用两个槽位彻底隔离两个操作系统，互不抢占存储和内核：

```mermaid
flowchart LR
    UFS["内置 UFS 4.0 存储 (/dev/block/sda)"] --> SlotA["Slot A (boot_a + dtbo_a)"]
    UFS --> SlotB["Slot B (boot_b, 清空 dtbo_b)"]
    SlotA --> UserData["userdata 分区 -> ColorOS Android"]
    SlotB --> LinuxPart["PARTLABEL=linux 分区 -> Ubuntu 24.04 KDE"]

    UserData -- "CaihongSwitcher.apk (qbootctl)" --> SwitchB["切换激活 Slot B 重启"]
    LinuxPart -- "sudo caihong-slot android --reboot / 桌面快捷方式" --> SwitchA["切换激活 Slot A 重启"]
    Fastboot["电脑 Fastboot (switch_to_*.bat)"] --> SlotA
    Fastboot --> SlotB
```

- **Slot A（Android）**：保持原版 `boot_a`、`dtbo_a`、`super` 与缩容后的 `userdata` 不变，ColorOS 照常启动与使用。
- **Slot B（Ubuntu）**：在 `boot_b` 写入集成了 `sm8650-oneplus-caihong.dtb` 的主线 Linux 7.4（`caihong-v7.4`）内核，擦除 `dtbo_b` 防止安卓 DTBO 覆盖主线设备树；内核启动参数指定 `root=PARTLABEL=linux`，直接挂载你在磁盘末尾划出的 `linux` 分区运行完整 KDE Plasma Wayland。

---

## 二、 功能适配清单与仓库内含修复

| 模块 | 状态与技术细节 | 对应代码/脚本/补丁 |
| :--- | :--- | :--- |
| **显示与高刷** | 3000×2120 屏幕支持 30/48/50/60/90/120/144Hz（默认 120Hz）；对齐 SM8650 DPU 与 NT36532E **DSC 1.2 RC 参数**（`DRM_DSC_1_2_444`、`first_line_bpg_offset=13` 及 OEM `0x91`/`0x92` 寄存器）根治高对比文字/滚动花屏，移除误写的 `msleep(64)` 消除切频 `vblank timeout`；同时移除 `MIPI_DSI_CLOCK_NON_CONTINUOUS` 并叠加 ROCKNIX `msm_gem` 锁修复与 DPU RPM 保护 | [0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch](scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch)、[patch_nt36532_144hz.py](scripts/patch_nt36532_144hz.py)、[scripts/patches/](scripts/patches) |
| **触控、手写笔与电源** | Novatek NT36532E 触控 + 官方手写笔（**120Hz / 60Hz / 30Hz** 档位支持手写笔触控，与 ColorOS / TDDI `0xB2=0x91, 0xB3=0x40` 硬件时序一致）、上游 `caihong-ssc` 自动亮度、上游 `power-profiles-daemon` (`qcom_cpufreq`) 性能档位、`caihong-perf-tune` + zstd zram 与按键息屏策略 | [install_caihong_ubuntu_tools.sh](scripts/install_caihong_ubuntu_tools.sh)、[build_ubuntu24_kde_clean.sh](scripts/build_ubuntu24_kde_clean.sh) |
| **输入法与虚拟键盘** | 内核仅在真机磁吸键盘接入时才创建键盘/触控板设备；`caihong-im-auto` 监听实体 QWERTY 键盘热插拔（并自动过滤 `OnePlus Pencil Pro Keyboard` 等手写笔蓝牙伪键盘），在 **Maliit 虚拟键盘** 与 **Fcitx5 Wayland 拼音** 间自动切换，并集成 `buiduytan96` KWin `waitForFinished` 30s 假死破除看门狗 | [oneplus-pogo-dynamic-input.patch](scripts/patches/oneplus-pogo-dynamic-input.patch)、[caihong-im-auto](scripts/rootfs_overlay/usr/local/bin/caihong-im-auto) |
| **后置手电筒** | 修正 PM8550 4CH Torch 步进电流为 `12.5mA/step`（消除 `0x49` 故障）；脚本优先控制 `yellow:flash-0` sysfs 并配有 Qt6 亮度控制界面 | [leds-qcom-flash-pm8550-torch-ires.patch](scripts/patches/leds-qcom-flash-pm8550-torch-ires.patch)、[caihong-flashlight](scripts/rootfs_overlay/usr/local/sbin/caihong-flashlight)、[main.cpp](scripts/caihong_flashlight_gui/main.cpp) |
| **相机与视频硬解** | 前后摄像头硬件 ISP (`libcamera 0.7.2` + `qcam`)、高通 Iris VA-API 硬件加速与 BPS striping 过滤补丁 | [libcamera-bps-striping-filter.patch](scripts/patches/libcamera-bps-striping-filter.patch)、[deploy/packages/](deploy/packages) |
| **Wi-Fi / 蓝牙 / ADB** | 上游 `v7.4` WCN7850 5GHz 修复 + UFS 3.1 `OCS=4` 修复、`btmgmt` FIFO 封装防 systemd 卡死、NVRAM MAC 读写、开机 USB ADB 与 SSH | [patch_hardware_mac_btmgmt.py](scripts/patch_hardware_mac_btmgmt.py) |
| **双系统互切（安全加固）** | Android 端 Jetpack Compose App 与 Linux 端共用集成 **`linux-msm/qbootctl` PR #8–#12**（SM8550/SM8650 Type GUID 修复、多 LUN UEFI GPT 校验与断电安全提交）的 `qbootctl`；Linux 端 `caihong-slot` 带 `PARTLABEL=userdata` 防误切护栏 | [android_switcher/](android_switcher)、[caihong-slot](scripts/rootfs_overlay/usr/local/sbin/caihong-slot)、[deploy/](deploy) |

---

## 三、 仓库目录导览

```text
├── .github/workflows/                 # GitHub Actions 自动化验证与 ARM64 云端构建（APK / Kernel / RootFS）
├── CHANGELOG.md / CHANGELOG.en.md     # 变更日志与近期工程实机验证记录（中/英双语）
├── NOTICE                             # 第三方开源组件与社区补丁署名清单
├── README.md / README.en.md           # 项目概览、使用教程与排错指南（中/英双语）
├── docs/
│   ├── BUILD_FROM_SOURCE.md (.en.md)  # 开发者文档：主机环境、内核编译与 RootFS 从零复现完整步骤
│   └── UPSTREAM_DOWNSTREAM_NOTES.md (.en.md) # 上游回馈候选（PR 评估池）与下游社区排坑/复用备忘
├── android_switcher/                  # Android 端切系统 App 源码 (Kotlin Compose + JNI qbootctl)
│   ├── README.md / README.en.md       # 切换器原理与编译说明（中/英双语）
│   ├── build_qbootctl.ps1             # 使用 Android NDK 编译 libqbootctl.so
│   └── app/src/main/cpp/              # 集成 PR #8-#12 SM8550/SM8650 GPT 安全校验的 qbootctl C 源码
├── deploy/                            # 刷机脚本、分区指引与轻量化辅助工具
│   ├── README.md / README.en.md       # 部署目录清单、大镜像说明与默认账号信息（中/英双语）
│   ├── 00_repartition_guide.md (.en.md) # 无损缩容 userdata 并划出 linux 分区教程
│   ├── 02_flash_ubuntu_dualboot.bat   # Windows Fastboot 一键刷入 Ubuntu 到 Slot B
│   ├── switch_to_android.bat          # Fastboot 切回 Slot A (Android)
│   ├── switch_to_ubuntu.bat           # Fastboot 切回 Slot B (Ubuntu)
│   ├── CaihongSwitcher.apk            # 预编译好的 Android 切换器安装包
│   ├── vbmeta_disabled_b.img          # Slot B 禁用 AVB 验证镜像
│   ├── tools/qbootctl                 # 预编译 ARM64 通用槽位切换工具（同步集成 PR #8-#12）
│   └── packages/                      # 预编译 libcamera、Iris VA-API 与 Qt6 手电筒 GUI
└── scripts/                           # 内核、RootFS 构建与校验脚本集合
    ├── clone_and_inspect_kernel.sh    # 拉取上游 Osilvfe/linux (默认 caihong-v7.4) 与 mkbootimg
    ├── build_kernel_snapd.sh          # 应用补丁、编译内核与模块包并输出 deploy/boot/caihong-boot-linux.img
    ├── verify_and_sync_kernel.sh      # 校验新编译 boot 镜像并同步模块至 RootFS 缓存
    ├── install_caihong_ubuntu_tools.sh # 编译安装 qbootctl、nvram-mac、npu-info 与 qcom_cpufreq PPD
    ├── build_ubuntu24_kde_clean.sh    # 无需 arch.raw.img，直接消费上游源构建 Ubuntu 24.04 KDE 镜像
    ├── fast_pack_and_verify.sh        # 增量同步配置并快速重打包验证 RootFS 镜像
    ├── verify_ubuntu_kde_rootfs.sh    # RootFS 完整性、CRLF、PPD、IM 看门狗与 sparse 元数据块自检
    ├── fix_sparse_zero_metadata.py    # 修正 Android sparse ext4 元数据块（防刷机后挂载损坏）
    ├── patch_nt36532_144hz.py         # 内核 NT36532 屏幕 144Hz 补丁脚本
    ├── patch_hardware_mac_btmgmt.py   # 修复 BlueZ 5.72 btmgmt 在 systemd 下阻塞的问题
    ├── caihong_flashlight_gui/        # Qt6 手电筒图形界面源码 (main.cpp)
    ├── rootfs_overlay/                # 覆盖写入 RootFS 的定制工具（flashlight / im-auto / slot guard）
    ├── tests/                         # Python 单元测试（test_caihong_im_auto.py / test_fix_sparse_zero_metadata.py）
    └── patches/                       # 内核与用户态补丁集合（DRM/DPU/DSC 1.2/高刷/闪光灯/磁吸键盘/libcamera）
```

> 说明：由于 GitHub 单文件限制（100 MB），数 GB 级的系统刷机镜像未放入 Git 源码树中，请直接前往本仓库 **[GitHub Releases](https://github.com/SuJiuOvO/OnePlus-Pad-Pro-DualBoot/releases)** 下载预构建好的完整刷机包（免编译，开箱即刷），或按 [docs/BUILD_FROM_SOURCE.md](docs/BUILD_FROM_SOURCE.md) 自行从零编译。

---

## 四、 使用教程（从零上手流程）

### 步骤 1：准备刷机镜像与备份原厂分区

1. 在电脑端确保已安装 Android Platform Tools（`adb` / `fastboot`）与高通/一加 Fastboot 驱动。
2. 备份设备原厂分区（至少保留 `boot_b`、`dtbo_b`、`vbmeta_a`、`vbmeta_b`），具体命令见 [deploy/README.md](deploy/README.md)。
3. 前往 **[GitHub Releases](https://github.com/SuJiuOvO/OnePlus-Pad-Pro-DualBoot/releases)** 下载预构建好的核心镜像放到 `deploy/` 对应目录（无需手动编译；如需自行编译请见 [docs/BUILD_FROM_SOURCE.md](docs/BUILD_FROM_SOURCE.md)）：
   - `deploy/boot/caihong-boot-linux.img`
   - `deploy/rootfs/caihong-ubuntu24-rootfs.ext4.sparse.img.tar.zst`（或已解压的 `.ext4.sparse.img`；Windows 刷机脚本会自动调用系统内置 `tar` 解压）

### 步骤 2：在 UFS 上划出 `linux` 分区

严格按照 [deploy/00_repartition_guide.md](deploy/00_repartition_guide.md) 使用 `parted /dev/block/sda` 将末尾的 `userdata` 缩容（例如划出 64GB），在末尾新建名为 **`linux`** 的 `ext4` 分区。

### 步骤 3：进入 Fastboot 一键刷写并启动 Ubuntu

平板执行 `adb reboot bootloader` 进入 Fastboot 后，在 Windows 上双击（或在终端）运行：

```bat
cd deploy
02_flash_ubuntu_dualboot.bat
```

脚本会自动执行：
1. 擦除 `dtbo_b`
2. 刷入 `deploy/boot/caihong-boot-linux.img` 到 `boot_b`
3. 刷入 `deploy/rootfs/caihong-ubuntu24-rootfs.ext4.sparse.img` 到 `linux` 分区
4. 切换活动槽位到 Slot B 并重启进入 Ubuntu 24.04 KDE

> 首次启动默认账户：`ubuntu` / 密码 `ubuntu`（具备免密 `sudo` 权限），`root` / 密码 `root`，默认主机名 `OnePlus-Pad-Pro`。首次启动阶段系统会自动将 `linux` 分区文件系统扩容至分区完整容量。

### 步骤 4：安装 Android 切换器实现随时互切

切回 Android 后，将切换器安装到 ColorOS 并授予 Root 权限：

```bat
adb install deploy\CaihongSwitcher.apk
```

之后双系统的日常切换闭环如下：
- **在 Android 里切去 Ubuntu**：打开 **CaihongSwitcher** -> 点击切换到 **Slot B** 并重启。
- **在 Ubuntu 里切回 Android**：点击桌面 **“切换到 Android”** 图标，或终端运行 `sudo caihong-slot android --reboot`。
- **救砖/电脑手动切槽**：进入 Fastboot 后直接运行 `deploy/switch_to_android.bat` 或 `deploy/switch_to_ubuntu.bat`。

---

## 五、 常见故障排错（FAQ）

<details>
<summary><b>1. 刷完后卡开机、黑屏或提示启动校验失败如何救回 Android？</b></summary>

长按电源键 + 音量下键强制重启进入 Fastboot 模式，执行：
```bat
fastboot --set-active=a
fastboot reboot
```
或直接运行 `deploy\switch_to_android.bat` 即可安全回到原版 ColorOS。如确定要启动 Slot B 但遇到 AVB 验证报错，可在 Fastboot 中补刷 `deploy\vbmeta_disabled_b.img`：
```bat
fastboot --disable-verity --disable-verification flash vbmeta_b deploy\vbmeta_disabled_b.img
```
</details>

<details>
<summary><b>2. 为什么不能直接用普通 `img2simg` 生成 sparse 镜像刷写 `linux` 分区？</b></summary>

一加/高通 Bootloader 在不预先 `fastboot erase linux` 时直接刷写 Android sparse 镜像，可能会跳过 `CHUNK_TYPE_FILL(0)` 和 `DONT_CARE` 块，导致磁盘残留旧数据时出现 ext4 元数据校验错误并回落 `emergency_ro` 只读挂载。本仓库在打包阶段通过 [fix_sparse_zero_metadata.py](scripts/fix_sparse_zero_metadata.py) 把涉及 superblock / 组描述符 / bitmap / inode table / journal 的元数据全部分片改写为 `CHUNK_RAW`，根除此问题。
</details>

<details>
<summary><b>3. 重启进入 Ubuntu 后手电筒、输入法或画面异常怎么办？</b></summary>

- **手电筒**：本仓库构建流程已内置 PM8550 12.5mA Torch 内核补丁和 sysfs 优先脚本；如手动从上游更新了内核或脚本，请确保重新打包并安装 `scripts/patches/leds-qcom-flash-pm8550-torch-ires.patch` 与 `scripts/rootfs_overlay/usr/local/sbin/caihong-flashlight`。
- **虚拟键盘不弹 / 拼音无法切出**：平板模式下请确认 `systemctl --user status caihong-im-auto.service` 处于 `active (running)`；该服务依赖 [oneplus-pogo-dynamic-input.patch](scripts/patches/oneplus-pogo-dynamic-input.patch) 隐藏未连接状态的虚拟 Pogo 键盘，并过滤 `OnePlus Pencil Pro Keyboard` 等手写笔蓝牙伪 HID 键盘，从而允许 KDE `maliit-keyboard` 接管触控输入并在接入实体键盘后自动切回 `fcitx5`。
- **文字花屏 / 滑动闪烁**：请确认已刷入包含 [0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch](scripts/patches/0004-drm-msm-nt36532-dsc12-rc-and-mode-switch.patch) 的内核（修复主线 `dsi_host.c` 硬编码 DSC 1.1 PRE-SCR 与 NT36532E 缺失 `0x91`/`0x92` 导致的 VESA DSC 1.2 熵解码失配），同时检查 `/etc/environment.d/90-caihong-display.conf` 中 `KWIN_DRM_PREFER_COLOR_DEPTH=24`、`FD_MESA_DEBUG=noubwc`、`WEBKIT_DISABLE_DMABUF_RENDERER=1`、`QT_QPA_PLATFORM=wayland;xcb` 及 `kwinrc` 中 `AllowTearing=false` 是否生效。
- **官方手写笔在 144Hz / 90Hz 下无反应**：属于 NT36532E TDDI 硬件时序特性——只有 **`120Hz / 60Hz / 30Hz`**（DDIC 寄存器 `0xB2=0x91, 0xB3=0x40` 的 120Hz 基频族）支持官方手写笔触控，`144Hz`（`0x00/0x00`）与 `90Hz / 50Hz / 48Hz`（`0x00/0x80`）不承载手写笔上行时序（ColorOS 原厂同样在手写笔场景锁定 120Hz/60Hz）。系统默认保持 **120Hz**，使用手写笔时切回 `120Hz` / `60Hz` / `30Hz` 即可。
</details>

---

## 六、 致谢与上游项目

- 主线内核与平台硬件适配基线：[Osilvfe/caihong-linux-rootfs](https://github.com/Osilvfe/caihong-linux-rootfs) 与 `Osilvfe/linux` (`caihong-v7.4`)
- UFS 槽位控制与 SM8550/SM8650 UEFI GPT 安全修复：[linux-msm/qbootctl](https://github.com/linux-msm/qbootctl) 及 Jure Rebernik PR #8–#12
- 社区稳定性与硬件修复参考：`Unnho/linux`（ROCKNIX `msm_gem`）、`buiduytan96`（`dpu` RPM 保护与 KWin `waitForFinished` 看门狗）、`ABC9118`（高刷连续时钟）、`onlymykazari`（单系统切槽护栏），完整清单见 [NOTICE](NOTICE)
