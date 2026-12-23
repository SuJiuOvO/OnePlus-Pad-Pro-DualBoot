#!/usr/bin/env bash
set -euo pipefail

export LC_ALL=C
export DEBIAN_FRONTEND=noninteractive

echo "===================================================================="
echo " Building Clean Pure KDE Plasma Ubuntu 24.04 Rootfs for Caihong"
echo "===================================================================="

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="${WORKSPACE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
ROOTFS_REPO="${ROOTFS_REPO:-$WORKSPACE/caihong-linux-rootfs}"
BASE_TARBALL="${BASE_TARBALL:-$WORKSPACE/deploy/rootfs/ubuntu-base-24.04.5-base-arm64.tar.gz}"
BASE_URL="${BASE_URL:-https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.5-base-arm64.tar.gz}"
UBUNTU_MIRROR="${UBUNTU_MIRROR:-http://ports.ubuntu.com/ubuntu-ports}"

KERNEL_BUILD_ROOT="${KERNEL_BUILD_ROOT:-/var/cache/caihong_kernel_build}"
MODULE_TREE="${MODULE_TREE:-$KERNEL_BUILD_ROOT/modules-current}"
MODULE_ARCHIVE="${MODULE_ARCHIVE:-$KERNEL_BUILD_ROOT/caihong-kernel-modules.tar.zst}"
ADBD_CACHE="${ADBD_CACHE:-/var/cache/caihong_adbd}"
PPD_CACHE="${PPD_CACHE:-/var/cache/caihong_ppd}"
BUILD_PPD="${BUILD_PPD:-1}"
ENABLE_S2IDLE_EXPERIMENTAL="${ENABLE_S2IDLE_EXPERIMENTAL:-0}"

OUT_DIR="${OUT_DIR:-$WORKSPACE/deploy/rootfs}"
RAW_IMG="${RAW_IMG:-/var/cache/ubuntu24_kde_raw.img}"
SPARSE_IMG="${SPARSE_IMG:-$OUT_DIR/caihong-ubuntu24-rootfs.ext4.sparse.img}"
ADB_PUBKEY="${ADB_PUBKEY:-$HOME/.android/adbkey.pub}"

ROOTFS="${ROOTFS:-/var/cache/ubuntu_kde_build}"
IMG_MNT="${IMG_MNT:-/var/cache/ubuntu_kde_mnt}"

mkdir -p "$OUT_DIR" "$(dirname "$BASE_TARBALL")" "$(dirname "$RAW_IMG")" "$IMG_MNT"

# Verify upstream caihong-linux-rootfs repository is present
if [ ! -d "$ROOTFS_REPO/firmware" ] || [ ! -d "$ROOTFS_REPO/rootfs/archlinuxarm" ]; then
    echo "ERROR: Missing upstream caihong-linux-rootfs checkout at $ROOTFS_REPO" >&2
    echo "Run: git clone https://github.com/Osilvfe/caihong-linux-rootfs.git $ROOTFS_REPO" >&2
    exit 1
fi

# Auto-fetch Ubuntu 24.04.5 ARM64 base tarball if absent
if [ ! -s "$BASE_TARBALL" ]; then
    echo "[0/10] Downloading Ubuntu 24.04.5 ARM64 base tarball..."
    curl -fsSL --retry 4 --retry-delay 3 -o "${BASE_TARBALL}.tmp" "$BASE_URL"
    mv -f "${BASE_TARBALL}.tmp" "$BASE_TARBALL"
fi

# Clean stale mounts/outputs
umount -lf /tmp/ubu_mnt 2>/dev/null || true
rm -f "$OUT_DIR/ubu_raw.img" "$OUT_DIR/caihong-ubuntu24-gnome.ext4.sparse.img"
umount -R "$ROOTFS/dev/pts" "$ROOTFS/dev" "$ROOTFS/sys" "$ROOTFS/proc" 2>/dev/null || true

if [ ! -x "$ROOTFS/usr/bin/plasmashell" ]; then
    rm -rf "$ROOTFS"
    mkdir -p "$ROOTFS"
    echo "[1/10] Extracting clean Ubuntu 24.04.5 ARM64 base tarball..."
    tar --numeric-owner -xzpf "$BASE_TARBALL" -C "$ROOTFS"
else
    echo "[1/10] Reusing existing clean Ubuntu 24.04.5 ARM64 base in $ROOTFS..."
fi

# Prepare chroot mounts
mount --bind /proc "$ROOTFS/proc"
mount --bind /sys "$ROOTFS/sys"
mount --bind /dev "$ROOTFS/dev"
mount --bind /dev/pts "$ROOTFS/dev/pts"

cleanup() {
    umount -lf "$ROOTFS/dev/pts" 2>/dev/null || true
    umount -lf "$ROOTFS/dev" 2>/dev/null || true
    umount -lf "$ROOTFS/sys" 2>/dev/null || true
    umount -lf "$ROOTFS/proc" 2>/dev/null || true
    umount -lf "$IMG_MNT" 2>/dev/null || true
}
trap cleanup EXIT

# Temporary DNS for chroot apt
rm -f "$ROOTFS/etc/resolv.conf"
cat /etc/resolv.conf > "$ROOTFS/etc/resolv.conf"

# Policy-rc.d to prevent daemons starting inside chroot
cat << 'EOF' > "$ROOTFS/usr/sbin/policy-rc.d"
#!/bin/sh
exit 101
EOF
chmod +x "$ROOTFS/usr/sbin/policy-rc.d"

# Configure ARM64 Ubuntu mirror (override via UBUNTU_MIRROR, e.g. Aliyun in China)
cat << EOF > "$ROOTFS/etc/apt/sources.list.d/ubuntu.sources"
Types: deb
URIs: $UBUNTU_MIRROR
Suites: noble noble-updates noble-backports noble-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF

apt_update_retry() {
    local try
    for try in 1 2 3 4 5; do
        if chroot "$ROOTFS" apt-get update -y -o Acquire::Retries=3 -o Acquire::http::Timeout=30; then
            return 0
        fi
        echo "[apt] update attempt $try failed; clearing lists and retrying..."
        rm -rf "$ROOTFS/var/lib/apt/lists/"*
        sleep $((try * 10))
    done
    return 1
}

