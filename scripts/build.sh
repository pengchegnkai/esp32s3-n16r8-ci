#!/bin/bash
# CI build for ESP32-S3 N16R8 Linux firmware.
#
# Builds the same components as jcmvbkbc/esp32-linux-build
# rebuild-esp32s3-linux-wifi.sh, but headless (no flashing, no interactive
# prompts) so it can run on GitHub Actions.
#
# Components (same upstream branches/versions as the official script):
#   1. autoconf 2.71          (built from source, local prefix)
#   2. xtensa-dynconfig      (jcmvbkbc/xtensa-dynconfig @ original)
#   3. crosstool-NG toolchain (jcmvbkbc/crosstool-NG @ xtensa-fdpic)
#   4. buildroot kernel+rootfs (jcmvbkbc/buildroot @ xtensa-2024.08-fdpic,
#                             defconfig esp32s3_devkit_c1_8m)
#   5. esp-hosted network adapter firmware (jcmvbkbc/esp-hosted @ ipc-5.1.1,
#                             custom sdkconfig.defaults.esp32s3.16m8mpsram)
#
# Usage: scripts/build.sh [--config configs/n16r8.conf] [--jobs N]
# Everything is built under build/ (cacheable). Final images are collected
# into dist/ with a flash script.

set -e
set -x  # 启用命令追踪以便调试

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_DIR"

echo "=== Build started at $(date) ==="
echo "Working directory: $(pwd)"
echo "Disk space before build:"
df -h .

CONFIG="configs/n16r8.conf"
JOBS="$(nproc)"
while [ $# -gt 0 ]; do
	case "$1" in
		--config) CONFIG="$2"; shift 2 ;;
		--jobs)   JOBS="$2";   shift 2 ;;
		*) echo "Unknown option: $1" >&2; exit 1 ;;
	esac
done

. "$CONFIG"
[ -n "$BUILDROOT_CONFIG" ] || { echo "BUILDROOT_CONFIG is missing in $CONFIG" >&2; exit 1; }
[ -n "$ESP_HOSTED_CONFIG" ] || { echo "ESP_HOSTED_CONFIG is missing in $CONFIG" >&2; exit 1; }

# Upstream versions (kept in sync with rebuild-esp32s3-linux-wifi.sh)
CTNG_VER=xtensa-fdpic
CTNG_CONFIG=xtensa-esp32s3-linux-uclibcfdpic
BUILDROOT_VER=xtensa-2024.08-fdpic
ESP_HOSTED_VER=ipc-5.1.1

# Clear LD_LIBRARY_PATH - crosstool-NG refuses to build with it set
# (GitHub Actions and some other CI environments set it)
unset LD_LIBRARY_PATH

BUILD="$REPO_DIR/build"
mkdir -p "$BUILD"
cd "$BUILD"

#
# 1. autoconf 2.71 (needed by crosstool-NG bootstrap)
#
if [ ! -x autoconf-2.71/root/bin/autoconf ]; then
	wget -q https://ftp.gnu.org/gnu/autoconf/autoconf-2.71.tar.xz
	tar -xf autoconf-2.71.tar.xz
	pushd autoconf-2.71 >/dev/null
	./configure --prefix="$(pwd)/root" >/dev/null
	make -j"$JOBS" >/dev/null && make install >/dev/null
	popd >/dev/null
fi
export PATH="$BUILD/autoconf-2.71/root/bin:$PATH"

#
# 2. xtensa-dynconfig (CPU config shared object for the toolchain)
#
if [ ! -f xtensa-dynconfig/esp32s3.so ]; then
	git clone -q https://github.com/jcmvbkbc/xtensa-dynconfig -b original
	git clone -q https://github.com/jcmvbkbc/config-esp32s3 esp32s3
	make -C xtensa-dynconfig ORIG=1 CONF_DIR="$BUILD" esp32s3.so
fi
export XTENSA_GNU_CONFIG="$BUILD/xtensa-dynconfig/esp32s3.so"

