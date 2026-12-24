#!/bin/bash
#
# Writes the SD card's files of a build (all but the kernels) into DEST:
# what the release's card (tools/package-release.sh) and CI's artifact
# (.github/workflows/build.yml) hold, and the parts tools/make-hw-sd.sh
# shares. CLONE is the build clone (its Circle, src/config, tools, examples).
#
# Usage: tools/stage-card.sh [-b BOARD] [-p PARTS] CLONE DEST
#   -b BOARD  the card's minidexed.lua with board preset hwconfig/BOARD.lua's
#             settings in place (its "path = value" lines, one setting
#             each), and its lines after the last of them appended: the
#             release's hardware is -b luaminidexed; and a new user's settings
#             (below). Without, the defaults
#             (src/config/minidexed.lua) as they are
#   -p PARTS  only these (a comma list; default all of them):
#     boot          Circle's boot files (built in CLONE if missing: the
#                   firmware downloaded, the armstub built), config.txt
#     cmdline       cmdline.txt ($CMDLINE_EXTRA before the release's options)
#     settings      minidexed.lua (and as minidexed.last-good.lua), performance.lua
#     tools         tools/ (ini2lua.py and schema.json), getsysex.sh
#     boards        boards/ (the board presets, hwconfig/*.lua)
#     library       lua/library/ (the example scripts; no Lua modules in
#                   lua/: they are built into the kernel), pictures/
#     performances  performance/ (Soundplantage's, from $SOUNDPLANTAGE,
#                   default ~/build/Soundplantage, cloned there if missing;
#                   converted to Lua) and its PDFs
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
part() { [[ ",$PARTS," == *",$1,"* ]]; }

if part boot; then
	BOOT=$CIRCLE/boot
	[ -f "$BOOT/start4.elf" ] || (cd "$BOOT" && make)
	if [ ! -f "$BOOT/armstub8-rpi4.bin" ]; then
		. "$CLONE/tools/toolchain.sh"
		(use_toolchain aarch64-none-elf || { echo "stage-card.sh: no aarch64-none-elf toolchain, for the armstub" >&2; exit 1; }
		 cd "$BOOT" && make armstub64)
	fi
	# (not boot/'s own sources and notes, nor Circle's sample configs)
	for f in "$BOOT"/*; do
		case $(basename "$f") in
		Makefile|README|armstub|config*.txt|COPYING.linux) ;;
		*) cp -r "$f" "$DEST/" ;;
		esac
	done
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
		preset=$CLONE/hwconfig/$BOARD.lua
		[ -f "$preset" ] || { echo "stage-card.sh: no board preset $preset" >&2; exit 1; }
		sets=()
		while IFS= read -r line; do
			sets+=(--set "${line/ = /=}")
		done < <(grep -E '^[a-z_][a-z0-9_.]* = ' "$preset")
		# and what a new user is best served by: the network (Wi-Fi waits
		# for wpa_supplicant.conf to be filled in), the last 15 minutes
		# always there to save, MIDI seen on the LCD
		sets+=(--set network.enabled=true --set 'record.mode="loop"' --set record.seconds=900
		       --set display.midi_activity=true)
		[ ${#sets[@]} -gt 0 ] || { echo "stage-card.sh: no settings in $preset" >&2; exit 1; }
		python3 "$CLONE/tools/ini2lua.py" config --defaults "${sets[@]}" -o "$DEST/minidexed.lua"
		last=$(grep -nE '^[a-z_][a-z0-9_.]* = ' "$preset" | tail -1 | cut -d: -f1)
		tail -n +$((last + 1)) "$preset" >> "$DEST/minidexed.lua"
	else
		cp "$CLONE/src/config/minidexed.lua" "$DEST/"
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
fi
if part performances; then
	[ -d "$SOUNDPLANTAGE/performance" ] ||
		git clone -q --depth 1 https://github.com/Banana71/Soundplantage "$SOUNDPLANTAGE"
	cp -r "$SOUNDPLANTAGE/performance" "$SOUNDPLANTAGE"/*.pdf "$DEST/"
	# (ini files, as older versions read them: converted)
	python3 "$CLONE/tools/ini2lua.py" performance "$DEST/performance" >/dev/null
	find "$DEST/performance" -type f -iname '*.ini' -delete
fi
if part firmware; then
	FW=${HW_CACHE:+$HW_CACHE/firmware}
	FW=${FW:-$DEST/firmware}
	mkdir -p "$FW" "$DEST/firmware"
	[ -f "$FW/brcmfmac43455-sdio.bin" ] ||
		(cd "$FW" && make -f "$CIRCLE/addon/wlan/firmware/Makefile")
	[ "$FW" = "$DEST/firmware" ] || cp "$FW"/* "$DEST/firmware/"
fi
if part wifi; then
	# (the template, never a configured one: $HW_CACHE has a real network's)
	cp "$CLONE/src/config/wpa_supplicant.conf" "$DEST/"
fi
