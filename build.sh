#!/bin/bash

set -e
set -x

if [ -z "${RPI}" ] ; then
  echo "\$RPI missing, exiting"
  exit 1
fi

if [ "${RPI}" -gt "2" ]; then
    export TOOLCHAIN_PREFIX="aarch64-none-elf-"
else
    export TOOLCHAIN_PREFIX="arm-none-eabi-"
fi

# Define system options. NO_CALIBRATE_DELAY: Circle's delay loop calibration
# (a quarter of a second at boot) only logs a "SpeedFactor"
OPTIONS="-o USE_PWM_AUDIO_ON_ZERO -o SAVE_VFP_REGS_ON_IRQ -o REALTIME -o SCREEN_DMA_BURST_LENGTH=1 -o NO_CALIBRATE_DELAY"
# NO_BUSY_WAIT: the SD card and USB drivers yield to other tasks while they
# wait, so the main loop keeps playing during an FTP upload or a file save
# (all of MiniDexed's file and USB work is in tasks on core 0). Must match
# qemu/build.sh.
OPTIONS="${OPTIONS} -o NO_BUSY_WAIT"
# USB audio is not used: left out of Circle (some audio interfaces'
# descriptors reach asserts in Circle's USB audio parser: a halt, at every
# boot while plugged in). USB storage is in (recordings, storage.lua): an
# empty card reader (in a hub or dock) held the main loop 10 s at each
# plug-in, now none (circle-usb-storage.diff: no medium, no wait; else 2 s
# at most). Must match qemu/build.sh.
OPTIONS="${OPTIONS} -o EXCLUDE_USB_AUDIO"
if [ "${RPI}" -gt "1" ]; then
    OPTIONS="${OPTIONS} -o ARM_ALLOW_MULTI_CORE"
fi

# The heap's block sizes: a freed block bigger than the largest is lost
# (Circle's heap), so Lua's are kept to 16 MB (luaengine.cpp). Must match
# qemu/build.sh.
OPTIONS="${OPTIONS} -o HEAP_BLOCK_BUCKET_SIZES=0x40,0x400,0x1000,0x4000,0x10000,0x40000,0x80000,0x100000,0x180000,0x200000,0x300000,0x400000,0x600000,0x800000,0xC00000,0x1000000"

# For wireless access
if [ "${RPI}" == "3" ]; then
    OPTIONS="${OPTIONS} -o USE_SDHOST"
fi

# USB Vendor and Device ID for use with USB Gadget Mode
source USBID.sh
if [ "${USB_VID}" ] ; then
	OPTIONS="${OPTIONS} -o USB_GADGET_VENDOR_ID=${USB_VID}"
fi
if [ "${USB_DID}" ] ; then
	OPTIONS="${OPTIONS} -o USB_GADGET_DEVICE_ID_BASE=${USB_DID}"
fi

# MiniDexed's changes to Circle (src/patches/circle-*.diff), each applied once:
# emmc-poll: the SD card's start is polled every 10 ms, not 500 ms (boot time);
# tcp-ack: an ACK of one byte of data is counted (a 1-byte last segment hung);
# i2c-timeout: an I2C transfer gives up in time (a stuck bus hung the main loop)
# accept-timeout: CSocket::AcceptWithTimeout (a passive FTP transfer the
# client never opened held its FTP worker for ever)
# fatfs-cache: FatFs's single sectors (directories, the FAT) are cached: each
# read from the SD card takes about 0.23 ms on a Pi 4, and every file opened
# looks its path up again
# clock-overflow: on AArch64 the microsecond clock no longer overflows (it
# jumped back to 0 after 95 hours on a Pi 4: the scheduler stopped)
# log-lines: CLogger::RegisterLineHandler, each line with its severity
# (the HDMI console colours the log by it: notes/hdmi.md)
# dma-source-stride: SetupMemCopy2D's source may skip bytes after each
# block too (the HDMI console scrolls a narrow pane's pixels by DMA), and
# its cache clean may be left to the caller (bCleanSource: the console
# cleans only the rows it drew)
# sound-underruns: CSoundBaseDevice::GetUnderruns, the chunks filled with
# silence (md_audio_underruns: cpuguard.state, and the screen's Stats)
# usb-robust: what a USB device or hub sends cannot halt the system: an
# empty name string, a hub's over-current or supply change, a status read
# that fails, a MIDI packet size under 4, HID report descriptors that are
# truncated, too long or describe more axes, hats or buttons than fit
# usb-robust2: a HID device (a keyboard) or a hub is not stopped for good by
# one transfer error (its keys let go, the request again in 500 ms), and a
# hub port switched off by an over-current is powered again once it has gone
# tcp-fin: a TCP receive tells an orderly close (FIN) from a reset (an FTP
# upload cut short by a reset is not taken as complete)
# hd44780-fast: an HD44780's character in a run sent without its address, and
# a byte over I2C in one transfer with one wait (about 4 times quicker)
# ssd1306-changes: an SSD1306 sent only the columns a write changed, not its
# whole frame each time (an SSD1305's 132x64 frame no longer overruns)
# (Circle's tracked files are reset first, then all applied in order: every
# change in it is these patches', and a patch changed since a tree had it,
# or one on top of another, as usb-robust2 on usb-robust, could be neither
# taken off nor applied)
(cd circle-stdlib/libs/circle && git checkout -- .)
for P in src/patches/circle-*.diff; do
	(cd circle-stdlib/libs/circle && git apply ../../../$P)
done
# and to its WLAN's hostap (a submodule of Circle's: src/patches/hostap-*.diff):
# wpa-ssid: CWPASupplicant::GetSSID, the network connected to (md_net_ssid)
for P in src/patches/hostap-*.diff; do
	(cd circle-stdlib/libs/circle/addon/wlan/hostap && \
		(git apply -R --check ../../../../../../$P 2>/dev/null || git apply ../../../../../../$P))
done

# MiniDexed's changes to circle-stdlib (src/patches/stdlib-*.diff):
# newlib-O2: newlib built with -O2 (its CFLAGS gave none: the C library and
# libm ran unoptimised, expf about 150 cycles) and -ffp-contract=off (no
# fused multiply-adds: libm's results stay the same, bit for bit)
for P in src/patches/stdlib-*.diff; do
	(cd circle-stdlib && \
		(git apply -R --check ../$P 2>/dev/null || git apply ../$P))
done

# Build circle-stdlib library
cd circle-stdlib/
make mrproper || true
./configure -r ${RPI} --prefix "${TOOLCHAIN_PREFIX}" ${OPTIONS} -o KERNEL_MAX_SIZE=0x600000
make -j

# Build additional libraries
cd libs/circle/addon/display/
make clean || true
make -j

cd ../wlan/
make clean || true
make -j

cd ../Properties/
make clean || true
make -j
cd ../../../..

cd ..

# Build MiniDexed
cd src
make clean
echo "***** DEBUG *****"
env
rm -rf ./gcc-* || true
grep -r 'aarch64-none-elf' . || true
find . -type d -name 'aarch64-none-elf' || true
make -j
ls *.img
cd ..
