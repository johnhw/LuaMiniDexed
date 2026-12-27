#!/bin/bash
#
# Host test of what a MIDI input holds (src/midi/mididevice.cpp): let go when
# it is unplugged, or its active sensing stops; see helddevice-test.cpp.
# Needs g++.
#
# Usage: tests/host/helddevice/helddevice-test.sh
#
. "$(dirname "$0")/../lib.sh"

# Stand-ins for what mididevice.cpp includes: helddevice-test.cpp has them all
mkdir -p "$OUT/inc/circle/usb"
for h in minidexed luaapi luaengine bootmode trace gpio circle/logger circle/timer \
	 circle/types circle/spinlock circle/synchronize circle/device circle/string \
	 circle/devicenameservice circle/usb/usbmidi config circle/interrupt circle/serial \
	 circle/bcmpropertytags circle/machineinfo; do
	echo "#pragma once" > "$OUT/inc/$h.h"
done
cp "$SRC"/midi/mididevice.{h,cpp} "$SRC"/midi/midiparser.{h,cpp} \
	"$SRC"/midi/midikeyboard.{h,cpp} "$SRC"/midi/serialmididevice.{h,cpp} "$SRC"/midi/baudrate.h "$OUT"	# (away from the real headers)
g++ -O1 -g -std=c++14 -Wall -Wno-unused -fsanitize=address,undefined -fno-sanitize-recover=all \
	-I"$OUT" -I"$OUT/inc" -o "$OUT/helddevice-test" "$HERE/helddevice-test.cpp"
"$OUT/helddevice-test"
