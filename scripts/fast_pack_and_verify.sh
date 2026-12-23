#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOTFS="${ROOTFS:-/var/cache/ubuntu_kde_build}"
WORKSPACE="${WORKSPACE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
ROOTFS_REPO="${ROOTFS_REPO:-$WORKSPACE/caihong-linux-rootfs}"
REPO_ARCH="${REPO_ARCH:-$ROOTFS_REPO/rootfs/archlinuxarm}"
ADBD_CACHE="${ADBD_CACHE:-/var/cache/caihong_adbd}"
PPD_CACHE="${PPD_CACHE:-/var/cache/caihong_ppd}"
BUILD_PPD="${BUILD_PPD:-0}"
RAW_IMG="${RAW_IMG:-/var/cache/ubuntu24_kde_raw.img}"
SPARSE_LOCAL="${SPARSE_LOCAL:-/var/cache/caihong-ubuntu24-kde.ext4.sparse.img}"
SPARSE_OUT="${SPARSE_OUT:-$WORKSPACE/deploy/rootfs/caihong-ubuntu24-rootfs.ext4.sparse.img}"
ADB_PUBKEY="${ADB_PUBKEY:-$HOME/.android/adbkey.pub}"

mkdir -p "$(dirname "$SPARSE_OUT")"
umount -lf /var/cache/verify_kde_mnt 2>/dev/null || true

if [ ! -d "$ROOTFS_REPO/rootfs/archlinuxarm" ]; then
    echo "ERROR: Missing upstream caihong-linux-rootfs checkout at $ROOTFS_REPO" >&2
    exit 1
fi

echo "[1/5] Syncing upstream SSC/NPU/ADBD assets, DBus policy, hardened tools, and repo overlays..."
if [ ! -x "$ROOTFS/usr/bin/adbd" ] || [ ! -e "$ROOTFS/usr/lib/caihong-adbd/libprotobuf.so.32" ]; then
    CAIHONG_ADBD_CACHE="$ADBD_CACHE" "$ROOTFS_REPO/scripts/install-caihong-adbd.sh" "$ROOTFS"
fi
if [ ! -e "$ROOTFS/usr/lib/caihong-npu/libcalculator.so" ] || [ ! -e "$ROOTFS/usr/lib/dsp/fastrpc_shell_unsigned_3" ]; then
    "$ROOTFS_REPO/scripts/install-caihong-npu.sh" \
        "$ROOTFS_REPO/firmware-assets/caihong-npu" "$ROOTFS" lib
    mkdir -p "$ROOTFS/usr/lib/aarch64-linux-gnu"
    cp -a "$ROOTFS/usr/lib/libcdsprpc.so"* "$ROOTFS/usr/lib/aarch64-linux-gnu/" 2>/dev/null || true
fi
if [ ! -x "$ROOTFS/usr/local/libexec/caihong-ssc/iio-sensor-proxy" ]; then
    FORCE=1 "$ROOTFS_REPO/scripts/ssc/install-rootfs.sh" \
        "$ROOTFS_REPO/firmware-assets/caihong-ssc" "$ROOTFS"
fi

# Refresh hardened qbootctl (PR #12) and optional board tools / PPD
WORKSPACE="$WORKSPACE" ROOTFS_REPO="$ROOTFS_REPO" BUILD_PPD="$BUILD_PPD" PPD_CACHE="$PPD_CACHE" \
    bash "$WORKSPACE/scripts/install_caihong_ubuntu_tools.sh" "$ROOTFS"

# Sync DBus policy & latest upstream Caihong scripts/units
mkdir -p "$ROOTFS/etc/dbus-1/system.d"
cp -f "$REPO_ARCH/etc/dbus-1/system.d/org.caihong.Keyboard1.conf" "$ROOTFS/etc/dbus-1/system.d/org.caihong.Keyboard1.conf"
sed -i 's/\r$//' "$ROOTFS/etc/dbus-1/system.d/org.caihong.Keyboard1.conf"
chmod 644 "$ROOTFS/etc/dbus-1/system.d/org.caihong.Keyboard1.conf"

for f in \
    usr/local/sbin/caihong-flashlight \
    usr/local/sbin/caihong-hardware-mac \
    usr/local/sbin/caihong-keyboard \
    usr/local/sbin/caihong-charge \
    usr/local/sbin/caihong-clean-pogo-kde \
    usr/local/sbin/caihong-fix-kwin-brightness \
    usr/local/sbin/caihong-perf-tune \
    usr/local/sbin/caihong-zram-start \
    usr/local/sbin/caihong-zram-stop \
    usr/local/sbin/caihong-slot \
    usr/local/sbin/caihong-mark-boot-successful \
    etc/environment.d/10-caihong-powerdevil.conf \
    etc/sysctl.d/99-zz-caihong-perf.conf \
    etc/udev/rules.d/60-caihong-ufs-tuning.rules \
    etc/systemd/system/caihong-hardware-mac.service \
    etc/systemd/system/caihong-keyboard.service \
    etc/systemd/system/caihong-charge.service \
    etc/systemd/system/caihong-clean-pogo-kde.service \
    etc/systemd/system/caihong-fix-kwin-brightness.service \
    etc/systemd/system/caihong-perf-tune.service \
    etc/systemd/system/caihong-zram.service; do
    mkdir -p "$(dirname "$ROOTFS/$f")"
    if [ -f "$WORKSPACE/scripts/rootfs_overlay/$f" ]; then
        cp -f "$WORKSPACE/scripts/rootfs_overlay/$f" "$ROOTFS/$f"
    elif [ -f "$REPO_ARCH/$f" ]; then
        cp -f "$REPO_ARCH/$f" "$ROOTFS/$f"
    fi
    [ -f "$ROOTFS/$f" ] && sed -i 's/\r$//' "$ROOTFS/$f"
