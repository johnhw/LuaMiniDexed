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

# MiniDexed's change to Circle (src/patches/circle-emmc-poll.diff): the SD
# card's start is polled every 10 ms, not 500 ms (boot time). Applied once.
(cd circle-stdlib/libs/circle && \
	(git apply -R --check ../../../src/patches/circle-emmc-poll.diff 2>/dev/null || \
	 git apply ../../../src/patches/circle-emmc-poll.diff))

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

cd ../sensor/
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
