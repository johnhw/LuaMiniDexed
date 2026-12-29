#!/bin/bash
#
# Create a FAT32 SD card image for running MiniDexed in QEMU: qemu/out/sd.img
#
# Contents: src/config/minidexed.lua (with sound.device = "null", as QEMU has no
# audio hardware), tests/data/performance.lua (the tests' start-up
# performance; the release's is src/config/performance.lua), the voice bank test cases as
# sysex/voice and a performance folder.
# Everything in qemu/extra/ (if it exists; not with SD_EXTRA=0) is copied to the root of the image
# on top, e.g. qemu/extra/sysex/voice/*.syx or a custom minidexed.lua.
#
# Test data: generated config, performance and voice bank test cases
# (SD:/test/, SD:/performance/), the Lua equivalence tests (tests/lua/ as
# SD:/lua/tests/; examples/scripts/ as SD:/examples/ and, as a release
# has them, SD:/lua/library/; examples/pictures/ as SD:/pictures/) and Soundplantage's
# performances (tools/soundplantage.sh: fetched the first time), as a release has them (converted to Lua with
# tools/ini2lua.py, as a user would).
#
# Usage: qemu/make-sd.sh [key=value ...]
#   Each key=value changes a setting (tools/ini2lua.py config --set): by
#   its path, with a Lua value, or named as in the minidexed.ini of older
#   versions, e.g.
#   qemu/make-sd.sh 'controls.encoders={}' ProfileEnabled=1
#
# For a hardware card (tools/make-hw-sd.sh), the environment changes it:
#   QOUT       the folder it is made in (default qemu/out)
#   SD_IMG     the image (default $QOUT/sd.img)
#   SD_SIZE    its size (default 64M)
#   SD_PART    if set, the image has an MBR partition table, with the FAT32
#              file system in one partition at 1 MiB (as the Pi's firmware
#              needs; QEMU reads a bare file system)
#   SD_SOUND   sound.device (default null)
#   SD_VOICES  test (default): the voice bank test cases are also the banks
#              in use (SD:/sysex/voice); none: no banks there
#   SD_EXTRA   0: qemu/extra/ is not copied (tests/test.sh: the tests see the clone's files alone)
#   SD_LUA     none (default): no copies of the Lua modules on the card, as
#              a release has none; copies: all of them in SD:/lua/ (from
#              lua/embed.py --sd, with BUILD and MANIFEST: tests/run-sdlua.sh)
#
# Needs dosfstools (mkfs.vfat) and mtools (mcopy, mmd); no root required
# (and sfdisk for SD_PART).
#
set -e
# (no question to answer: mmd asks one of a folder already there, on the terminal itself and unseen, and
# waits for ever. -D s: it is skipped, and the mmd fails as it does with no terminal)
exec < /dev/null

QDIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$QDIR/.." && pwd)
OUT=${QOUT:-$QDIR/out}
IMG=${SD_IMG:-$OUT/sd.img}
export MTOOLS_SKIP_CHECK=1

mkdir -p "$OUT"
# (QEMU requires a power-of-two SD size; MT: the file system as mtools names it)
MT=$("$REPO/tools/make-image.sh" ${SD_PART:+-p} "$IMG" "${SD_SIZE:-64M}")

# The settings: src/config/minidexed.lua's (the defaults), with the null sound
# device and the given changes, in the names of the old ini (the porting
# script applies them)
# (and the debug log lines the tests read; no splash, which holds each boot
# 1.5 s: tests/lua/splash.lua shows its own; no dashboard, so the tests see
# the plain log screen: tests/lua/dashboard.lua loads it; no welcome on the
# display, which would use up the first control or key: tests/lua/welcome.lua
# shows its own)
sets=(--set "SoundDevice=${SD_SOUND:-null}" --set 'debug.log="debug"' --set 'display.type="hd44780"'
	--set 'screen.splash=""' --set 'screen.dashboard=""' --set 'display.welcome=""')
for kv in "$@"; do sets+=(--set "$kv"); done
python3 "$REPO/tools/ini2lua.py" config --defaults "${sets[@]}" -o "$OUT/minidexed.lua"

