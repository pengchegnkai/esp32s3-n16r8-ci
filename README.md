# ESP32-S3 N16R8 Linux firmware — GitHub Actions build

Builds a full Linux system for **ESP32-S3 N16R8** boards (16MB FLASH / 8MB
PSRAM) using [jcmvbkbc/esp32-linux-build](https://github.com/jcmvbkbc/esp32-linux-build),
headlessly on GitHub Actions.

The firmware stack (same upstream branches as the official build scripts):

| Component | Source | Purpose |
|---|---|---|
| crosstool-NG toolchain | `jcmvbkbc/crosstool-NG @ xtensa-fdpic` | `xtensa-esp32s3-linux-uclibcfdpic` GCC |
| buildroot | `jcmvbkbc/buildroot @ xtensa-2024.08-fdpic` | Linux kernel (XIP) + cramfs rootfs + jffs2 `/etc` |
| esp-hosted | `jcmvbkbc/esp-hosted @ ipc-5.1.1` | WiFi coprocessor firmware (bootloader + partition table + network adapter) |

## N16R8 specifics

The upstream configs don't exactly match N16R8 (16MB flash + **8MB** PSRAM):

- `devkit-c1-8m.conf` → 8MB flash / 8MB PSRAM
- `box3.conf` → 16MB flash / 16MB PSRAM

This repo uses [`configs/n16r8.conf`](configs/n16r8.conf):

- **Kernel side**: `esp32s3_devkit_c1_8m` buildroot defconfig — PSRAM address
  calculation and DTB match an 8MB-PSRAM board.
- **Flash side**: custom `sdkconfig.defaults.esp32s3.16m8mpsram` — the 16MB
  partition table from the `16n16r` config with `CONFIG_LINUX_PSRAM_16M`
  switched to `CONFIG_LINUX_PSRAM_8M` (see [`configs/`](configs/) for both the
  derived file and the upstream original).

The `linux` partition starts at `0x120000` in both the 8MB and 16MB partition
tables, so the XIP kernel from the devkit-c1 build boots fine with the 16MB
layout; the larger tables just give the kernel ~4.9MB and the rootfs ~10MB.

## Usage

1. Push this repo to GitHub (any name).
2. **Actions → Build ESP32-S3 N16R8 Linux firmware → Run workflow**
   (also runs automatically on pushes that touch the workflow/build scripts).
3. First run takes roughly 2–3.5 hours (toolchain + kernel + rootfs + ESP-IDF,
   ~20GB disk). Later runs reuse the `actions/cache` entries and are much
   faster. Note: on private repos, Actions minutes are billed at 2× for
   Linux runners — a long first build consumes a significant share of the
   monthly quota.
4. Download the `esp32s3-n16r8-linux-firmware` artifact from the run summary.

## Flashing

Unzip the artifact and run:

```bash
./flash.sh /dev/ttyUSB0     # or the port your board shows up on
```

or flash manually with the offsets in `flash-offsets.txt`:

```
0x000000  bootloader.bin
0x008000  partition-table.bin
0x010000  network_adapter.bin
0x0b0000  etc.jffs2
0x120000  xipImage
0x600000  rootfs.cramfs     <- 16MB layout (NOT 0x480000 from 8MB guides)
```

Reset the board afterwards and watch the **UART0** console at 115200 baud
(the native USB port does not show the Linux console).

## WiFi setup

After Linux boots and you log in:

```bash
cat > /etc/wpa_supplicant.conf <<EOF
network={
        ssid="YOUR-SSID"
        psk="YOUR-PASSWORD"
}
EOF
reboot
```

Then connect over SSH.

## Local build (optional)

On any Debian/Ubuntu x86-64 machine with ~20GB free:

```bash
sudo apt-get install -y autoconf automake bc bison build-essential cmake flex gawk \
  git gperf help2man libncurses-dev libtool libtool-bin libusb-1.0-0 \
  python3 python3-venv rsync texinfo unzip wget cpio zlib1g-dev xz-utils bzip2
bash scripts/build.sh
```

## References

- https://github.com/jcmvbkbc/esp32-linux-build (build scripts this mirrors)
- https://github.com/jcmvbkbc/esp-hosted (WiFi coprocessor firmware)
- https://github.com/hpsaturn/esp32s3-linux (Docker-based alternative)