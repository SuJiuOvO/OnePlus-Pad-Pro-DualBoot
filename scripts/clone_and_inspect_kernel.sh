#!/bin/bash
set -euo pipefail

BUILD_ROOT="${BUILD_ROOT:-/var/cache/caihong_kernel_build}"
LINUX_REPO="${LINUX_REPO:-https://github.com/Osilvfe/linux.git}"
LINUX_REF="${LINUX_REF:-caihong-v7.4}"
MKBOOTIMG_REPO="${MKBOOTIMG_REPO:-https://android.googlesource.com/platform/system/tools/mkbootimg}"
MKBOOTIMG_REF="${MKBOOTIMG_REF:-main}"
LINUX_DIR="${LINUX_DIR:-$BUILD_ROOT/linux}"
MKBOOTIMG_DIR="${MKBOOTIMG_DIR:-$BUILD_ROOT/mkbootimg}"

mkdir -p "$BUILD_ROOT"
cd "$BUILD_ROOT"

if [ ! -d "$LINUX_DIR/.git" ]; then
    echo "Cloning $LINUX_REPO (ref $LINUX_REF, depth=1)..."
    git clone --depth=1 --branch "$LINUX_REF" "$LINUX_REPO" "$LINUX_DIR"
else
    current_branch="$(git -C "$LINUX_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null || echo detached)"
    echo "linux repo already exists at $LINUX_DIR (current: $current_branch, desired: $LINUX_REF)"
    if [ "${SYNC_LINUX_REF:-0}" = "1" ]; then
        echo "Refreshing $LINUX_DIR to $LINUX_REF..."
        git -C "$LINUX_DIR" fetch --depth=1 "$LINUX_REPO" "$LINUX_REF"
        git -C "$LINUX_DIR" checkout -B "$LINUX_REF" FETCH_HEAD
    fi
fi

if [ ! -d "$MKBOOTIMG_DIR/.git" ]; then
    echo "Cloning mkbootimg ($MKBOOTIMG_REF)..."
    git clone --depth=1 --branch "$MKBOOTIMG_REF" "$MKBOOTIMG_REPO" "$MKBOOTIMG_DIR"
else
    echo "mkbootimg repo already exists at $MKBOOTIMG_DIR"
fi

echo "=== linux git HEAD ==="
git -C "$LINUX_DIR" log -1 --oneline
echo "=== linux Makefile VERSION ==="
head -n 6 "$LINUX_DIR/Makefile"
echo "=== caihong_defconfig SQUASHFS / SECURITY / APPARMOR / LOCALVERSION / FIRMWARE / CRYPTO ==="
grep -E "SQUASHFS|SECURITY|APPARMOR|LOCALVERSION|XZ_DEC|LZO|LZ4|FUSE|OVERLAY|BLK_DEV_LOOP|CGROUPS|NAMESPACES|SECCOMP" "$LINUX_DIR/arch/arm64/configs/caihong_defconfig" || true