apt_install_retry() {
    local try
    for try in 1 2 3 4 5; do
        if chroot "$ROOTFS" apt-get install -y --no-install-recommends \
            -o Acquire::Retries=5 -o Acquire::http::Timeout=60 "$@"; then
            return 0
        fi
        echo "[apt] install attempt $try failed; refreshing lists and retrying..."
        rm -rf "$ROOTFS/var/lib/apt/lists/"*
        chroot "$ROOTFS" apt-get update -y >/dev/null 2>&1 || true
        chroot "$ROOTFS" dpkg --configure -a >/dev/null 2>&1 || true
        sleep 15
    done
    return 1
}

if [ ! -x "$ROOTFS/usr/bin/plasmashell" ]; then
    echo "[2/10] Installing System Core, Qualcomm QMI/QRTR/ALSA-UCM, and Pure KDE Plasma Wayland..."
    apt_update_retry

    apt_install_retry \
        systemd systemd-sysv systemd-resolved systemd-timesyncd \
        udev dbus dbus-user-session dbus-x11 \
        sudo polkitd pkexec \
        kmod u-boot-tools initramfs-tools \
        iproute2 iputils-ping net-tools ethtool \
        network-manager wpasupplicant wireless-regdb hostapd dnsmasq-base iw rfkill \
        bluez bluez-tools \
        alsa-utils alsa-ucm-conf rtkit \
        pipewire pipewire-pulse pipewire-alsa wireplumber libspa-0.2-bluetooth \
        iio-sensor-proxy \
        libqmi-glib5 libqrtr-glib0 libprotobuf-c1 libbsd0 libyaml-0-2 \
        libdrm2 libdrm-freedreno1 libgbm1 \
        mesa-vulkan-drivers mesa-va-drivers libgl1-mesa-dri libegl-mesa0 libgles2 \
        vainfo vulkan-tools \
        power-profiles-daemon upower udisks2 \
        parted e2fsprogs dosfstools zstd xz-utils file psmisc lsof procps htop \
        openssh-server ca-certificates curl wget nano vim-tiny git \
        python3 python3-gi python3-dbus gir1.2-glib-2.0 \
        locales tzdata keyboard-configuration console-setup \
        fonts-noto-cjk fonts-noto-color-emoji fonts-dejavu-core \
        sddm sddm-theme-breeze \
        plasma-desktop plasma-workspace plasma-workspace-wayland \
        systemsettings kinfocenter plasma-systemmonitor \
        kwin-wayland kwin-x11 kwin-style-breeze \
        breeze breeze-icon-theme breeze-cursor-theme \
        kde-cli-tools kde-config-gtk-style kde-config-screenlocker \
        kscreen libkf5screen-bin libqt5sensors5 \
        plasma-nm plasma-pa bluedevil powerdevil \
        polkit-kde-agent-1 xdg-desktop-portal xdg-desktop-portal-kde xdg-user-dirs \
        maliit-keyboard qtvirtualkeyboard-plugin qtwayland5 layer-shell-qt \
        fcitx5 fcitx5-chinese-addons kde-config-fcitx5 \
        dolphin konsole kate kde-spectacle ark okular gwenview kcalc \
        xwayland xserver-xorg-core xserver-xorg-input-libinput \
        v4l-utils gstreamer1.0-tools gstreamer1.0-plugins-base gstreamer1.0-plugins-good \
        libgstreamer-plugins-base1.0-0 libevent-pthreads-2.1-7t64 libyuv0 libva2 \
        libqt6widgets6t64 libqt6openglwidgets6t64 qt6-wayland libdw1t64 libunwind8 \
        libnotify-bin xdg-utils
else
    echo "[2/10] Packages already installed in $ROOTFS, skipping apt-get..."
fi

# Remove Fcitx5 XDG autostart so KWin Wayland manages Maliit touch OSK cleanly without conflict
rm -f "$ROOTFS/etc/xdg/autostart/org.fcitx.Fcitx5.desktop"
chroot "$ROOTFS" apt-get clean

echo "[3/10] Installing Kernel Modules and Verified Qualcomm Firmware (zero arch.raw.img dependency)..."
mkdir -p "$ROOTFS/usr/lib/modules"
rm -rf "$ROOTFS/usr/lib/modules/"*
if [ -d "$MODULE_TREE/lib/modules" ] && [ -n "$(ls -A "$MODULE_TREE/lib/modules" 2>/dev/null)" ]; then
    rsync -aHAX --numeric-ids "$MODULE_TREE/lib/modules/" "$ROOTFS/usr/lib/modules/"
elif [ -f "$MODULE_ARCHIVE" ]; then
    tar --zstd --numeric-owner -xpf "$MODULE_ARCHIVE" -C "$ROOTFS/usr/lib/modules"
else
    echo "ERROR: No kernel modules found at MODULE_TREE=$MODULE_TREE or MODULE_ARCHIVE=$MODULE_ARCHIVE" >&2
    echo "Run scripts/build_kernel_snapd.sh first (or pass MODULE_TREE / MODULE_ARCHIVE)." >&2
    exit 1
fi

(cd "$ROOTFS_REPO/firmware" && sha256sum -c SHA256SUMS >/dev/null)
mkdir -p "$ROOTFS/usr/lib/firmware"
rsync -aHAX --numeric-ids \
    --exclude='SHA256SUMS' \
    --exclude='SOURCE.md' \
    --exclude='regulatory.db' \
    --exclude='regulatory.db.p7s' \
    "$ROOTFS_REPO/firmware/" "$ROOTFS/usr/lib/firmware/"

# Build fresh AudioReach topology if alsatplg is available on host
if command -v alsatplg >/dev/null 2>&1 && [ -x "$ROOTFS_REPO/scripts/build-caihong-audioreach-topology.sh" ]; then
    mkdir -p "$ROOTFS/usr/lib/firmware/qcom/sm8650"
    "$ROOTFS_REPO/scripts/build-caihong-audioreach-topology.sh" \
        "$ROOTFS/usr/lib/firmware/qcom/sm8650/SM8650-MTP-tplg.bin" >/dev/null
fi

echo "[4/10] Installing Caihong Platform Configs, ALSA UCM2, SSC, NPU, ADBD, and Hardened Tools..."
REPO_ARCH="$ROOTFS_REPO/rootfs/archlinuxarm"

