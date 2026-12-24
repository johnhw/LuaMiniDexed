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

# circle-stdlib: the options for every model, and MiniDexed's patches
. ./circle-build.sh

# This model's own
OPTIONS=()
if [ "${RPI}" -gt "1" ]; then
    OPTIONS+=(-o ARM_ALLOW_MULTI_CORE)
fi

# For wireless access
if [ "${RPI}" == "3" ]; then
    OPTIONS+=(-o USE_SDHOST)
fi

# The USB ID of gadget mode (usb.gadget)
OPTIONS+=(-o USB_GADGET_VENDOR_ID=0x1209 -o USB_GADGET_DEVICE_ID_BASE=0xF043)

build_circle -r ${RPI} --prefix "${TOOLCHAIN_PREFIX}" "${OPTIONS[@]}"

# Build MiniDexed
cd src
make clean
make -j
ls *.img
cd ..
