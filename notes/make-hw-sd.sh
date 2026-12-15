#!/bin/bash
#
# Build an SD card image for the Raspberry Pi 4 debug setup (notes/testing.md):
# CLONE/sdcard-rpi4.img, to write with Raspberry Pi Imager ("Use custom") or
# dd. One FAT32 partition holds:
#   - the Pi 4 boot files (Circle's boot/: firmware, armstub8-rpi4.bin),
#     src/config.txt and CLONE/sdcard/kernel8-rpi4.img (build it first:
#     notes/build-hw-all.sh CLONE 4);
#   - cmdline.txt with the serial debug log and console on GPIO14/15
#     (logdev=ttyS1, 115200 baud);
#   - what qemu/make-sd.sh puts on the QEMU card (the settings, the default
#     performance, the Lua modules, the tests and their data, the
#     performances), with sound.device = "pwm" (the headphone jack), Wi-Fi
#     and FTP on;
#   - the WLAN firmware and wpa_supplicant.conf;
#   - the voice banks of getsysex.sh (or with -t the QEMU test banks, for
#     the MIDI and menu tests).
#
# Downloads (the boot firmware, the WLAN firmware, the voice banks) are made
# once, into Circle's boot/ and $HW_CACHE (default ~/build/hw-cache).
#
# Your Wi-Fi network goes in $HW_CACHE/wpa_supplicant.conf: the first run
# puts Circle's template there, to fill in (ssid, psk, country). It is kept
# outside the repository: never commit it.
#
# Usage: notes/make-hw-sd.sh [-c CLONE] [-t] [-s SIZE] [key=value ...]
#   -c CLONE  the hardware build clone (default ~/build/MiniDexed)
#   -t        the QEMU test voice banks instead of getsysex.sh's
#   -s SIZE   the image size (default 256M)
#   key=value more settings, as qemu/make-sd.sh takes them (e.g.
#             engine.tone_generators=8 debug.demo=true)
#
set -e

REPO=$(cd "$(dirname "$0")/.." && pwd)
CLONE=$HOME/build/MiniDexed
VOICES=none
SIZE=256M
while getopts "c:ts:" opt; do
	case $opt in
	c) CLONE=$OPTARG ;;
	t) VOICES=test ;;
	s) SIZE=$OPTARG ;;
	*) sed -n '2,33p' "$0" >&2; exit 1 ;;
	esac
done
shift $((OPTIND-1))

CACHE=${HW_CACHE:-$HOME/build/hw-cache}
TC=$HOME/toolchains/arm-gnu-toolchain-13.3.rel1-x86_64-aarch64-none-elf/bin
BOOT=$CLONE/circle-stdlib/libs/circle/boot
KERNEL=$CLONE/sdcard/kernel8-rpi4.img
IMG=$CLONE/sdcard-rpi4.img
export MTOOLS_SKIP_CHECK=1

[ -f "$KERNEL" ] || { echo "no $KERNEL: run notes/build-hw-all.sh $CLONE 4" >&2; exit 1; }
"$REPO/notes/sync-to-build-clone.sh" "$CLONE" >/dev/null

# The boot firmware and the Pi 4's armstub
if [ ! -f "$BOOT/start4.elf" ]; then
	(cd "$BOOT" && make)
fi
if [ ! -f "$BOOT/armstub8-rpi4.bin" ]; then
	(cd "$BOOT" && PATH=$TC:$PATH make armstub64)
fi

# The WLAN firmware
mkdir -p "$CACHE/firmware"
if [ ! -f "$CACHE/firmware/brcmfmac43455-sdio.bin" ]; then
	(cd "$CACHE/firmware" && make -f "$CLONE/circle-stdlib/libs/circle/addon/wlan/firmware/Makefile")
fi
if [ ! -f "$CACHE/wpa_supplicant.conf" ]; then
	cp "$CLONE/circle-stdlib/libs/circle/addon/wlan/sample/hello_wlan/wpa_supplicant.conf" "$CACHE/"
	echo "NOTE: fill in your network in $CACHE/wpa_supplicant.conf, then run this again" >&2
fi

# The voice banks
if [ "$VOICES" = none ] && [ ! -d "$CACHE/sysex/voice" ]; then
	(cd "$CACHE" && sh "$CLONE/getsysex.sh")
fi

# The QEMU card's contents, on a partitioned image
(cd "$CLONE" && SD_IMG=$IMG SD_SIZE=$SIZE SD_PART=1 SD_SOUND=pwm SD_VOICES=$VOICES \
	qemu/make-sd.sh network.enabled=true network.ftp=true "$@" >/dev/null)
MT="$IMG@@1M"

# The boot files (not the boot/ directory's own sources)
for f in "$BOOT"/*; do
	case "$(basename "$f")" in
	Makefile|README|armstub|config32.txt|config64.txt|COPYING.linux) ;;
	*) mcopy -s -i "$MT" "$f" ::/ ;;
	esac
done
mcopy -i "$MT" "$CLONE/src/config.txt" "$KERNEL" ::/
printf 'logdev=ttyS1 loglevel=4 usbspeed=full fast=true socmaxtemp=78\n' > "$CLONE/cmdline-rpi4.txt"
mcopy -i "$MT" "$CLONE/cmdline-rpi4.txt" ::/cmdline.txt
mmd -i "$MT" ::/firmware
mcopy -i "$MT" "$CACHE"/firmware/* ::/firmware/
mcopy -i "$MT" "$CACHE/wpa_supplicant.conf" ::/
if [ "$VOICES" = none ]; then
	mcopy -s -i "$MT" "$CACHE"/sysex/voice/* ::/sysex/voice/
fi

echo "Created $IMG ($SIZE): kernel of $(date -r "$KERNEL" '+%F %T')"
if grep -q '"my-ssid"' "$CACHE/wpa_supplicant.conf"; then
	echo "NOTE: $CACHE/wpa_supplicant.conf is still the template: no Wi-Fi" >&2
fi