# Copy upstream board files (ALSA UCM2, systemd units, udev rules, caihong-* scripts, sysctl, etc.)
rsync -aHAX --no-owner --no-group "$REPO_ARCH/" "$ROOTFS/"

# Copy Bluetooth late-autostart timer from upstream armada overlay if present
if [ -f "$ROOTFS_REPO/rootfs/armada/etc/systemd/system/caihong-bluetooth-late-autostart.timer" ]; then
    cp -f "$ROOTFS_REPO/rootfs/armada/etc/systemd/system/caihong-bluetooth-late-autostart.timer" \
        "$ROOTFS/etc/systemd/system/caihong-bluetooth-late-autostart.timer"
fi

# Remove GNOME-only, Plasma-6-only, and Arch-only units/assets incompatible with Ubuntu 24.04 Plasma 5.27
rm -rf \
    "$ROOTFS/etc/sudoers.d/10-alarm" \
    "$ROOTFS/usr/local/sbin/caihong-display-input" \
    "$ROOTFS/etc/systemd/user/caihong-display-input.service" \
    "$ROOTFS/etc/xdg/autostart/caihong-display-input.desktop" \
    "$ROOTFS/usr/local/sbin/caihong-lockscreen-vkbd" \
    "$ROOTFS/etc/systemd/user/caihong-lockscreen-vkbd.service" \
    "$ROOTFS/etc/systemd/user/graphical-session.target.wants/caihong-lockscreen-vkbd.service" \
    "$ROOTFS/usr/local/sbin/caihong-flashlight-panel" \
    "$ROOTFS/etc/xdg/autostart/caihong-flashlight-panel.desktop" \
    "$ROOTFS/usr/share/plasma/plasmoids/org.ahaan.flashlight" \
    "$ROOTFS/etc/systemd/system/dbus-org.freedesktop.oom1.service" \
    "$ROOTFS/etc/systemd/system/multi-user.target.wants/systemd-oomd.service" \
    "$ROOTFS/etc/systemd/system/sockets.target.wants/systemd-oomd.socket" \
    "$ROOTFS/etc/systemd/system/systemd-oomd.service.d"

# Keep experimental s2idle units disabled by default until Stage 1/2 cxsd/aosd hardware validation
if [ "$ENABLE_S2IDLE_EXPERIMENTAL" != "1" ]; then
    rm -rf \
        "$ROOTFS/etc/systemd/sleep.conf.d/10-caihong-s2idle.conf" \
        "$ROOTFS/etc/systemd/logind.conf.d/10-caihong-sleep.conf" \
        "$ROOTFS/etc/systemd/system/caihong-greeter-autosleep.service" \
        "$ROOTFS/etc/systemd/system/multi-user.target.wants/caihong-greeter-autosleep.service" \
        "$ROOTFS/etc/systemd/system/caihong-resume.service" \
        "$ROOTFS/etc/systemd/system/suspend.target.wants/caihong-resume.service" \
        "$ROOTFS/etc/systemd/system/iio-sensor-proxy.service.d/20-caihong-sleep-pause.conf" \
        "$ROOTFS/etc/systemd/user/caihong-volume-wake.service" \
        "$ROOTFS/etc/systemd/user/graphical-session.target.wants/caihong-volume-wake.service" \
        "$ROOTFS/usr/share/applications/caihong-sleep.desktop"
fi

# Install upstream Caihong SSC sensor stack (hexagonrpcd, iio-sensor-proxy, libssc.so.2, registry)
FORCE=1 "$ROOTFS_REPO/scripts/ssc/install-rootfs.sh" \
    "$ROOTFS_REPO/firmware-assets/caihong-ssc" "$ROOTFS"

# Install upstream Caihong NPU / QNN HTP runtime & FastRPC DSP binaries
"$ROOTFS_REPO/scripts/install-caihong-npu.sh" \
    "$ROOTFS_REPO/firmware-assets/caihong-npu" "$ROOTFS" lib
mkdir -p "$ROOTFS/usr/lib/aarch64-linux-gnu"
cp -a "$ROOTFS/usr/lib/libcdsprpc.so"* "$ROOTFS/usr/lib/aarch64-linux-gnu/" 2>/dev/null || true

# Install upstream SHA-256 verified Debian ARM64 ADB daemon runtime
CAIHONG_ADBD_CACHE="$ADBD_CACHE" "$ROOTFS_REPO/scripts/install-caihong-adbd.sh" "$ROOTFS"

# Build & install hardened qbootctl (PR #12), caihong-nvram-mac, caihong-npu-info, and qcom_cpufreq PPD
WORKSPACE="$WORKSPACE" ROOTFS_REPO="$ROOTFS_REPO" BUILD_PPD="$BUILD_PPD" PPD_CACHE="$PPD_CACHE" \
    bash "$WORKSPACE/scripts/install_caihong_ubuntu_tools.sh" "$ROOTFS"

# Apply repository overlay (sysfs-first flashlight, guarded caihong-slot/mark-boot, upgraded caihong-im-auto)
if [ -d "$WORKSPACE/scripts/rootfs_overlay" ]; then
    rsync -a --no-owner --no-group --exclude='__pycache__' --exclude='*.pyc' "$WORKSPACE/scripts/rootfs_overlay/" "$ROOTFS/"
fi

# Normalize line endings and executable permissions across Caihong scripts and units
find "$ROOTFS/usr/local/sbin" "$ROOTFS/usr/local/bin" "$ROOTFS/usr/local/libexec" \
    "$ROOTFS/etc/systemd/system" "$ROOTFS/etc/dbus-1/system.d" \
    -maxdepth 2 -type f -name '*caihong*' -exec sed -i 's/\r$//' {} + 2>/dev/null || true
chmod 0755 \
    "$ROOTFS/usr/local/sbin/caihong-"* \
    "$ROOTFS/usr/local/bin/caihong-im-auto" \
    "$ROOTFS/usr/local/sbin/qbootctl" 2>/dev/null || true

sed -i 's/\r$//' "$WORKSPACE/scripts/patch_hardware_mac_btmgmt.py"
python3 "$WORKSPACE/scripts/patch_hardware_mac_btmgmt.py" "$ROOTFS/usr/local/sbin/caihong-hardware-mac"

