#!/bin/bash
# Flash the ESP32-S3 N16R8 Linux firmware with esptool.
# Usage: ./flash.sh [port]   (default port: /dev/ttyUSB0 or /dev/ttyACM0)
set -e
cd "$(dirname "$0")"

PORT="${1:-}"
if [ -z "$PORT" ]; then
	for p in /dev/ttyACM0 /dev/ttyUSB0; do
		[ -e "$p" ] && PORT="$p" && break
	done
fi
[ -n "$PORT" ] || { echo "Usage: $0 <serial-port>  (e.g. /dev/ttyUSB0)" >&2; exit 1; }

esptool.py --chip esp32s3 -p "$PORT" -b 921600 \
	write_flash \
	0x000000 bootloader.bin \
	0x008000 partition-table.bin \
	0x010000 network_adapter.bin \
	0x0b0000 etc.jffs2 \
	0x120000 xipImage \
	0x600000 rootfs.cramfs

echo ""
echo "Flashed. Reset the board and watch the UART0 console at 115200 baud."
echo "First boot flashes /etc via jffs2; then set WiFi in /etc/wpa_suppliant.conf"
echo "(see README)."