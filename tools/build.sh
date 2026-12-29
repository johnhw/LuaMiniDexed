#!/bin/bash
#
# Build the kernel for one Raspberry Pi model (src/kernel*.img), circle-stdlib
# first, from scratch. In a clone on a Linux filesystem, with the model's
# toolchain on PATH (tools/build-hw-all.sh sees to both).
#
# Usage: RPI=N tools/build.sh      N: 1 to 5
#   BLE=1  with MIDI over Bluetooth LE, on a Pi 3 or 4 (src/ble/README.md)
#
set -e
set -x
cd "$(dirname "$0")/.."

if [ -z "${RPI}" ] ; then
  echo "\$RPI missing, exiting"
  exit 1
fi

if [ "${RPI}" -gt "2" ]; then
    export TOOLCHAIN_PREFIX="aarch64-none-elf-"
else
    export TOOLCHAIN_PREFIX="arm-none-eabi-"
fi

# circle-stdlib: the options for every model, and MiniDexed's patches
. tools/circle-build.sh

# This model's own
OPTIONS=()
if [ "${RPI}" -gt "1" ]; then
    OPTIONS+=(-o ARM_ALLOW_MULTI_CORE)
fi

# For wireless access
if [ "${RPI}" == "3" ]; then
    OPTIONS+=(-o USE_SDHOST)
fi

build_circle -r ${RPI} --prefix "${TOOLCHAIN_PREFIX}" "${OPTIONS[@]}"

# Build MiniDexed
cd src
make clean
make -j
ls *.img