# Ensure dynamic linker finds Caihong SSC, ADBD, and NPU libraries
cat << 'EOF' > "$ROOTFS/etc/ld.so.conf.d/caihong.conf"
/usr/local/lib
/usr/local/lib/caihong-ssc
/usr/lib/caihong-adbd
/usr/lib/caihong-npu
/usr/lib/caihong-npu/qnn
/usr/lib
EOF
chroot "$ROOTFS" ldconfig

# CRITICAL FIX 3: Remove Ubuntu's /etc/alsa/state-daemon.conf so alsa-restore uses static VarFile
rm -f "$ROOTFS/etc/alsa/state-daemon.conf"

# CRITICAL FIX 4: Remove Ubuntu's default-wifi-powersave-on.conf and configure systemd-resolved DNS
rm -f "$ROOTFS/etc/NetworkManager/conf.d/default-wifi-powersave-on.conf"
ln -sf ../run/systemd/resolve/stub-resolv.conf "$ROOTFS/etc/resolv.conf"

# CRITICAL FIX 6: Install UDisks2 ignore rule for Android partitions WITHOUT ENV{SYSTEMD_READY}="0"
cat << 'EOF' > "$ROOTFS/etc/udev/rules.d/80-caihong-android-udisks.rules"
# Hide Android UFS partitions from Dolphin/UDisks2 while keeping systemd device units active for NVRAM MAC reading
SUBSYSTEM=="block", KERNEL=="sd[a-f]*", ENV{ID_PART_ENTRY_NAME}!="linux", ENV{UDISKS_IGNORE}="1", ENV{UDISKS_PRESENTATION_HIDE}="1"
SUBSYSTEM=="block", KERNEL=="dm-*", ENV{UDISKS_IGNORE}="1", ENV{UDISKS_PRESENTATION_HIDE}="1"
SUBSYSTEM=="block", KERNEL=="loop*", ENV{UDISKS_IGNORE}="1", ENV{UDISKS_PRESENTATION_HIDE}="1"
EOF

echo "[5/10] Creating User 'ubuntu' and Adapting KDE Scripts (alarm -> ubuntu)..."
for grp in sudo wheel video render audio input bluetooth netdev plugdev adm lp; do
    chroot "$ROOTFS" groupadd -f "$grp"
done

if ! chroot "$ROOTFS" id -u ubuntu >/dev/null 2>&1; then
    chroot "$ROOTFS" useradd -m -u 1000 -s /bin/bash -G sudo,wheel,video,render,audio,input,bluetooth,netdev,plugdev,adm ubuntu
fi
echo "ubuntu:ubuntu" | chroot "$ROOTFS" chpasswd
echo "root:root" | chroot "$ROOTFS" chpasswd

cat << 'EOF' > "$ROOTFS/etc/sudoers.d/90-ubuntu"
ubuntu ALL=(ALL:ALL) NOPASSWD: ALL
%wheel ALL=(ALL:ALL) NOPASSWD: ALL
EOF
chmod 440 "$ROOTFS/etc/sudoers.d/90-ubuntu"

mkdir -p "$ROOTFS/etc/polkit-1/rules.d"
cat << 'EOF' > "$ROOTFS/etc/polkit-1/rules.d/50-caihong-ubuntu.rules"
polkit.addRule(function(action, subject) {
    if (subject.isInGroup("sudo") || subject.isInGroup("wheel") || subject.user == "ubuntu") {
        return polkit.Result.YES;
    }
});
EOF

# Rewrite 'alarm' -> 'ubuntu' in Caihong KDE & ADB scripts/services, and fix Ubuntu /usr/sbin paths
sed -i \
    -e 's#/home/alarm#/home/ubuntu#g' \
    -e 's/machine=alarm@/machine=ubuntu@/g' \
    -e 's/-o alarm -g alarm/-o ubuntu -g ubuntu/g' \
    -e 's/chown alarm:alarm/chown ubuntu:ubuntu/g' \
    -e 's/alarm user/ubuntu user/g' \
    -e 's/^User=alarm$/User=ubuntu/' \
    -e 's/^Group=alarm$/Group=ubuntu/' \
    -e 's/^Environment=ADBD_USER=alarm$/Environment=ADBD_USER=ubuntu/' \
    "$ROOTFS/etc/systemd/system/caihong-clean-pogo-kde.service" \
    "$ROOTFS/usr/local/sbin/caihong-clean-pogo-kde" \
    "$ROOTFS/etc/systemd/system/caihong-fix-kwin-brightness.service" \
    "$ROOTFS/usr/local/sbin/caihong-fix-kwin-brightness" \
    "$ROOTFS/etc/systemd/system/caihong-adbd.service.d/20-user.conf"

sed -i 's#/usr/bin/resize2fs#/usr/sbin/resize2fs#g' \
    "$ROOTFS/etc/systemd/system/caihong-grow-rootfs.service"
sed -i \
    -e 's#/usr/bin/hostapd#/usr/sbin/hostapd#g' \
    -e 's#/usr/bin/dnsmasq#/usr/sbin/dnsmasq#g' \
    "$ROOTFS/etc/systemd/system/caihong-hotspot.service"

# Remove PowerDevil keyboard brightness plugin in both Qt5 and Qt6 paths
rm -f "$ROOTFS/usr/lib/qt6/plugins/powerdevil/action/powerdevil_keyboardbrightnesscontrolaction.so" \
      "$ROOTFS/usr/lib/aarch64-linux-gnu/qt5/plugins/powerdevil/action/powerdevil_keyboardbrightnesscontrolaction.so" 2>/dev/null || true

# Configure persistent regulatory domain at module, boot, udev, and NM levels so ath12k keeps 5GHz active scan
mkdir -p "$ROOTFS/etc/modprobe.d" "$ROOTFS/etc/NetworkManager/dispatcher.d"
cat << 'EOF' > "$ROOTFS/etc/modprobe.d/caihong-wifi.conf"
options cfg80211 ieee80211_regdom=US
EOF
chmod 644 "$ROOTFS/etc/modprobe.d/caihong-wifi.conf"

cat << 'EOF' > "$ROOTFS/usr/local/sbin/caihong-wifi-regdom"
#!/bin/sh
set -u

COUNTRY="${CAIHONG_WIFI_COUNTRY:-US}"

