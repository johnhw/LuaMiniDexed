#!/bin/bash
#
# Build the kernel for one Raspberry Pi model (src/kernel*.img), circle-stdlib
# first. In a clone on a Linux filesystem, with the model's toolchain on PATH
# (tools/build-hw-all.sh sees to both). circle-stdlib, and MiniDexed from clean,
# only when its options, its commits or our patches changed, or it was last built
# for another model or for QEMU (circle-build.sh's stamp, as qemu/build.sh does);
# else MiniDexed is built where it is (minutes saved for each kernel). --full: all again.
#
# Usage: RPI=N tools/build.sh [--full]      N: 1 to 5
#   JOBS=N N compilers at once (default: as many as there are processors)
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

ARGS=(-r "${RPI}" --prefix "${TOOLCHAIN_PREFIX}" "${OPTIONS[@]}")
FRESH=
if [ "${1:-}" == "--full" ] || ! circle_is_built "${ARGS[@]}"; then
    build_circle "${ARGS[@]}"
    FRESH=1
fi

# Build MiniDexed
cd src
[ -n "$FRESH" ] && make clean
make_kernel
ls *.img
