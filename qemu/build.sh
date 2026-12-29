#!/bin/bash
#
# Build a MiniDexed kernel (kernel8.img) for QEMU's raspi3b machine.
#
# Same system options as tools/build.sh uses for RPI=3, except that USE_SDHOST is
# left out (QEMU does not emulate the SDHOST controller) and circle-stdlib is
# configured with --qemu (adds -DNO_SDHOST -DLEAVE_QEMU_ON_HALT).
#
# Usage: qemu/build.sh [--full]
#   --full   rebuild circle-stdlib even if nothing in it changed
#   JOBS=N   N compilers at once (default: as many as there are processors)
#
# Needs the aarch64-none-elf toolchain in $TOOLCHAIN_DIR (default
# ~/toolchains: tools/toolchain.sh) or on PATH, and the submodules checked
# out (tools/submod.sh).
#
# Note: this configures circle-stdlib in place. A kernel built afterwards with
# tools/build.sh reconfigures it again for hardware, and vice versa.
#
set -e

REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/tools/toolchain.sh"
if ! use_toolchain aarch64-none-elf; then
	echo "aarch64-none-elf-gcc not found: put it in $TOOLCHAIN_DIR (notes/build.md), set TOOLCHAIN_DIR, or put it on PATH" >&2
	exit 1
fi
export PATH

cd "$REPO"
if [ ! -f circle-stdlib/configure ]; then
	echo "circle-stdlib submodule missing: run tools/submod.sh first" >&2
	exit 1
fi

# (rebuilt when its options or a patch of ours changed, or it was built for
# a Pi or by an older version of this script: circle-build.sh's stamp)
. tools/circle-build.sh
ARGS=(-r 3 --qemu --prefix aarch64-none-elf- -o ARM_ALLOW_MULTI_CORE)
if [ "$1" == "--full" ] || ! circle_is_built "${ARGS[@]}"; then
	echo "*** Configuring and building circle-stdlib for QEMU (raspi3b)"
	build_circle "${ARGS[@]}"
	(cd src && make clean)
fi

echo "*** Building MiniDexed"
cd src
make_kernel
ls -la kernel8.img kernel8.elf