phy_has_country() {
    iw reg get 2>/dev/null | awk -v c="$COUNTRY" '
        /^phy#[0-9]+/ { in_phy = 1; next }
        in_phy && $1 == "country" {
            code = $2
            sub(/:$/, "", code)
            if (code == c) found = 1
            in_phy = 0
        }
        END { exit(found ? 0 : 1) }
    '
}

if [ "${1:-}" = "--wait" ]; then
    i=0
    while [ "$i" -lt 50 ]; do
        for p in /sys/class/ieee80211/phy*; do
            [ -e "$p" ] && break 2
        done
        sleep 0.1
        i=$((i + 1))
    done

    iw reg set "$COUNTRY" >/dev/null 2>&1 || true
    i=0
    while [ "$i" -lt 30 ]; do
        if phy_has_country; then
            exit 0
        fi
        [ "$((i % 5))" -eq 0 ] && iw reg set "$COUNTRY" >/dev/null 2>&1 || true
        sleep 0.1
        i=$((i + 1))
    done
    exit 0
fi

exec iw reg set "$COUNTRY"
EOF
chmod 755 "$ROOTFS/usr/local/sbin/caihong-wifi-regdom"

cat << 'EOF' > "$ROOTFS/etc/systemd/system/caihong-wifi-regdom.service"
[Unit]
Description=Set Caihong Wi-Fi regulatory domain for 5GHz support
DefaultDependencies=no
After=systemd-modules-load.service systemd-udev-settle.service
Before=NetworkManager.service wpa_supplicant.service
Wants=systemd-udev-settle.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/caihong-wifi-regdom --wait

[Install]
WantedBy=multi-user.target
EOF

cat << 'EOF' > "$ROOTFS/etc/udev/rules.d/81-caihong-wifi-regdom.rules"
ACTION=="add", SUBSYSTEM=="ieee80211", RUN+="/usr/local/sbin/caihong-wifi-regdom"
EOF
chmod 644 "$ROOTFS/etc/systemd/system/caihong-wifi-regdom.service" "$ROOTFS/etc/udev/rules.d/81-caihong-wifi-regdom.rules"

cat << 'EOF' > "$ROOTFS/etc/NetworkManager/dispatcher.d/10-caihong-wifi-regdom"
#!/bin/sh
case "${2:-}" in
    pre-up|up|connectivity-change)
        if iw reg get 2>/dev/null | grep -q 'country 00:'; then
            /usr/local/sbin/caihong-wifi-regdom >/dev/null 2>&1 || true
        fi
        ;;
esac
exit 0
EOF
chmod 755 "$ROOTFS/etc/NetworkManager/dispatcher.d/10-caihong-wifi-regdom"

echo "[6/10] Configuring KDE Plasma 5.27 Wayland, SDDM, Touch OSK, and 200% Display Scaling..."
chroot "$ROOTFS" locale-gen en_US.UTF-8 zh_CN.UTF-8
cat << 'EOF' > "$ROOTFS/etc/default/locale"
LANG=zh_CN.UTF-8
LANGUAGE=zh_CN:zh:en_US:en
EOF
ln -sf /usr/share/zoneinfo/Asia/Shanghai "$ROOTFS/etc/localtime"
echo "OnePlus-Pad-Pro" > "$ROOTFS/etc/hostname"
cat << 'EOF' > "$ROOTFS/etc/hosts"
127.0.0.1   localhost
127.0.1.1   OnePlus-Pad-Pro
::1         localhost ip6-localhost ip6-loopback
EOF

mkdir -p "$ROOTFS/etc/sddm.conf.d"
cat << 'EOF' > "$ROOTFS/etc/sddm.conf.d/caihong-kde.conf"
[Autologin]
User=ubuntu
Session=plasmawayland.desktop
Relogin=false

[General]
InputMethod=qtvirtualkeyboard

[Wayland]
EnableHiDPI=true

[X11]
EnableHiDPI=true
EOF

UBU_CONFIG="$ROOTFS/home/ubuntu/.config"
mkdir -p "$UBU_CONFIG" "$ROOTFS/home/ubuntu/Desktop"

# 1) kwinrc: Enable Maliit Touch On-Screen Keyboard on Wayland, disable tearing, + 200% Xwayland scaling
cat << 'EOF' > "$UBU_CONFIG/kwinrc"
[Compositing]
AllowTearing=false

[Wayland]
InputMethod[$e]=/usr/share/applications/com.github.maliit.keyboard.desktop
VirtualKeyboardEnabled=true

[Xwayland]
Scale=2

[Windows]
BorderlessMaximizedWindows=false
Placement=Centered
EOF

# 1b) Linear 8-bit display workarounds (avoid AR30/UBWC text corruption & WebKit DMABUF flicker) + native Wayland IME
mkdir -p "$ROOTFS/etc/environment.d" "$UBU_CONFIG/environment.d" "$UBU_CONFIG/plasma-workspace/env" \
    "$ROOTFS/etc/systemd/user/plasma-workspace-wayland.target.wants" \
    "$ROOTFS/etc/systemd/user/graphical-session.target.wants"
cat << 'EOF' > "$ROOTFS/etc/environment.d/90-caihong-display.conf"
KWIN_DRM_PREFER_COLOR_DEPTH=24
FD_MESA_DEBUG=noubwc
ELECTRON_OZONE_PLATFORM_HINT=auto
WEBKIT_DISABLE_DMABUF_RENDERER=1
QT_QPA_PLATFORM=wayland;xcb
EOF
cat << 'EOF' > "$UBU_CONFIG/environment.d/10-fcitx5.conf"
XMODIFIERS=@im=fcitx
ELECTRON_OZONE_PLATFORM_HINT=auto
WEBKIT_DISABLE_DMABUF_RENDERER=1
KWIN_DRM_PREFER_COLOR_DEPTH=24
FD_MESA_DEBUG=noubwc
QT_QPA_PLATFORM=wayland;xcb
EOF
cat << 'EOF' > "$UBU_CONFIG/plasma-workspace/env/fcitx5.sh"
#!/bin/sh
unset GTK_IM_MODULE
unset QT_IM_MODULE
export XMODIFIERS=@im=fcitx
export ELECTRON_OZONE_PLATFORM_HINT=auto
export WEBKIT_DISABLE_DMABUF_RENDERER=1
export KWIN_DRM_PREFER_COLOR_DEPTH=24
export FD_MESA_DEBUG=noubwc
export QT_QPA_PLATFORM="wayland;xcb"
EOF
chmod 0644 "$ROOTFS/etc/environment.d/90-caihong-display.conf" "$UBU_CONFIG/environment.d/10-fcitx5.conf" "$UBU_CONFIG/plasma-workspace/env/fcitx5.sh"

