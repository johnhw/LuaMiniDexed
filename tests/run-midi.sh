#!/bin/bash
#
# Phase D1 equivalence test: runs the MIDI dispatch cases
# (tests/gen-midi-tests.py) in QEMU with C++ handling the messages
# (tests/cmd/midi-cpp.cmd) and with Lua (tests/cmd/midi-lua.cmd), under
# several minidexed.ini settings. Their trace lines must be the same.
# Exit status 0 if they are, for every setting.
#
# Usage: tests/run-midi.sh   (after qemu/build.sh)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out

CONFIGS=(
	"MIDIThru=umidi1,umidi2 MIDIThru2=umidi1,ukbd1 MIDIThruIgnoreClock=1"
	"MIDISystemCCVol=1 MIDISystemCCPan=2 MIDISystemCCDetune=6 MIDIGlobalExpression=3 IgnoreAllNotesOff=1 MIDIRXProgramChange=0 MIDIThru=umidi2,umidi1 MIDIThruIgnoreActiveSensing=1 MIDIButtonCh=1"
	"MIDISystemCCVol=7 MIDISystemCCPan=7 MIDISystemCCDetune=1 MIDIGlobalExpression=17 MIDIButtonCh=0 MIDIThru=umidi1,umidi1"
)

STATUS=0
for i in "${!CONFIGS[@]}"; do
	echo "== settings $((i + 1)): ${CONFIGS[$i]}"
	# shellcheck disable=SC2086
	"$REPO/qemu/make-sd.sh" ${CONFIGS[$i]} >/dev/null
	"$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/midi-cpp.cmd" || STATUS=1
	cp "$OUT/midi-cpp.trace" "$OUT/midi-cpp-$((i + 1)).trace"
	"$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/midi-lua.cmd" "$OUT/midi-cpp-$((i + 1)).trace" || STATUS=1
	cp "$OUT/midi-lua.trace" "$OUT/midi-lua-$((i + 1)).trace"
done
"$REPO/qemu/make-sd.sh" >/dev/null	# back to the default settings
exit $STATUS