mcopy -i "$MT" "$OUT/minidexed.lua" "$REPO/tests/data/performance.lua" ::/
mmd -D s -i "$MT" ::/sysex ::/sysex/voice ::/performance
# The settings test cases: minidexed.ini cases converted to Lua (the
# "config" test reads the .lua files)
rm -rf "$OUT/test" "$OUT/configini" && python3 "$REPO/tests/gen-config-tests.py" "$OUT/configini" >/dev/null
mkdir -p "$OUT/test/config"
for f in "$OUT"/configini/*.ini; do
	python3 "$REPO/tools/ini2lua.py" config "$f" -o "$OUT/test/config/$(basename "$f" .ini).lua" 2>/dev/null
done
rm -rf "$OUT/perftests" && python3 "$REPO/tests/gen-perf-tests.py" "$OUT/perftests" --lua
cp -r "$OUT/perftests/test/perf" "$OUT/test/"
mcopy -s -i "$MT" "$OUT/test" ::/	# config and performance test cases
SOUNDPLANTAGE=$("$REPO/tools/soundplantage.sh") || exit 1
# converted to Lua once (again when the porting script or perffile.lua
# changes)
SP=$QDIR/out/soundplantage
mkdir -p "$QDIR/out"	# (not $OUT when QOUT is elsewhere: a fresh clone had none)
# (shared by every card of the clone, made at once by run-all.sh --host and the fuzz: made aside, then put in place, locked)
exec 7> "$QDIR/out/soundplantage.lock"
flock 7
if [ ! -f "$SP/.stamp" ] || [ "$REPO/tools/ini2lua.py" -nt "$SP/.stamp" ] \
   || [ "$REPO/src/lua/perffile.lua" -nt "$SP/.stamp" ]; then
	rm -rf "$SP.new" && cp -r "$SOUNDPLANTAGE/performance" "$SP.new"
	python3 "$REPO/tools/ini2lua.py" performance "$SP.new" >/dev/null
	find "$SP.new" -type f ! -name '*.lua' -delete
	touch "$SP.new/.stamp"
	rm -rf "$SP" && mv "$SP.new" "$SP"
fi
mcopy -s -i "$MT" "$SP"/* ::/performance/
exec 7>&-
# copy_ordered DIR [STRIP]: the generated files in DIR on the card one by
# one, in DIR/order.txt's order (directory order decides duplicates), and
# DIR/hidden.txt's hidden; STRIP is taken off the front of each card path
copy_ordered() {
	local dir=$1 strip=$2 f to
	while read -r f; do
		to=${f#"$strip"}
		case "$to" in
		*/) mmd -D s -i "$MT" "::/${to%/}" 2>/dev/null || mdir -i "$MT" "::/${to%/}" >/dev/null ;;	# (or there already)
		*) mcopy -i "$MT" "$dir/$f" "::/$to" ;;
		esac
	done < "$dir/order.txt"
	while read -r f; do
		if [ -n "$f" ]; then mattrib -i "$MT" +h "::/${f#"$strip"}"; fi
	done < "$dir/hidden.txt"
}
copy_ordered "$OUT/perftests"
# Voice bank test cases, also in their generated order
rm -rf "$OUT/voicetests" && python3 "$REPO/tests/gen-voice-tests.py" "$OUT/voicetests"
mmd -D s -i "$MT" ::/test/sysex
copy_ordered "$OUT/voicetests"
# ... and the same again as the voice banks in use (SD:/sysex/voice), so the
# MIDI and menu tests select real banks, quirks included
if [ "${SD_VOICES:-test}" = test ]; then
	copy_ordered "$OUT/voicetests" test/
fi
# A library of voices, zips and all, for "test library" (not where the menus' is)
rm -rf "$OUT/library" && python3 "$REPO/tests/host/library/make-files.py" "$OUT/library"
mcopy -s -i "$MT" "$OUT/library/sysex/library" ::/test/
mmd -D s -i "$MT" ::/test/cmd
mcopy -i "$MT" "$REPO"/tests/cmd/*.cmd ::/test/cmd/	# for "run cmd/NAME.cmd"
python3 "$REPO/tests/gen-midi-tests.py" "$OUT/midi-body.cmd"
python3 "$REPO/tests/gen-parse-tests.py" "$OUT/parse-body.cmd"
python3 "$REPO/tests/gen-menu-tests.py" "$OUT/menu-body.cmd"
mcopy -i "$MT" "$OUT/midi-body.cmd" "$OUT/parse-body.cmd" "$OUT/menu-body.cmd" ::/test/cmd/
# The Lua modules as copies to edit (lua/embed.py --sd: qemu/out/sdlua/ is
# also what tests/run-sdlua.sh compares with); on the card only with
# SD_LUA=copies
rm -rf "$OUT/sdlua" && (cd "$REPO/src" && python3 lua/embed.py --sd "$OUT/sdlua")
mmd -D s -i "$MT" ::/lua
if [ "${SD_LUA:-none}" = copies ]; then
	mcopy -s -i "$MT" "$OUT"/sdlua/* ::/lua/
fi
mmd -D s -i "$MT" ::/lua/tests
mcopy -i "$MT" "$REPO"/tests/lua/*.lua ::/lua/tests/	# require "tests.NAME"
mmd -D s -i "$MT" ::/examples
mcopy -i "$MT" "$REPO"/examples/scripts/*.lua ::/examples/	# for "test examples"
mmd -D s -i "$MT" ::/lua/library	# ... and where a release has them (screen.dashboard)
mcopy -i "$MT" "$REPO"/examples/scripts/*.lua ::/lua/library/
mmd -D s -i "$MT" ::/pictures
mcopy -i "$MT" "$REPO"/examples/pictures/*.lua ::/pictures/	# screen.picture (test screenlua)
if [ "${SD_EXTRA:-1}" != 0 ] && [ -d "$QDIR/extra" ] && [ -n "$(ls -A "$QDIR/extra")" ]; then
	mcopy -o -s -i "$MT" "$QDIR"/extra/* ::/
fi

echo "Created $IMG"
mdir -/ -b -i "$MT" ::/