for flags_file in chrome-flags.conf code-flags.conf electron-flags.conf antigravity-flags.conf; do
    cat << 'EOF' > "$UBU_CONFIG/$flags_file"
--ozone-platform-hint=auto
--enable-wayland-ime
--wayland-text-input-version=3
EOF
done

# 1c) caihong-im-auto user service (binary installed from scripts/rootfs_overlay/usr/local/bin/caihong-im-auto)
cat << 'EOF' > "$ROOTFS/etc/systemd/user/caihong-im-auto.service"
[Unit]
Description=Auto switch KWin InputMethod between Maliit OSK and Fcitx5
PartOf=graphical-session.target
After=plasma-kwin_wayland.service

[Service]
Type=simple
ExecStart=/usr/local/bin/caihong-im-auto
Restart=on-failure
RestartSec=2

[Install]
WantedBy=plasma-workspace-wayland.target
EOF
chmod 0644 "$ROOTFS/etc/systemd/user/caihong-im-auto.service"
ln -sf ../caihong-im-auto.service "$ROOTFS/etc/systemd/user/plasma-workspace-wayland.target.wants/caihong-im-auto.service"
ln -sf ../caihong-im-auto.service "$ROOTFS/etc/systemd/user/graphical-session.target.wants/caihong-im-auto.service"

# 2) kcminputrc: Touchpad natural scrolling and tap-to-click for OnePlus Smart Keyboard
cat << 'EOF' > "$UBU_CONFIG/kcminputrc"
[Libinput][10462][51332][OnePlus Smart Keyboard]
NaturalScroll=true
TapToClick=true
EOF

# 3) kscreenlockerrc: Disable auto screen lock so tablet never traps touch input
cat << 'EOF' > "$UBU_CONFIG/kscreenlockerrc"
[Daemon]
Autolock=false
LockOnResume=false
Timeout=0
EOF

# 4) baloofilerc: Disable background file indexer to prevent I/O spikes
cat << 'EOF' > "$UBU_CONFIG/baloofilerc"
[Basic Settings]
Indexing-Enabled=false
EOF

# 5) powermanagementprofilesrc: Turn off screen on power button press and prevent deep suspend on idle
cat << 'EOF' > "$UBU_CONFIG/powermanagementprofilesrc"
[AC][DPMSControl]
idleTime=600
lockBeforeTurnOff=0

[AC][HandleButtonEvents]
lidAction=1
powerButtonAction=64
powerDownAction=16
triggerLidActionWhenExternalMonitorPresent=false

[Battery][DPMSControl]
idleTime=300
lockBeforeTurnOff=0

[Battery][HandleButtonEvents]
lidAction=1
powerButtonAction=64
powerDownAction=16
triggerLidActionWhenExternalMonitorPresent=false

[LowBattery][DPMSControl]
idleTime=120
lockBeforeTurnOff=0

[LowBattery][HandleButtonEvents]
lidAction=1
powerButtonAction=64
powerDownAction=16
triggerLidActionWhenExternalMonitorPresent=false
EOF

# 5b) kwalletrc & plasma-nm: Disable KDE Wallet prompts and store Wi-Fi credentials system-wide
cat << 'EOF' > "$ROOTFS/etc/xdg/kwalletrc"
[Wallet]
Enabled=false
First Use=false
EOF
cat << 'EOF' > "$ROOTFS/etc/xdg/plasma-nm"
[General]
SystemConnectionsByDefault=true
EOF
chmod 644 "$ROOTFS/etc/xdg/kwalletrc" "$ROOTFS/etc/xdg/plasma-nm"
cp -f "$ROOTFS/etc/xdg/kwalletrc" "$UBU_CONFIG/kwalletrc"
cp -f "$ROOTFS/etc/xdg/plasma-nm" "$UBU_CONFIG/plasma-nm"
chmod 600 "$UBU_CONFIG/kwalletrc"
chmod 644 "$UBU_CONFIG/plasma-nm"

# 5c) KScreen control files: Allow auto-rotation even when Pogo keyboard detaches/attaches
mkdir -p "$ROOTFS/home/ubuntu/.local/share/kscreen/control/configs" "$ROOTFS/home/ubuntu/.local/share/kscreen/control/outputs"
cat << 'EOF' > "$ROOTFS/home/ubuntu/.local/share/kscreen/control/configs/b5350822fc24a835e633b5bf90f2b56d"
{
    "outputs": [
        {
            "autorotate": true,
            "autorotate-tablet-only": false,
            "id": "b5350822fc24a835e633b5bf90f2b56d",
            "metadata": {
                "name": "DSI-1"
            }
        }
    ]
}
EOF
cat << 'EOF' > "$ROOTFS/home/ubuntu/.local/share/kscreen/control/outputs/b5350822fc24a835e633b5bf90f2b56d"
{
    "outputs": [
        {
            "autorotate": true,
            "autorotate-tablet-only": false,
            "id": "b5350822fc24a835e633b5bf90f2b56d",
            "metadata": {
                "name": "DSI-1"
            }
        }
    ]
}
EOF

# 6) First-login KScreen 200% scaling & landscape initialization script for Plasma 5.27 Wayland
cat << 'EOF' > "$ROOTFS/usr/local/bin/caihong-kde-firstboot-scale"
#!/bin/sh
MARKER="$HOME/.config/caihong-kde-scale-done"
if [ -f "$MARKER" ]; then
    exit 0
fi
for i in 1 2 3 4 5; do
    if kscreen-doctor -o 2>/dev/null | grep -q "DSI-1"; then
        kscreen-doctor output.DSI-1.scale.2 >/dev/null 2>&1 || true
        touch "$MARKER"
        exit 0
    fi
    sleep 1
done
EOF
chmod 755 "$ROOTFS/usr/local/bin/caihong-kde-firstboot-scale"

