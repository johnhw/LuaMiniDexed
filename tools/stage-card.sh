#!/bin/bash
#
# Writes the SD card's files of a build (all but the kernels) into DEST:
# what the release's card (tools/package-release.sh) and CI's artifact
# (.github/workflows/build.yml) hold, and the parts tools/make-hw-sd.sh
# shares. CLONE is the build clone (its Circle, src/config, tools, examples).
#
# Usage: tools/stage-card.sh [-b BOARD] [-p PARTS] CLONE DEST
#   -b BOARD  the card's minidexed.lua with board = "BOARD" (hwconfig/BOARD.lua: the
#             release's hardware is luaminidexed) and a new user's settings
#             (below). Without, src/config/minidexed.lua's (the defaults, but for midi.learn_pickup)
#   -p PARTS  only these (a comma list; default all of them):
#     boot          Circle's boot files (built in CLONE if missing: the
#                   firmware downloaded, the armstub built), the Pi 4's
#                   newer firmware (Pi4Firmware, below), config.txt
#     cmdline       cmdline.txt ($CMDLINE_EXTRA before the release's options)
#     settings      minidexed.lua (and as minidexed.last-good.lua), performance.lua
#     tools         tools/ (ini2lua.py and schema.json), getsysex.sh
#     boards        boards/ (the board presets, hwconfig/*.lua)
#     library       lua/library/ (the example scripts; no Lua modules in
#                   lua/: they are built into the kernel), pictures/, and
#                   lua/scripts/, tuning/, sysex/voice/ and sysex/library/, the user's
#     performances  performance/ (Soundplantage's, from $SOUNDPLANTAGE,
#                   default ~/build/Soundplantage, cloned there if missing;
#                   converted to Lua) and its PDFs; First Light, the start-up one; and the showcase
#                   (examples/performances): those whose synths the kernels have, $SYNTH_CORE (default dexed)
#     firmware      firmware/ (the Wi-Fi firmware: downloaded once into
#                   $HW_CACHE/firmware if HW_CACHE is set, else into DEST)
#     wifi          wpa_supplicant.conf: the template, to fill in
#
# Needs python3, make and git (and the aarch64-none-elf toolchain, for the
# armstub: tools/toolchain.sh); the network for the downloads.
#
set -e
BOARD=
PARTS=boot,cmdline,settings,tools,boards,library,performances,firmware,wifi
while getopts "b:p:" opt; do
	case $opt in
	b) BOARD=$OPTARG ;;
	p) PARTS=$OPTARG ;;
	*) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0" >&2; exit 1 ;;
	esac
