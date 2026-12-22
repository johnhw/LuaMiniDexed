#!/bin/bash
#
# Build a MiniDexed kernel (kernel8.img) for QEMU's raspi3b machine.
#
# Same system options as ../build.sh uses for RPI=3, except that USE_SDHOST is
# left out (QEMU does not emulate the SDHOST controller) and circle-stdlib is
# configured with --qemu (adds -DNO_SDHOST -DLEAVE_QEMU_ON_HALT).
#
# Usage: qemu/build.sh [--full]
#   --full   reconfigure and rebuild circle-stdlib even if already set up for QEMU
#
# Needs the aarch64-none-elf toolchain in $TOOLCHAIN_DIR (default
# ~/toolchains: notes/toolchain.sh) or on PATH, and the submodules checked
# out (./submod.sh).
#
# Note: this configures circle-stdlib in place. A kernel built afterwards with
# ../build.sh reconfigures it again for hardware, and vice versa.
#
set -e

REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/notes/toolchain.sh"
if ! use_toolchain aarch64-none-elf; then
	echo "aarch64-none-elf-gcc not found: put it in $TOOLCHAIN_DIR (notes/build.md), set TOOLCHAIN_DIR, or put it on PATH" >&2
	exit 1
fi
export PATH

cd "$REPO"
if [ ! -f circle-stdlib/configure ]; then
	echo "circle-stdlib submodule missing: run ./submod.sh first" >&2
	exit 1
fi

CONFIG=circle-stdlib/libs/circle/Config.mk
# Must match build.sh. Circle is reconfigured when it changes: libraries
# built with another value would place the stacks and heap differently.
KERNEL_MAX_SIZE=0x600000
HEAP_BUCKETS=0x40,0x400,0x1000,0x4000,0x10000,0x40000,0x80000,0x100000,0x180000,0x200000,0x300000,0x400000,0x600000,0x800000,0xC00000,0x1000000
if [ "$1" == "--full" ] \
   || ! grep -q -- '-DLEAVE_QEMU_ON_HALT' "$CONFIG" 2>/dev/null \
   || ! grep -q '^RASPPI = 3' "$CONFIG" \
   || ! grep -q -- "-DKERNEL_MAX_SIZE=$KERNEL_MAX_SIZE" "$CONFIG" \
   || ! grep -q -- '-DNO_CALIBRATE_DELAY' "$CONFIG" \
   || ! grep -q -- '-DNO_BUSY_WAIT' "$CONFIG" \
   || ! grep -q -- '-DEXCLUDE_USB_AUDIO' "$CONFIG" \
   || ! grep -q -- "-DHEAP_BLOCK_BUCKET_SIZES=$HEAP_BUCKETS" "$CONFIG" \
   || ! grep -q -- '-ffp-contract=off' circle-stdlib/Config.mk 2>/dev/null
then
	echo "*** Configuring and building circle-stdlib for QEMU (raspi3b)"
	# build.sh's changes to Circle (src/patches/circle-*.diff). A changed
	# patch needs --full
	# (as build.sh: those applied taken off, the last first, then all applied)
	for P in $(ls -r src/patches/circle-*.diff); do
		(cd circle-stdlib/libs/circle && \
			(! git apply -R --check ../../../$P 2>/dev/null || git apply -R ../../../$P))
	done
	for P in src/patches/circle-*.diff; do
		(cd circle-stdlib/libs/circle && git apply ../../../$P)
	done
	for P in src/patches/hostap-*.diff; do
		(cd circle-stdlib/libs/circle/addon/wlan/hostap && \
			(git apply -R --check ../../../../../../$P 2>/dev/null || git apply ../../../../../../$P))
	done
	# and to circle-stdlib (newlib's optimisation: build.sh)
	for P in src/patches/stdlib-*.diff; do
		(cd circle-stdlib && \
			(git apply -R --check ../$P 2>/dev/null || git apply ../$P))
	done
	cd circle-stdlib
	make mrproper || true
	./configure -r 3 --qemu --prefix aarch64-none-elf- \
		-o USE_PWM_AUDIO_ON_ZERO -o SAVE_VFP_REGS_ON_IRQ -o REALTIME \
		-o SCREEN_DMA_BURST_LENGTH=1 -o ARM_ALLOW_MULTI_CORE \
		-o NO_CALIBRATE_DELAY -o NO_BUSY_WAIT -o KERNEL_MAX_SIZE=$KERNEL_MAX_SIZE \
		-o EXCLUDE_USB_STORAGE -o EXCLUDE_USB_AUDIO \
		-o HEAP_BLOCK_BUCKET_SIZES=$HEAP_BUCKETS
	make -j
	for addon in display wlan Properties; do
		(cd libs/circle/addon/$addon && (make clean || true) && make -j)
	done
	cd ..
	(cd src && make clean)
fi

echo "*** Building MiniDexed"
cd src
make -j
ls -la kernel8.img kernel8.elf