mkdir -p "$ROOTFS/etc/xdg/autostart"
cat << 'EOF' > "$ROOTFS/etc/xdg/autostart/caihong-kde-firstboot-scale.desktop"
[Desktop Entry]
Type=Application
Name=Caihong KDE Initial HiDPI Scale
Exec=/usr/local/bin/caihong-kde-firstboot-scale
OnlyShowIn=KDE;
X-KDE-StartupNotify=false
NoDisplay=true
EOF

# Run caihong-fix-kwin-brightness once during build so kwinoutputconfig.json is pre-populated
chroot "$ROOTFS" /usr/local/sbin/caihong-fix-kwin-brightness || true

cp -a "$ROOTFS/usr/share/applications/caihong-switch-to-android.desktop" "$ROOTFS/home/ubuntu/Desktop/"
chmod +x "$ROOTFS/home/ubuntu/Desktop/caihong-switch-to-android.desktop"
chroot "$ROOTFS" chown -R ubuntu:ubuntu /home/ubuntu

echo "[7/10] Configuring fstab, USB ADB Debugging Key, and Systemd Services..."
cat << 'EOF' > "$ROOTFS/etc/fstab"
# <file system>   <mount point>   <type>  <options>                        <dump> <pass>
PARTLABEL=linux   /               ext4    defaults,noatime,errors=remount-ro 0      1
EOF

mkdir -p "$ROOTFS/data/misc/adb" "$ROOTFS/root/.android" "$ROOTFS/home/ubuntu/.android"
if [ -n "$ADB_PUBKEY" ] && [ -f "$ADB_PUBKEY" ]; then
    cat "$ADB_PUBKEY" > "$ROOTFS/data/misc/adb/adb_keys"
    cat "$ADB_PUBKEY" > "$ROOTFS/home/ubuntu/.android/adb_keys"
    cat "$ADB_PUBKEY" > "$ROOTFS/root/.android/adbkey.pub"
    sed -i 's/\r$//' "$ROOTFS/data/misc/adb/adb_keys" "$ROOTFS/home/ubuntu/.android/adb_keys" "$ROOTFS/root/.android/adbkey.pub"
    chmod 600 "$ROOTFS/data/misc/adb/adb_keys" "$ROOTFS/home/ubuntu/.android/adb_keys" "$ROOTFS/root/.android/adbkey.pub"
    chroot "$ROOTFS" chown -R ubuntu:ubuntu /home/ubuntu/.android
fi

chmod 644 "$ROOTFS/etc/systemd/system/"*.service "$ROOTFS/etc/systemd/system/"*.timer 2>/dev/null || true

chroot "$ROOTFS" systemctl enable \
    sddm.service \
    NetworkManager.service \
    systemd-resolved.service \
    bluetooth.service \
    upower.service \
    power-profiles-daemon.service \
    udisks2.service \
    rtkit-daemon.service \
    iio-sensor-proxy.service \
    ssh.service \
    caihong-adbd.service \
    caihong-bluetooth-autostart.service \
    caihong-bluetooth-late-autostart.timer \
    caihong-clean-pogo-kde.service \
    caihong-fix-kwin-brightness.service \
    caihong-grow-rootfs.service \
    caihong-hardware-mac.service \
    caihong-keyboard.service \
    caihong-mark-boot-successful.service \
    caihong-perf-tune.service \
    caihong-zram.service \
    caihong-pen-autoconnect.timer \
    caihong-pen-charge.timer \
    caihong-pen-pair.timer \
    caihong-ssc.service \
    caihong-wifi-regdom.service \
    fstrim.timer

chroot "$ROOTFS" systemctl set-default graphical.target

# Always mask network wait-online delays; keep sleep targets masked until s2idle is validated
MASK_UNITS=(
    systemd-networkd-wait-online.service
    NetworkManager-wait-online.service
)
if [ "$ENABLE_S2IDLE_EXPERIMENTAL" != "1" ]; then
    MASK_UNITS+=(sleep.target suspend.target hibernate.target hybrid-sleep.target)
fi
chroot "$ROOTFS" systemctl mask "${MASK_UNITS[@]}"

for kver in $(ls "$ROOTFS/usr/lib/modules"); do
    chroot "$ROOTFS" depmod -a "$kver"
done

rm -f "$ROOTFS/usr/sbin/policy-rc.d"
ln -sf ../run/systemd/resolve/stub-resolv.conf "$ROOTFS/etc/resolv.conf"

echo "[7.5/10] Installing Caihong Camera ISP (libcamera), Iris VA-API, and Flashlight UX..."
install -d -m 0755 "$ROOTFS/usr/lib/firmware/qcom/sm8650"
for blob in "$ROOTFS_REPO"/firmware/qcom/sm8650/bps-striping-*.bin; do
    [ -e "$blob" ] || continue
    install -m 0644 "$blob" "$ROOTFS/usr/lib/firmware/qcom/sm8650/"
done

if [ -f "$WORKSPACE/deploy/packages/caihong-libcamera-ubuntu24-arm64.tar.gz" ]; then
    tar --no-same-owner -xzpf "$WORKSPACE/deploy/packages/caihong-libcamera-ubuntu24-arm64.tar.gz" -C "$ROOTFS"
    rm -f \
        "$ROOTFS/usr/lib/libcamera/ipa/ipa_soft_simple.so" \
        "$ROOTFS/usr/lib/libcamera/ipa/ipa_soft_simple.so.sign" \
        "$ROOTFS/usr/lib/aarch64-linux-gnu/libcamera/ipa/ipa_soft_simple.so" \
        "$ROOTFS/usr/lib/aarch64-linux-gnu/libcamera/ipa/ipa_soft_simple.so.sign" \
        "$ROOTFS/usr/libexec/libcamera/soft_ipa_proxy" \
        "$ROOTFS/usr/share/libcamera/ipa/simple/sc1320cs.yaml" \
        "$ROOTFS/usr/share/libcamera/ipa/simple/sc820cs.yaml"
fi