#
# 3. crosstool-NG toolchain (the long pole; cached between CI runs)
#
if [ ! -x "crosstool-NG/builds/$CTNG_CONFIG/bin/$CTNG_CONFIG-gcc" ]; then
	git clone -q https://github.com/jcmvbkbc/crosstool-NG.git -b "$CTNG_VER"
	pushd crosstool-NG >/dev/null
	./bootstrap >/dev/null
	./configure --enable-local >/dev/null
	make -j"$JOBS" >/dev/null
	./ct-ng "$CTNG_CONFIG"
	# Disable checksum verification - upstream tarballs may have changed
	# and GitHub Actions network can cause intermittent download issues
	sed -i 's/CT_DOWNLOAD_CHECK_HASH=y/# CT_DOWNLOAD_CHECK_HASH is not set/' .config || true
	# Use system gcc explicitly - GitHub Actions environment may have issues
	# with crosstool-NG's default compiler detection
	sed -i 's/^CT_CC_GCC_USE_SYSTEM_BINUTILS=y/CT_CC_GCC_USE_SYSTEM_BINUTILS=y/' .config || true
	sed -i 's/^CT_CC_GCC_enable_cxx=!/# CT_CC_GCC_enable_cxx is not set/' .config || true
	CT_PREFIX="$(pwd)/builds" nice ./ct-ng build
	popd >/dev/null
	[ -x "crosstool-NG/builds/$CTNG_CONFIG/bin/$CTNG_CONFIG-gcc" ] || { echo "Toolchain build failed" >&2; exit 1; }
fi

#
# 4. buildroot: Linux kernel (XIP) + cramfs rootfs + jffs2 /etc
#
if [ ! -d buildroot ]; then
	git clone -q https://github.com/jcmvbkbc/buildroot -b "$BUILDROOT_VER"
fi
if [ ! -d "build-buildroot-$BUILDROOT_CONFIG" ]; then
	make -C buildroot O="$(pwd)/build-buildroot-$BUILDROOT_CONFIG" "${BUILDROOT_CONFIG}_defconfig" \
		|| { echo "Could not apply buildroot config ${BUILDROOT_CONFIG}_defconfig" >&2; exit 1; }
	buildroot/utils/config --file "build-buildroot-$BUILDROOT_CONFIG/.config" --set-str TOOLCHAIN_EXTERNAL_PATH "$(pwd)/crosstool-NG/builds/$CTNG_CONFIG"
	buildroot/utils/config --file "build-buildroot-$BUILDROOT_CONFIG/.config" --set-str TOOLCHAIN_EXTERNAL_PREFIX '$(ARCH)-esp32s3-linux-uclibcfdpic'
	buildroot/utils/config --file "build-buildroot-$BUILDROOT_CONFIG/.config" --set-str TOOLCHAIN_EXTERNAL_CUSTOM_PREFIX '$(ARCH)-esp32s3-linux-uclibcfdpic'
fi
make -C buildroot O="$(pwd)/build-buildroot-$BUILDROOT_CONFIG" -j"$JOBS"
BR_IMAGES="build-buildroot-$BUILDROOT_CONFIG/images"
[ -f "$BR_IMAGES/xipImage" ] && [ -f "$BR_IMAGES/rootfs.cramfs" ] && [ -f "$BR_IMAGES/etc.jffs2" ] \
	|| { echo "buildroot images missing" >&2; exit 1; }

#
# 5. esp-hosted network adapter firmware (bootloader + partition table + app)
#
if [ ! -d esp-hosted ]; then
	git clone -q https://github.com/jcmvbkbc/esp-hosted -b "$ESP_HOSTED_VER"
	# esp-idf is a git submodule (jcmvbkbc/esp-idf fork); init it like
	# esp-hosted's own setup.sh does.
	git -C esp-hosted submodule update --init --depth 1 esp_hosted_ng/esp/esp_driver/esp-idf
fi

DRIVER_DIR="$BUILD/esp-hosted/esp_hosted_ng/esp/esp_driver"
IDF_DIR="$DRIVER_DIR/esp-idf"
[ -f "$IDF_DIR/export.sh" ] || { echo "esp-idf submodule not initialized" >&2; exit 1; }

