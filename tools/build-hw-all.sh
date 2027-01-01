#!/bin/bash
#
# Build the hardware kernels for all Raspberry Pi models in a Linux-side build
# clone, the same way .github/workflows/build.yml does, and collect them in
# <clone>/sdcard/, after syncing this working tree into it. Takes ~20 minutes (circle-stdlib is rebuilt per model).
#
# Usage: tools/build-hw-all.sh [CLONE] [MODELS]
#   CLONE   default: this clone (another only when named: agents.md, no other clone is a default)
#   MODELS  default "5 4 3 2 1"; e.g. "4" to build only the Pi 4 kernel
# With SYNTH_CORE="dexed pad", these synth cores (src/cores/). Without the DX7's the
# kernels are <clone>/sdcard/kernel*-NAME.img, by the first: they are not to take the usual ones' place.
#
# With DX7_TOO=1, each model's kernel with the DX7 alone as well, in <clone>/sdcard/dx7/ (a release has both).
#
# JOBS=N: N compilers at once (default: as many as there are processors).
#
# With BLE=1, MIDI over Bluetooth LE in the kernels for a Pi 3 and 4 (after BLE=1 tools/submod.sh: src/ble/README.md).
#
set -ex
CLONE=${1:-$(cd "$(dirname "$0")/.." && pwd)}
MODELS=${2:-5 4 3 2 1}
. "$(dirname "$0")/toolchain.sh"
# The clone must have this working tree's code (sync-to-build-clone.sh
# defaults to the QEMU clone)
"$(dirname "$0")/sync-to-build-clone.sh" "$CLONE"

cd "$CLONE"
mkdir -p sdcard ${DX7_TOO:+sdcard/dx7}
for RPI in $MODELS; do
	if [ "$RPI" -gt 2 ]; then T=aarch64-none-elf; else T=arm-none-eabi; fi
	(use_toolchain $T || { echo "no $T toolchain (notes/build.md)" >&2; exit 1; }
	 RPI=$RPI bash -ex tools/build.sh)
	for k in src/kernel*.img; do
		k=${k#src/}
		case " ${SYNTH_CORE:-dexed} " in
		*" dexed "*)	cp "src/$k" sdcard/ ;;
		*)		cp "src/$k" "sdcard/${k%.img}-${SYNTH_CORE%% *}.img" ;;
		esac
	done
	[ -z "${DX7_TOO:-}" ] || {
		(use_toolchain $T && SYNTH_CORE=dexed RPI=$RPI bash -ex tools/build.sh)
		cp src/kernel*.img sdcard/dx7/
	}
done
ls -la sdcard
