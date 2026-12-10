#!/bin/bash
#
# Create a FAT32 SD card image for running MiniDexed in QEMU: qemu/out/sd.img
#
# Contents: src/minidexed.ini (with SoundDevice=null, as QEMU has no audio
# hardware), src/performance.ini, the voice bank test cases as sysex/voice
# and a performance folder.
# Everything in qemu/extra/ (if it exists) is copied to the root of the image
# on top, e.g. qemu/extra/sysex/voice/*.syx or a custom minidexed.ini.
#
# Test data: generated config, performance and voice bank test cases
# (SD:/test/, SD:/performance/), the Lua equivalence tests (tests/lua/ as
# SD:/lua/tests/) and, if a clone of https://github.com/Banana71/Soundplantage
# is found in $SOUNDPLANTAGE (default ~/build/Soundplantage), its
# performances, as CI puts them on the SD card.
#
# Usage: qemu/make-sd.sh [key=value ...]
#   Each key=value overrides a setting in minidexed.ini, e.g.
#   qemu/make-sd.sh ProfileEnabled=1 MIDIDumpEnabled=1
#
# Needs dosfstools (mkfs.vfat) and mtools (mcopy, mmd); no root required.
#
set -e

QDIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$QDIR/.." && pwd)
OUT=$QDIR/out
IMG=$OUT/sd.img
export MTOOLS_SKIP_CHECK=1

mkdir -p "$OUT"
rm -f "$IMG"
truncate -s 64M "$IMG"			# QEMU requires a power-of-two SD size
mkfs.vfat -F 32 -n MINIDEXED "$IMG" >/dev/null

sed 's/^SoundDevice=.*/SoundDevice=null/' "$REPO/src/minidexed.ini" > "$OUT/minidexed.ini"
for kv in "$@"; do
	key=${kv%%=*}
	if grep -q "^#\?$key=" "$OUT/minidexed.ini"; then
		sed -i "s|^#\?$key=.*|$kv|" "$OUT/minidexed.ini"
	else
		echo "$kv" >> "$OUT/minidexed.ini"
	fi
done

mcopy -i "$IMG" "$OUT/minidexed.ini" "$REPO/src/performance.ini" ::/
mmd -i "$IMG" ::/sysex ::/sysex/voice ::/performance
rm -rf "$OUT/test" && python3 "$REPO/tests/gen-config-tests.py" "$OUT/test/config" >/dev/null
rm -rf "$OUT/perftests" && python3 "$REPO/tests/gen-perf-tests.py" "$OUT/perftests"
cp -r "$OUT/perftests/test/perf" "$OUT/test/"
# minidexed.ini converted to Lua (tools/ini2lua.py), next to an empty ini:
# "test configlua" checks that both give the same settings
mkdir -p "$OUT/test/ini2lua"
: > "$OUT/test/ini2lua/minidexed.ini"
python3 "$REPO/tools/ini2lua.py" "$OUT/minidexed.ini" "$OUT/test/ini2lua/minidexed.lua"
mcopy -s -i "$IMG" "$OUT/test" ::/	# config and performance test cases
SOUNDPLANTAGE=${SOUNDPLANTAGE:-$HOME/build/Soundplantage}
if [ -d "$SOUNDPLANTAGE/performance" ]; then
	mcopy -s -i "$IMG" "$SOUNDPLANTAGE"/performance/* ::/performance/
fi
# One by one, in the generated order: directory order decides duplicates
while read -r f; do
	case "$f" in
	*/) mmd -i "$IMG" "::/${f%/}" ;;
	*) mcopy -i "$IMG" "$OUT/perftests/$f" "::/$f" ;;
	esac
done < "$OUT/perftests/order.txt"
while read -r f; do
	[ -n "$f" ] && mattrib -i "$IMG" +h "::/$f"
done < "$OUT/perftests/hidden.txt"
# Voice bank test cases, also in their generated order
rm -rf "$OUT/voicetests" && python3 "$REPO/tests/gen-voice-tests.py" "$OUT/voicetests"
mmd -i "$IMG" ::/test/sysex
while read -r f; do
	case "$f" in
	*/) mmd -i "$IMG" "::/${f%/}" ;;
	*) mcopy -i "$IMG" "$OUT/voicetests/$f" "::/$f" ;;
	esac
done < "$OUT/voicetests/order.txt"
while read -r f; do
	[ -n "$f" ] && mattrib -i "$IMG" +h "::/$f"
done < "$OUT/voicetests/hidden.txt"
# ... and the same again as the voice banks in use (SD:/sysex/voice), so the
# MIDI and menu tests select real banks, quirks included
while read -r f; do
	f=${f#test/}
	case "$f" in
	sysex/voice/) ;;
	*/) mmd -i "$IMG" "::/${f%/}" ;;
	*) mcopy -i "$IMG" "$OUT/voicetests/test/$f" "::/$f" ;;
	esac
done < "$OUT/voicetests/order.txt"
while read -r f; do
	[ -n "$f" ] && mattrib -i "$IMG" +h "::/${f#test/}"
done < "$OUT/voicetests/hidden.txt"
mmd -i "$IMG" ::/test/cmd
mcopy -i "$IMG" "$REPO"/tests/cmd/*.cmd ::/test/cmd/	# for "run cmd/NAME.cmd"
python3 "$REPO/tests/gen-midi-tests.py" "$OUT/midi-body.cmd"
python3 "$REPO/tests/gen-parse-tests.py" "$OUT/parse-body.cmd"
python3 "$REPO/tests/gen-menu-tests.py" "$OUT/menu-body.cmd"
mcopy -i "$IMG" "$OUT/midi-body.cmd" "$OUT/parse-body.cmd" "$OUT/menu-body.cmd" ::/test/cmd/
mmd -i "$IMG" ::/lua ::/lua/tests
mcopy -i "$IMG" "$REPO"/tests/lua/*.lua ::/lua/tests/	# require "tests.NAME"
if [ -d "$QDIR/extra" ] && [ -n "$(ls -A "$QDIR/extra")" ]; then
	mcopy -o -s -i "$IMG" "$QDIR"/extra/* ::/
fi

echo "Created $IMG"
mdir -/ -b -i "$IMG" ::/