# Replace ESP-IDF's prebuilt WiFi libs with esp-hosted's custom ones
# (same step as esp-hosted setup.sh).
if [ ! -f "$DRIVER_DIR/.wifi-libs-replaced" ]; then
	rm -rf "$IDF_DIR/components/esp_wifi/lib/"*
	cp -r "$DRIVER_DIR/lib/"* "$IDF_DIR/components/esp_wifi/lib/"
	touch "$DRIVER_DIR/.wifi-libs-replaced"
fi

# Install ESP-IDF tools for esp32s3 only (cached in ~/.espressif).
if [ ! -d "$HOME/.espressif/tools/xtensa-esp32s3-elf" ]; then
	export IDF_GITHUB_ASSETS="dl.espressif.com/github_assets"
	( cd "$IDF_DIR" && ./install.sh esp32s3 )
fi

# N16R8 custom sdkconfig: vendored copy lives in this repo's configs/.
cp "$REPO_DIR/configs/$ESP_HOSTED_CONFIG" "$DRIVER_DIR/network_adapter/$ESP_HOSTED_CONFIG"

. "$IDF_DIR/export.sh"
cd "$DRIVER_DIR/network_adapter"
idf.py set-target esp32s3
cp "$ESP_HOSTED_CONFIG" sdkconfig
idf.py build

#
# Collect artifacts
#
echo "=== Collecting artifacts ==="
DIST="$REPO_DIR/dist"
rm -rf "$DIST"
mkdir -p "$DIST"

# Check and copy ESP-IDF firmware
NA_BUILD="$DRIVER_DIR/network_adapter/build"
echo "Checking ESP-IDF build directory: $NA_BUILD"
ls -la "$NA_BUILD" || echo "ESP-IDF build directory not found"

[ -f "$NA_BUILD/bootloader/bootloader.bin" ] || { echo "ERROR: bootloader.bin not found" >&2; exit 1; }
[ -f "$NA_BUILD/partition_table/partition-table.bin" ] || { echo "ERROR: partition-table.bin not found" >&2; exit 1; }
[ -f "$NA_BUILD/network_adapter.bin" ] || { echo "ERROR: network_adapter.bin not found" >&2; exit 1; }

cp "$NA_BUILD/bootloader/bootloader.bin"            "$DIST/bootloader.bin"
cp "$NA_BUILD/partition_table/partition-table.bin"  "$DIST/partition-table.bin"
cp "$NA_BUILD/network_adapter.bin"                  "$DIST/network_adapter.bin"

# Check and copy buildroot images
echo "Checking buildroot images directory: $BR_IMAGES"
ls -la "$BR_IMAGES" || echo "Buildroot images directory not found"

[ -f "$BR_IMAGES/xipImage" ] || { echo "ERROR: xipImage not found" >&2; exit 1; }
[ -f "$BR_IMAGES/rootfs.cramfs" ] || { echo "ERROR: rootfs.cramfs not found" >&2; exit 1; }
[ -f "$BR_IMAGES/etc.jffs2" ] || { echo "ERROR: etc.jffs2 not found" >&2; exit 1; }

cp "$BR_IMAGES/xipImage"                           "$DIST/xipImage"
cp "$BR_IMAGES/rootfs.cramfs"                     "$DIST/rootfs.cramfs"
cp "$BR_IMAGES/etc.jffs2"                         "$DIST/etc.jffs2"

cp "$REPO_DIR/scripts/flash.sh"                    "$DIST/flash.sh"
chmod +x "$DIST/flash.sh"

cat > "$DIST/flash-offsets.txt" <<'EOF'
Flash offsets (partition_table.esp32s3.16m baked into this build):
  0x000000  bootloader.bin
  0x008000  partition-table.bin
  0x010000  network_adapter.bin
  0x0b0000  etc.jffs2
  0x120000  xipImage        (Linux kernel, XIP)
  0x600000  rootfs.cramfs   (16MB layout: larger than the 8MB default at 0x480000)
EOF

echo ""
echo "Build finished. Artifacts in dist/:"
ls -la "$DIST"