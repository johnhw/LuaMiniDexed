#!/bin/bash
#
# Build the hardware kernels for all Raspberry Pi models in a Linux-side build
# clone, the same way .github/workflows/build.yml does, and collect them in
# <clone>/sdcard/, after syncing this working tree into it. Takes ~20 minutes (circle-stdlib is rebuilt per model).
#
# Usage: notes/build-hw-all.sh [CLONE] [MODELS]
#   CLONE   default ~/build/MiniDexed
#   MODELS  default "5 4 3 2 1"; e.g. "4" to build only the Pi 4 kernel
#
set -ex
CLONE=${1:-$HOME/build/MiniDexed}
MODELS=${2:-5 4 3 2 1}
TC=$HOME/toolchains/arm-gnu-toolchain-13.3.rel1-x86_64
# The clone must have this working tree's code (sync-to-build-clone.sh
# defaults to the QEMU clone)
"$(dirname "$0")/sync-to-build-clone.sh" "$CLONE"

cd "$CLONE"
mkdir -p sdcard
for RPI in $MODELS; do
	if [ "$RPI" -gt 2 ]; then T=aarch64-none-elf; else T=arm-none-eabi; fi
	PATH=$TC-$T/bin:$PATH RPI=$RPI bash -ex build.sh
	cp src/kernel*.img sdcard/
done
ls -la sdcard
