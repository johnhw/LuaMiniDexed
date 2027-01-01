#!/bin/bash
#
# Build an SD card image for the Raspberry Pi 4 debug setup (notes/testing.md):
# CLONE/sdcard-rpi4.img, to write with Raspberry Pi Imager ("Use custom") or
# dd. One FAT32 partition holds:
#   - the Pi 4 boot files (Circle's boot/: firmware, armstub8-rpi4.bin),
#     src/config.txt and CLONE/sdcard/kernel8-rpi4.img (build it first:
#     tools/build-hw-all.sh CLONE 4);
#   - cmdline.txt with the serial debug log and console on GPIO14/15
#     (logdev=ttyS1, 115200 baud);
#   - what qemu/make-sd.sh puts on the QEMU card (the settings, the tests'
#     start-up performance, the in-kernel tests and their data, the example
#     scripts, the performances; no copies of the Lua modules, which are
#     built in), with sound.device = "pwm" (the headphone jack), Wi-Fi and
#     FTP on;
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
# Usage: tools/make-hw-sd.sh [-c CLONE] [-t] [-s SIZE] [key=value ...]
#   -c CLONE  the clone whose kernels and boot files go on it (default: this one; another only when named)
#   -t        the QEMU test voice banks instead of getsysex.sh's
#   -s SIZE   the image size (default 256M)
#   key=value more settings, as qemu/make-sd.sh takes them (e.g.
#             engine.tone_generators=8 debug.demo=true)
#
set -e

REPO=$(cd "$(dirname "$0")/.." && pwd)
CLONE=$REPO
VOICES=none
SIZE=256M
while getopts "c:ts:" opt; do
	case $opt in
	c) CLONE=$OPTARG ;;
	t) VOICES=test ;;
	s) SIZE=$OPTARG ;;
	*) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0" >&2; exit 1 ;;
	esac
done
shift $((OPTIND-1))

CACHE=${HW_CACHE:-$HOME/build/hw-cache}
KERNEL=$CLONE/sdcard/kernel8-rpi4.img
IMG=$CLONE/sdcard-rpi4.img
export MTOOLS_SKIP_CHECK=1

[ -f "$KERNEL" ] || { echo "no $KERNEL: run tools/build-hw-all.sh $CLONE 4" >&2; exit 1; }
"$REPO/tools/sync-to-build-clone.sh" "$CLONE" >/dev/null

# The boot files (the firmware, the Pi 4's armstub, config.txt), cmdline.txt
# with the serial log and console, and the WLAN firmware, as the release's
# card has them (tools/stage-card.sh; the downloads cached)
BOOTFILES=$(mktemp -d)
trap 'rm -rf "$BOOTFILES"' EXIT
HW_CACHE=$CACHE CMDLINE_EXTRA="logdev=ttyS1 loglevel=4" \
	bash "$CLONE/tools/stage-card.sh" -p boot,cmdline,firmware "$CLONE" "$BOOTFILES"
if [ ! -f "$CACHE/wpa_supplicant.conf" ]; then
	cp "$CLONE/circle-stdlib/libs/circle/addon/wlan/sample/hello_wlan/wpa_supplicant.conf" "$CACHE/"
	echo "NOTE: fill in your network in $CACHE/wpa_supplicant.conf, then run this again" >&2
fi

# The voice banks
if [ "$VOICES" = none ]; then	# (it fetches those that are not there)
	(cd "$CACHE" && sh "$CLONE/tools/getsysex.sh")
fi

# The QEMU card's contents, on a partitioned image
(cd "$CLONE" && SD_IMG=$IMG SD_SIZE=$SIZE SD_PART=1 SD_SOUND=pwm SD_VOICES=$VOICES \
	qemu/make-sd.sh network.enabled=true network.ftp=true "$@" >/dev/null)
MT="$IMG@@1M"

mcopy -s -i "$MT" "$BOOTFILES"/* ::/
mcopy -i "$MT" "$KERNEL" "$CACHE/wpa_supplicant.conf" ::/
if [ "$VOICES" = none ]; then
	mcopy -s -i "$MT" "$CACHE"/sysex/voice/* ::/sysex/voice/
fi

echo "Created $IMG ($SIZE): kernel of $(date -r "$KERNEL" '+%F %T')"
if grep -q '"my-ssid"' "$CACHE/wpa_supplicant.conf"; then
	echo "NOTE: $CACHE/wpa_supplicant.conf is still the template: no Wi-Fi" >&2
fi
