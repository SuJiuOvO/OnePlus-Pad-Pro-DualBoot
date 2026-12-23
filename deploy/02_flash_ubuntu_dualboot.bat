@echo off
setlocal enabledelayedexpansion
cd /d "%~dp0"

set "BOOT_IMG=boot\caihong-boot-linux.img"
set "ROOTFS_DIR=rootfs"
set "ROOTFS_IMG=%ROOTFS_DIR%\caihong-ubuntu24-rootfs.ext4.sparse.img"
set "ROOTFS_TARZST=%ROOTFS_IMG%.tar.zst"
set "ROOTFS_ZST=%ROOTFS_IMG%.zst"

echo ========================================================
echo   OnePlus Pad Pro (caihong) - Flash Ubuntu 24.04 Dual Boot
echo ========================================================
echo.
echo [!] Requirements:
echo   1. Bootloader is UNLOCKED
echo   2. Device is connected in Fastboot mode
echo   3. A partition named 'linux' exists in GPT
echo   4. Target slot for Linux is Slot B (Slot A remains original Android)
echo.
pause

echo.
echo [0/5] Checking local images (and auto-extracting compressed RootFS if needed)...

if not exist "%BOOT_IMG%" (
    echo Error: Missing "%BOOT_IMG%"!
    echo Please download caihong-boot-linux.img from GitHub Releases into deploy\boot\ first.
    pause
    exit /b 1
)

if not exist "%ROOTFS_IMG%" (
    if not exist "%ROOTFS_TARZST%" if exist "%ROOTFS_TARZST%.part-00" (
        echo Merging split archive %ROOTFS_TARZST%.part-* ...
        copy /b "%ROOTFS_TARZST%.part-*" "%ROOTFS_TARZST%" >nul
        if errorlevel 1 (
            echo Error: Failed to merge split RootFS archive!
            pause
            exit /b 1
        )
    )
    if not exist "%ROOTFS_ZST%" if exist "%ROOTFS_ZST%.part-00" (
        echo Merging split archive %ROOTFS_ZST%.part-* ...
        copy /b "%ROOTFS_ZST%.part-*" "%ROOTFS_ZST%" >nul
        if errorlevel 1 (
            echo Error: Failed to merge split RootFS archive!
            pause
            exit /b 1
        )
    )

    if exist "%ROOTFS_TARZST%" (
        echo Extracting "%ROOTFS_TARZST%" with built-in tar...
        tar -xf "%ROOTFS_TARZST%" -C "%ROOTFS_DIR%"
        if errorlevel 1 (
            echo Error: Built-in tar failed to extract "%ROOTFS_TARZST%".
            echo On older Windows 10 builds, please extract it with 7-Zip or WSL:
            echo   tar --zstd -xf "%ROOTFS_TARZST%" -C "%ROOTFS_DIR%"
            pause
            exit /b 1
        )
    ) else if exist "%ROOTFS_ZST%" (
        where zstd >nul 2>&1
        if not errorlevel 1 (
            echo Decompressing "%ROOTFS_ZST%" with zstd...
            zstd -d -f "%ROOTFS_ZST%" -o "%ROOTFS_IMG%"
        ) else (
            where 7z >nul 2>&1
            if not errorlevel 1 (
                echo Decompressing "%ROOTFS_ZST%" with 7z...
                7z x -y "-o%ROOTFS_DIR%" "%ROOTFS_ZST%"
            ) else (
                echo Error: Found "%ROOTFS_ZST%" but neither zstd nor 7z is in PATH!
                echo Install zstd via "winget install facebook.zstd" or download the .tar.zst Release asset instead.
                pause
                exit /b 1
            )
        )
        if errorlevel 1 (
            echo Error: Failed to decompress "%ROOTFS_ZST%"!
            pause
            exit /b 1
        )
    )
)

if not exist "%ROOTFS_IMG%" (
    echo Error: Missing "%ROOTFS_IMG%"!
    echo Please download caihong-ubuntu24-rootfs.ext4.sparse.img.tar.zst from GitHub Releases into deploy\rootfs\ first.
    pause
    exit /b 1
)
echo Images verified OK.

echo.
echo [1/5] Checking fastboot connection...
fastboot devices
fastboot devices | findstr /R /C:"fastboot" >nul
if errorlevel 1 (
    echo Error: Fastboot device not found. Please connect your tablet in Fastboot mode!
    pause
    exit /b 1
)

echo.
echo [2/5] Erasing DTBO for Slot B (Mainline DTB is inside boot image)...
fastboot erase dtbo_b
if errorlevel 1 (
    echo Error: Failed to erase dtbo_b!
    pause
    exit /b 1
)

echo.
echo [3/5] Flashing Ubuntu 24.04 Mainline Kernel (boot_b)...
fastboot flash boot_b "%BOOT_IMG%"
if errorlevel 1 (
    echo Error: Failed to flash boot_b!
    pause
    exit /b 1
)

echo.
echo [4/5] Flashing Ubuntu 24.04 ARM64 RootFS to partition 'linux'...
fastboot flash linux "%ROOTFS_IMG%"
if errorlevel 1 (
    echo Error: Failed to flash linux partition!
    echo Please make sure you have created the partition with label 'linux'.
    pause
    exit /b 1
)

echo.
echo [5/5] Activating Slot B...
fastboot --set-active=b
if errorlevel 1 (
    echo Error: Failed to activate Slot B!
    pause
    exit /b 1
)

echo.
echo ========================================================
echo   Flashing complete! Rebooting into Ubuntu 24.04...
echo   Default user: ubuntu (password: ubuntu)
echo   Root user:    root   (password: root)
echo   To switch back to Android at any time, run: switch_to_android.bat
echo ========================================================
fastboot reboot
pause