done

if [ -d "$WORKSPACE/scripts/rootfs_overlay" ]; then
    rsync -a --no-owner --no-group --exclude='__pycache__' --exclude='*.pyc' "$WORKSPACE/scripts/rootfs_overlay/" "$ROOTFS/"
fi
if [ -f "$ROOTFS_REPO/rootfs/armada/etc/systemd/system/caihong-bluetooth-late-autostart.timer" ]; then
    cp -f "$ROOTFS_REPO/rootfs/armada/etc/systemd/system/caihong-bluetooth-late-autostart.timer" \
        "$ROOTFS/etc/systemd/system/caihong-bluetooth-late-autostart.timer"
    sed -i 's/\r$//' "$ROOTFS/etc/systemd/system/caihong-bluetooth-late-autostart.timer"
fi

chmod 755 \
    "$ROOTFS/usr/local/sbin/caihong-"* \
    "$ROOTFS/usr/local/bin/caihong-im-auto" \
    "$ROOTFS/usr/local/sbin/qbootctl" 2>/dev/null || true
chmod 644 "$ROOTFS/etc/systemd/system/caihong-"*.service "$ROOTFS/etc/systemd/system/caihong-"*.timer 2>/dev/null || true

sed -i 's/\r$//' "$WORKSPACE/scripts/patch_hardware_mac_btmgmt.py"
python3 "$WORKSPACE/scripts/patch_hardware_mac_btmgmt.py" "$ROOTFS/usr/local/sbin/caihong-hardware-mac"

# Rewrite 'alarm' -> 'ubuntu' in KDE & ADB configs, and install /home/ubuntu/.android/adb_keys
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

if [ -n "$ADB_PUBKEY" ] && [ -f "$ADB_PUBKEY" ]; then
    mkdir -p "$ROOTFS/home/ubuntu/.android" "$ROOTFS/data/misc/adb" "$ROOTFS/root/.android"
    cat "$ADB_PUBKEY" > "$ROOTFS/home/ubuntu/.android/adb_keys"
    cat "$ADB_PUBKEY" > "$ROOTFS/data/misc/adb/adb_keys"
    cat "$ADB_PUBKEY" > "$ROOTFS/root/.android/adbkey.pub"
    sed -i 's/\r$//' "$ROOTFS/home/ubuntu/.android/adb_keys" "$ROOTFS/data/misc/adb/adb_keys" "$ROOTFS/root/.android/adbkey.pub"
    chmod 600 "$ROOTFS/home/ubuntu/.android/adb_keys" "$ROOTFS/data/misc/adb/adb_keys" "$ROOTFS/root/.android/adbkey.pub"
    chroot "$ROOTFS" chown -R ubuntu:ubuntu /home/ubuntu/.android
fi

sed -i 's#/usr/bin/resize2fs#/usr/sbin/resize2fs#g' \
    "$ROOTFS/etc/systemd/system/caihong-grow-rootfs.service"
sed -i \
    -e 's#/usr/bin/hostapd#/usr/sbin/hostapd#g' \
    -e 's#/usr/bin/dnsmasq#/usr/sbin/dnsmasq#g' \
    "$ROOTFS/etc/systemd/system/caihong-hotspot.service"

cat << 'EOF' > "$ROOTFS/etc/ld.so.conf.d/caihong.conf"
/usr/local/lib
/usr/local/lib/caihong-ssc
/usr/lib/caihong-adbd
/usr/lib/caihong-npu
/usr/lib/caihong-npu/qnn
/usr/lib
EOF
chroot "$ROOTFS" ldconfig

rm -rf "$ROOTFS/run/"* "$ROOTFS/tmp/"* 2>/dev/null || true
: > "$ROOTFS/etc/machine-id"

echo "[2/5] Packing ext4 image (sized dynamically, grown to fill linux partition on first boot)..."
rm -f "$RAW_IMG" "$SPARSE_LOCAL"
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

echo "[3/5] Converting to Android sparse image and hardening zeroed ext4 metadata..."
img2simg "$RAW_IMG" "$SPARSE_LOCAL"
sed -i 's/\r$//' "$WORKSPACE/scripts/fix_sparse_zero_metadata.py"
python3 "$WORKSPACE/scripts/fix_sparse_zero_metadata.py" "$RAW_IMG" "$SPARSE_LOCAL"

echo "[4/5] Copying verified sparse image to output path..."
cp -f "$SPARSE_LOCAL" "$SPARSE_OUT"

echo "[5/5] Running full verification..."
sed -i 's/\r$//' "$WORKSPACE/scripts/verify_ubuntu_kde_rootfs.sh"
RAW_IMG="$RAW_IMG" SPARSE_IMG="$SPARSE_OUT" bash "$WORKSPACE/scripts/verify_ubuntu_kde_rootfs.sh"