if [ -f "$WORKSPACE/deploy/packages/caihong-vaapi-ubuntu24-arm64.tar.gz" ]; then
    tar --no-same-owner -xzpf "$WORKSPACE/deploy/packages/caihong-vaapi-ubuntu24-arm64.tar.gz" -C "$ROOTFS"
    mkdir -p "$ROOTFS/usr/lib/dri"
    cp -a "$ROOTFS/usr/lib/aarch64-linux-gnu/dri/qcom_drv_video.so" "$ROOTFS/usr/lib/dri/" 2>/dev/null || true
    cp -a "$ROOTFS/usr/lib/aarch64-linux-gnu/dri/msm_drv_video.so" "$ROOTFS/usr/lib/dri/" 2>/dev/null || true
fi
chroot "$ROOTFS" ldconfig

if [ -x "$ROOTFS/usr/local/sbin/caihong-flashlight" ]; then
    ln -sf /usr/local/sbin/caihong-flashlight "$ROOTFS/usr/local/bin/caihong-flashlight"
fi
if [ -f "$WORKSPACE/deploy/packages/caihong-flashlight-gui" ]; then
    install -m 0755 "$WORKSPACE/deploy/packages/caihong-flashlight-gui" "$ROOTFS/usr/local/bin/caihong-flashlight-gui"
fi
cat << 'EOF' > "$ROOTFS/usr/local/bin/caihong-flashlight-toggle"
#!/bin/sh
set -eu
if /usr/local/sbin/caihong-flashlight status | grep -q 'led_mode: 2\|brightness=[1-9]'; then
    /usr/local/sbin/caihong-flashlight off
    if command -v notify-send >/dev/null 2>&1; then
        notify-send -i flashlight-off -t 2000 "手电筒" "已关闭" || true
    fi
else
    level=${1:-40}
    /usr/local/sbin/caihong-flashlight on "$level"
    if command -v notify-send >/dev/null 2>&1; then
        notify-send -i flashlight-on -t 2000 "手电筒" "已开启 (${level}%)" || true
    fi
fi
EOF
chmod 0755 "$ROOTFS/usr/local/bin/caihong-flashlight-toggle"

cat << 'EOF' > "$ROOTFS/usr/share/applications/caihong-flashlight.desktop"
[Desktop Entry]
Type=Application
Name=手电筒
Name[en]=Flashlight
Comment=控制一加平板 Pro 后置补光灯与亮度
Comment[en]=Control OnePlus Pad Pro rear LED torch and brightness
Exec=/usr/local/bin/caihong-flashlight-gui
Icon=flashlight-on
Terminal=false
Categories=Utility;HardwareSettings;
Keywords=flashlight;torch;led;手电筒;
StartupNotify=true
EOF
chmod 0644 "$ROOTFS/usr/share/applications/caihong-flashlight.desktop"

cat << 'EOF' > "$ROOTFS/usr/share/applications/caihong-camera.desktop"
[Desktop Entry]
Type=Application
Name=相机
Name[en]=Camera
Comment=使用 SM8650 硬件 ISP 打开前后摄像头预览与拍照
Comment[en]=Open front and rear cameras using SM8650 hardware ISP
Exec=/usr/bin/qcam -r gles
Icon=camera-photo
Terminal=false
Categories=AudioVideo;Video;Photography;
Keywords=camera;photo;qcam;libcamera;相机;摄像头;
StartupNotify=true
EOF
chmod 0644 "$ROOTFS/usr/share/applications/caihong-camera.desktop"

install -d -m 0755 "$ROOTFS/home/ubuntu/Desktop"
install -m 0755 "$ROOTFS/usr/share/applications/caihong-flashlight.desktop" "$ROOTFS/home/ubuntu/Desktop/caihong-flashlight.desktop"
install -m 0755 "$ROOTFS/usr/share/applications/caihong-camera.desktop" "$ROOTFS/home/ubuntu/Desktop/caihong-camera.desktop"
chroot "$ROOTFS" chown ubuntu:ubuntu /home/ubuntu/Desktop/caihong-flashlight.desktop /home/ubuntu/Desktop/caihong-camera.desktop

install -d -m 0755 "$ROOTFS/usr/share/caihong"
cat << 'EOF' > "$ROOTFS/usr/share/caihong/libcamera-build-info"
build=caihong
version=0.7.2+caihong
pipelines=simple
isp_backend=qcom-camera-icp-bps
isp_output=nv12
bps_striping_filter=enabled
camera_flash=dual-v4l2
gstreamer=enabled
qcam=enabled
EOF
cat << 'EOF' > "$ROOTFS/usr/share/caihong/vaapi-build-info"
build=caihong
driver=qcom-va-drive
gpu_copy=enabled
cdsp_vpp=disabled
vulkan_vpp=disabled
EOF
chmod 0644 "$ROOTFS/usr/share/caihong/libcamera-build-info" "$ROOTFS/usr/share/caihong/vaapi-build-info"

echo "[8/10] Running Pre-Pack Cleanups..."
umount -lf "$ROOTFS/dev/pts"
umount -lf "$ROOTFS/dev"
umount -lf "$ROOTFS/sys"
umount -lf "$ROOTFS/proc"

find "$ROOTFS/run" "$ROOTFS/tmp" -mindepth 1 -delete 2>/dev/null || true
rm -rf "$ROOTFS/var/crash/"* 2>/dev/null || true
: > "$ROOTFS/etc/machine-id"

echo "[9/10] Packing ext4 Raw Image and Metadata-Hardened Sparse Image..."
rm -f "$RAW_IMG" "$SPARSE_IMG"
used_bytes=$(du -sx --block-size=1 "$ROOTFS" | awk 'NR == 1 { print $1 }')
round_bytes=$((256 * 1024 * 1024))
required_bytes=$((used_bytes + 768 * 1024 * 1024))
image_bytes=$(((required_bytes + round_bytes - 1) / round_bytes * round_bytes))
truncate -s "$image_bytes" "$RAW_IMG"
mkfs.ext4 -q -F -L linux -m 0 \
    -O ^metadata_csum_seed \
    -E lazy_itable_init=0,lazy_journal_init=0 \
    -d "$ROOTFS" "$RAW_IMG"

e2fsck -fy "$RAW_IMG" || true
img2simg "$RAW_IMG" "$SPARSE_IMG"
python3 "$WORKSPACE/scripts/fix_sparse_zero_metadata.py" "$RAW_IMG" "$SPARSE_IMG"
sync

echo "[10/10] Build Complete!"
ls -lh "$RAW_IMG" "$SPARSE_IMG"
