#!/usr/bin/env bash
# Build and install Caihong board native tools for Ubuntu 24.04 ARM64:
#   1. Hardened qbootctl (with linux-msm/qbootctl PR #8-#12 SM8550/SM8650 GPT fixes)
#   2. caihong-nvram-mac & caihong-npu-info (compiled from Osilvfe/caihong-linux-rootfs/tools)
#   3. power-profiles-daemon 0.30 with upstream 0001-qcom-cpufreq.patch (unless BUILD_PPD=0)
set -euo pipefail

ROOTFS="${1:?Usage: $0 <ROOTFS_DIR>}"
[ -d "$ROOTFS/etc" ] || { echo "[FATAL] Not a valid rootfs: $ROOTFS" >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="${WORKSPACE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
ROOTFS_REPO="${ROOTFS_REPO:-$WORKSPACE/caihong-linux-rootfs}"
BUILD_PPD="${BUILD_PPD:-1}"
FORCE_REBUILD_TOOLS="${FORCE_REBUILD_TOOLS:-0}"
PPD_CACHE="${PPD_CACHE:-/var/cache/caihong_ppd}"

PPD_COMMIT="1a151ccd8bb42c050960f65ca3dee31effde6b36"
PPD_REPO="https://gitlab.freedesktop.org/upower/power-profiles-daemon.git"
PPD_URL="https://gitlab.freedesktop.org/upower/power-profiles-daemon/-/archive/${PPD_COMMIT}/power-profiles-daemon-${PPD_COMMIT}.tar.gz"
PPD_SHA256="a0c3514a84f43df2b6b331d11ec2497fe83e2e9db666a7ff1336cfefae63020d"
PPD_PATCH="$ROOTFS_REPO/packaging/power-profiles-daemon-caihong/0001-qcom-cpufreq.patch"

HOST_ARCH="$(uname -m)"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/caihong-ubuntu-tools.XXXXXX")"
cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

echo "[tools] 1/3 Installing hardened qbootctl (SM8550/SM8650 UEFI GPT checks)..."
QBOOT_CPP="$WORKSPACE/android_switcher/app/src/main/cpp"
if [ -f "$QBOOT_CPP/qbootctl.c" ]; then
    QCC=""
    QSTRIP=""
    if [ "$HOST_ARCH" = "aarch64" ] || [ "$HOST_ARCH" = "arm64" ]; then
        command -v gcc >/dev/null 2>&1 && QCC="gcc"
        command -v strip >/dev/null 2>&1 && QSTRIP="strip"
    elif command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
        QCC="aarch64-linux-gnu-gcc"
        command -v aarch64-linux-gnu-strip >/dev/null 2>&1 && QSTRIP="aarch64-linux-gnu-strip"
    fi

    if [ -n "$QCC" ]; then
        "$QCC" -O2 -Wall -Wextra -Wno-unused-parameter -fPIE -pie -std=gnu11 -D_GNU_SOURCE \
            -I"$QBOOT_CPP" \
            "$QBOOT_CPP/qbootctl.c" \
            "$QBOOT_CPP/bootctrl_impl.c" \
            "$QBOOT_CPP/gpt-utils.c" \
            "$QBOOT_CPP/ufs-bsg.c" \
            "$QBOOT_CPP/crc32.c" \
            -o "$WORK_DIR/qbootctl"
        [ -n "$QSTRIP" ] && "$QSTRIP" "$WORK_DIR/qbootctl"
        install -D -m 0755 "$WORK_DIR/qbootctl" "$ROOTFS/usr/local/sbin/qbootctl"
    elif [ -x "$WORKSPACE/deploy/tools/qbootctl" ]; then
        install -D -m 0755 "$WORKSPACE/deploy/tools/qbootctl" "$ROOTFS/usr/local/sbin/qbootctl"
    else
        echo "[FATAL] Cannot compile qbootctl and deploy/tools/qbootctl is missing" >&2
        exit 1
    fi
fi

echo "[tools] 2/3 Building caihong-nvram-mac and caihong-npu-info from upstream tools/..."
NVRAM_SRC="$ROOTFS_REPO/tools/caihong-nvram-mac.c"
NPUINFO_SRC="$ROOTFS_REPO/tools/caihong-npu-info.c"
[ -f "$NVRAM_SRC" ] || { echo "[FATAL] Missing $NVRAM_SRC" >&2; exit 1; }
[ -f "$NPUINFO_SRC" ] || { echo "[FATAL] Missing $NPUINFO_SRC" >&2; exit 1; }

can_host_compile_arm64() {
    [ "$HOST_ARCH" = "aarch64" ] || [ "$HOST_ARCH" = "arm64" ] || return 1
    command -v gcc >/dev/null 2>&1 || return 1
    pkg-config --exists libcrypto 2>/dev/null || [ -f /usr/include/openssl/evp.h ]
}

if [ "$FORCE_REBUILD_TOOLS" != "1" ] \
    && [ -x "$ROOTFS/usr/local/libexec/caihong-nvram-mac" ] \
    && [ -x "$ROOTFS/usr/local/sbin/caihong-npu-info" ]; then
    echo "[tools] 2/3 Reusing existing caihong-nvram-mac and caihong-npu-info in $ROOTFS."
elif can_host_compile_arm64; then
    gcc -O2 -Wall -Wextra -Werror -o "$WORK_DIR/caihong-nvram-mac" "$NVRAM_SRC" -lcrypto
    gcc -O2 -Wall -Wextra -Werror -o "$WORK_DIR/caihong-npu-info" "$NPUINFO_SRC" -ldl
    install -D -m 0755 "$WORK_DIR/caihong-nvram-mac" "$ROOTFS/usr/local/libexec/caihong-nvram-mac"
    install -D -m 0755 "$WORK_DIR/caihong-npu-info" "$ROOTFS/usr/local/sbin/caihong-npu-info"
else
    echo "[tools] Compiling board utilities inside target Ubuntu 24.04 chroot..."
    mkdir -p "$ROOTFS/var/tmp/caihong-tools-build"
    cp -f "$NVRAM_SRC" "$NPUINFO_SRC" "$ROOTFS/var/tmp/caihong-tools-build/"
    chroot "$ROOTFS" env DEBIAN_FRONTEND=noninteractive apt-get update -qq
    chroot "$ROOTFS" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        gcc libc6-dev libssl-dev
    chroot "$ROOTFS" gcc -O2 -Wall -Wextra -Werror \
        -o /usr/local/libexec/caihong-nvram-mac /var/tmp/caihong-tools-build/caihong-nvram-mac.c -lcrypto
    chroot "$ROOTFS" gcc -O2 -Wall -Wextra -Werror \
        -o /usr/local/sbin/caihong-npu-info /var/tmp/caihong-tools-build/caihong-npu-info.c -ldl
    chmod 0755 "$ROOTFS/usr/local/libexec/caihong-nvram-mac" "$ROOTFS/usr/local/sbin/caihong-npu-info"
    rm -rf "$ROOTFS/var/tmp/caihong-tools-build"
    if [ "$BUILD_PPD" != "1" ]; then
        chroot "$ROOTFS" env DEBIAN_FRONTEND=noninteractive apt-get purge -y --auto-remove gcc libc6-dev libssl-dev || true
        chroot "$ROOTFS" apt-get clean
    fi
fi

if [ "$BUILD_PPD" != "1" ]; then
    echo "[tools] 3/3 Skipping power-profiles-daemon qcom_cpufreq build (BUILD_PPD=$BUILD_PPD)."
    exit 0
fi

echo "[tools] 3/3 Building upstream-patched power-profiles-daemon (qcom_cpufreq driver)..."
[ -f "$PPD_PATCH" ] || { echo "[FATAL] Missing $PPD_PATCH" >&2; exit 1; }
mkdir -p "$PPD_CACHE" "$WORK_DIR/ppd-src"
PPD_TAR="$PPD_CACHE/power-profiles-daemon-${PPD_COMMIT}.tar.gz"
PPD_EXTRACTED=0
if [ -f "$PPD_TAR" ] && printf '%s  %s\n' "$PPD_SHA256" "$PPD_TAR" | sha256sum -c --status; then
    tar -xzf "$PPD_TAR" -C "$WORK_DIR/ppd-src" --strip-components=1
    PPD_EXTRACTED=1
else
    if curl -fsSL --retry 2 --retry-delay 2 -o "${PPD_TAR}.tmp" "$PPD_URL" \
        && printf '%s  %s\n' "$PPD_SHA256" "${PPD_TAR}.tmp" | sha256sum -c --status; then
        mv -f "${PPD_TAR}.tmp" "$PPD_TAR"
        tar -xzf "$PPD_TAR" -C "$WORK_DIR/ppd-src" --strip-components=1
        PPD_EXTRACTED=1
    else
        rm -f "${PPD_TAR}.tmp"
        echo "[tools] Tarball fetch skipped/mismatched; fetching commit $PPD_COMMIT via git..."
        git init -q "$WORK_DIR/ppd-git"
        git -C "$WORK_DIR/ppd-git" remote add origin "$PPD_REPO"
        git -C "$WORK_DIR/ppd-git" fetch --depth=1 origin "$PPD_COMMIT"
        [ "$(git -C "$WORK_DIR/ppd-git" rev-parse FETCH_HEAD)" = "$PPD_COMMIT" ] || {
            echo "[FATAL] Fetched PPD commit mismatch" >&2
            exit 1
        }
        git -C "$WORK_DIR/ppd-git" archive --format=tar FETCH_HEAD | tar -xf - -C "$WORK_DIR/ppd-src"
        PPD_EXTRACTED=1
    fi
fi
[ "$PPD_EXTRACTED" = "1" ] || { echo "[FATAL] Failed to obtain power-profiles-daemon source" >&2; exit 1; }
patch -d "$WORK_DIR/ppd-src" -Np1 --batch -i "$PPD_PATCH"

can_host_build_ppd() {
    [ "$HOST_ARCH" = "aarch64" ] || [ "$HOST_ARCH" = "arm64" ] || return 1
    for tool in meson ninja pkg-config gcc xmllint; do
        command -v "$tool" >/dev/null 2>&1 || return 1
    done
    for dep in glib-2.0 gudev-1.0 upower-glib polkit-gobject-1; do
        pkg-config --exists "$dep" || return 1
    done
}

if can_host_build_ppd; then
    meson setup "$WORK_DIR/ppd-build" "$WORK_DIR/ppd-src" \
        --prefix=/usr --libexecdir=libexec --buildtype=release \
        -Dtests=false -Dgtk_doc=false >/dev/null
    ninja -C "$WORK_DIR/ppd-build" >/dev/null
    DESTDIR="$ROOTFS" ninja -C "$WORK_DIR/ppd-build" install >/dev/null
else
    echo "[tools] Building patched power-profiles-daemon inside target Ubuntu 24.04 chroot..."
    rm -rf "$ROOTFS/var/tmp/caihong-ppd-src" "$ROOTFS/var/tmp/caihong-ppd-build"
    cp -a "$WORK_DIR/ppd-src" "$ROOTFS/var/tmp/caihong-ppd-src"
    chroot "$ROOTFS" env DEBIAN_FRONTEND=noninteractive apt-get update -qq
    chroot "$ROOTFS" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        gcc libc6-dev meson ninja-build pkg-config libxml2-utils \
        libglib2.0-dev libgudev-1.0-dev libupower-glib-dev libpolkit-gobject-1-dev
    chroot "$ROOTFS" env TMPDIR=/tmp meson setup /var/tmp/caihong-ppd-build /var/tmp/caihong-ppd-src \
        --prefix=/usr --libexecdir=libexec --buildtype=release \
        -Dtests=false -Dgtk_doc=false
    chroot "$ROOTFS" env TMPDIR=/tmp ninja -C /var/tmp/caihong-ppd-build
    chroot "$ROOTFS" env TMPDIR=/tmp ninja -C /var/tmp/caihong-ppd-build install
    rm -rf "$ROOTFS/var/tmp/caihong-ppd-src" "$ROOTFS/var/tmp/caihong-ppd-build"
    chroot "$ROOTFS" env DEBIAN_FRONTEND=noninteractive apt-get purge -y --auto-remove \
        gcc libc6-dev libssl-dev meson ninja-build pkg-config libxml2-utils \
        libglib2.0-dev libgudev-1.0-dev libupower-glib-dev libpolkit-gobject-1-dev || true
    chroot "$ROOTFS" apt-get clean
fi

PPD_BIN="$ROOTFS/usr/libexec/power-profiles-daemon"
[ -x "$PPD_BIN" ] || { echo "[FATAL] Missing $PPD_BIN after PPD install" >&2; exit 1; }
[ -f "$ROOTFS/usr/bin/powerprofilesctl" ] && chmod 0755 "$ROOTFS/usr/bin/powerprofilesctl"
grep -aq 'qcom_cpufreq' "$PPD_BIN" || {
    echo "[FATAL] power-profiles-daemon built without qcom_cpufreq driver" >&2
    exit 1
}
install -d -m 0755 "$ROOTFS/usr/share/caihong"
printf 'source_commit=%s\ndriver=qcom_cpufreq\n' "$PPD_COMMIT" > "$ROOTFS/usr/share/caihong/ppd-build-info"
chmod 0644 "$ROOTFS/usr/share/caihong/ppd-build-info"
echo "[tools] Verified qcom_cpufreq in $PPD_BIN."