done
shift $((OPTIND-1))
CLONE=$(cd "$1" && pwd) && DEST=$2
[ -n "$DEST" ] || { sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0" >&2; exit 1; }
mkdir -p "$DEST" && DEST=$(cd "$DEST" && pwd)
CIRCLE=$CLONE/circle-stdlib/libs/circle
SOUNDPLANTAGE=${SOUNDPLANTAGE:-$HOME/build/Soundplantage}
# github.com/raspberrypi/firmware at 21 December 2026 (start4*.elf: 11 December)
Pi4Firmware=9e4cd2592a1012a79b70e1abe6ed71953c4a0c37
Pi4Sums="9ea79d7e61afc31a9a7c4c33c6fc8d80442399c1e575860843263775e82c30d6  bcm2711-rpi-4-b.dtb
fe3ef77cb8aa01326289f4e949b677fa9c668f916a7359c44882d9b135010e0b  bcm2711-rpi-400.dtb
e573c4641a5624e46b6aa29fac283ac1864be86ae9f9974c306256e85ddb3897  bcm2711-rpi-cm4.dtb
c7ef88436750a443456256b3565341032969dfc985e141def01c87db3821beea  fixup4.dat
35bc1b1e28cbb8ce0b8b6ffbc9bf879d135ff8cd5f85937a1dddf9908fe6b3ff  fixup4cd.dat
b9c512d0dd89c294a019e648ae9d6c7651177de151e0a72be5ffb157a6cbdcd7  start4.elf
ed0b743954a5379de9b34383a762830396183814c385c46e7c109242400e30cb  start4cd.elf"
part() { [[ ",$PARTS," == *",$1,"* ]]; }
# all_there DIR NAME...: each of these is there, and not empty. (Circle's makefiles fetch with wget -O, which leaves an
# empty file where it failed, and the one for boot/ then goes on and ends well)
all_there() {
	local dir=$1 f
	shift
	[ $# -gt 0 ] || return 1
	for f in "$@"; do [ -s "$dir/$f" ] || return 1; done
}

if part boot; then
	BOOT=$CIRCLE/boot
	# (the names that its makefile fetches)
	FILES=$(make -s --no-print-directory -C "$BOOT" --eval='names: ; @echo $(FILES) $(OVERLAYS)' names)
	# shellcheck disable=SC2086
	if ! all_there "$BOOT" $FILES; then
		make -C "$BOOT" && all_there "$BOOT" $FILES ||
			{ rm -f "$BOOT/start4.elf"; echo "stage-card.sh: the boot files did not all download ($BOOT): run it again" >&2; exit 1; }
	fi
	if [ ! -f "$BOOT/armstub8-rpi4.bin" ]; then
		. "$CLONE/tools/toolchain.sh"
		(use_toolchain aarch64-none-elf || { echo "stage-card.sh: no aarch64-none-elf toolchain, for the armstub" >&2; exit 1; }
		 cd "$BOOT" && make armstub64)
	fi
	# (not boot/'s own sources and notes, nor Circle's sample configs)
	for f in "$BOOT"/*; do
		case $(basename "$f") in
		Makefile|README|armstub|config*.txt|COPYING.linux|pi4-firmware-*) ;;
		*) cp -r "$f" "$DEST/" ;;
		esac
	done
	# The Pi 4's firmware, newer than Circle's (30 April 2025): from a reset
	# to the first notes 1.4 s sooner (notes/performance.md, The boot). The
	# other models keep Circle's: this one was tried on a Pi 4 only.
	PI4=${HW_CACHE:-$BOOT}/pi4-firmware-${Pi4Firmware:0:12}
	mkdir -p "$PI4"
	if ! (cd "$PI4" && sha256sum --quiet -c <<< "$Pi4Sums") >/dev/null 2>&1; then
		while read -r _ f; do
			curl -fsSL --retry 3 -o "$PI4/$f" \
				"https://github.com/raspberrypi/firmware/raw/$Pi4Firmware/boot/$f"
		done <<< "$Pi4Sums"
		(cd "$PI4" && sha256sum --quiet -c <<< "$Pi4Sums") ||
			{ echo "stage-card.sh: the Pi 4's firmware did not download whole" >&2; exit 1; }
	fi
	while read -r _ f; do cp "$PI4/$f" "$DEST/"; done <<< "$Pi4Sums"
	cp "$CLONE/src/config.txt" "$DEST/"
fi
if part cmdline; then
	# fast=true: the CPU at full speed (without it, Circle's speed is the
	# lowest once the Pi has been above socmaxtemp, for good); socmaxtemp:
	# above it, 600 MHz until 3 C cooler (default 60, most 78).
	# docs/configuring.md, Heat.
	echo "${CMDLINE_EXTRA:+$CMDLINE_EXTRA }usbspeed=full fast=true socmaxtemp=78" > "$DEST/cmdline.txt"
fi
if part settings; then
	cp "$CLONE/src/config/performance.lua" "$DEST/"
	if [ -n "$BOARD" ]; then
		[ -f "$CLONE/hwconfig/$BOARD.lua" ] || { echo "stage-card.sh: no board preset hwconfig/$BOARD.lua" >&2; exit 1; }
		# and what a new user is best served by: the network (Wi-Fi waits
		# for wpa_supplicant.conf to be filled in), the last 15 minutes
		# always there to save, MIDI seen on the LCD, and (below too) a learnt
		# knob that takes its value up where it is, and does not jump
		python3 "$CLONE/tools/ini2lua.py" config --defaults --set "board=\"$BOARD\"" \
			--set network.enabled=true --set 'record.mode="loop"' --set record.seconds=900 \
			--set display.midi_activity=true --set midi.learn_pickup=true -o "$DEST/minidexed.lua"
	else
		python3 "$CLONE/tools/ini2lua.py" config --defaults --set midi.learn_pickup=true -o "$DEST/minidexed.lua"
	fi
	# (the settings used if the first edit of them cannot run; MiniDexed keeps
	# its own from the first boot that lasts a minute)
	cp "$DEST/minidexed.lua" "$DEST/minidexed.last-good.lua"
fi
if part tools; then
	# the porting script for the ini files of older versions, with the
	# settings' layout it reads
	mkdir -p "$DEST/tools"
	cp "$CLONE/tools/ini2lua.py" "$CLONE/tools/schema.json" "$DEST/tools/"
	cp "$CLONE/tools/getsysex.sh" "$DEST/"
fi
if part boards; then
	mkdir -p "$DEST/boards"		# board = "NAME" in minidexed.lua
	cp "$CLONE"/hwconfig/*.lua "$DEST/boards/"
fi
if part library; then
	# The Lua modules are built into the kernel: none on the card (a copy of
	# one in SD:/lua/ replaces it; docs/using_lua.md). The example scripts
	# are loaded only by a performance that names them (its load_scripts),
	# or by a setting (screen.dashboard). The pictures: the splash
	# (screen.splash), the dashboard's title.
	mkdir -p "$DEST/lua/library" "$DEST/pictures"
	cp "$CLONE"/examples/scripts/*.lua "$DEST/lua/library/"
	cp "$CLONE"/examples/pictures/*.lua "$DEST/pictures/"
	mkdir -p "$DEST/sysex/voice" "$DEST/sysex/library"
	mkdir -p "$DEST/lua/scripts" "$DEST/tuning"
	echo "Your scripts (.lua) that are loaded at every start. The examples are in lua/library." > "$DEST/lua/scripts/README.txt"
	echo "Your Scala files (.scl, .kbm): a TG's menu, Scale, or tuning.scale in minidexed.lua." > "$DEST/tuning/README.txt"
	echo "Collections of voices, as they come: .syx files, folders, zips. TG menu, Library." > "$DEST/sysex/library/README.txt"
fi
if part performances; then
	SOUNDPLANTAGE=$SOUNDPLANTAGE "$CLONE/tools/soundplantage.sh" >/dev/null
	cp -r "$SOUNDPLANTAGE/performance" "$SOUNDPLANTAGE"/*.pdf "$DEST/"
	# (ini files, as older versions read them: converted)
	python3 "$CLONE/tools/ini2lua.py" performance "$DEST/performance" >/dev/null
	find "$DEST/performance" -type f -iname '*.ini' -delete
	# (the start-up performance, to have again once another is used at the start)
	mkdir -p "$DEST/performance/127_LuaMiniDexed"
	cp "$CLONE/src/config/performance.lua" "$DEST/performance/127_LuaMiniDexed/000001_First Light.lua"
	mkdir -p "$DEST/performance/126_Showcase"
	for f in "$CLONE"/examples/performances/126_Showcase/*.lua; do
		HAS=1
		for s in $(sed -n 's/.*synth = "\([a-z0-9_]*\)".*/\1/p' "$f"); do [[ " ${SYNTH_CORE:-dexed} " == *" $s "* ]] || HAS=; done
		[ -z "$HAS" ] || cp "$f" "$DEST/performance/126_Showcase/"
	done
fi
if part firmware; then
	FW=${HW_CACHE:+$HW_CACHE/firmware}
	FW=${FW:-$DEST/firmware}
	mkdir -p "$FW" "$DEST/firmware"
	# (its makefile stops at the first that fails: with the last one there, all are)
	LAST="brcmfmac43455-sdio.raspberrypi,5-model-b.clm_blob"
	all_there "$FW" brcmfmac43455-sdio.bin "$LAST" || make -C "$FW" -f "$CIRCLE/addon/wlan/firmware/Makefile" ||
		{ rm -f "$FW/$LAST"; echo "stage-card.sh: the Wi-Fi firmware did not all download ($FW): run it again" >&2; exit 1; }
	[ "$FW" = "$DEST/firmware" ] || cp "$FW"/* "$DEST/firmware/"
fi
if part wifi; then
	# (the template, never a configured one: $HW_CACHE has a real network's)
	cp "$CLONE/src/config/wpa_supplicant.conf" "$DEST/"
fi
