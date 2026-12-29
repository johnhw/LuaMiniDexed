#!/bin/bash
# Suite: host too
#
# MIDI dispatch test: runs the MIDI dispatch cases (tests/gen-midi-tests.py,
# tests/cmd/midi.cmd) in QEMU under several settings (minidexed.lua), and
# compares the trace with the expected one (tests/expected/midi-N-*.gz,
# frozen from the C++ dispatch it replaced; see tests/lib.sh).
#
# The menu lines are compared on their own: what reaches the MIDI buttons,
# not the clicks ("menu event") that are made of it. Those go by the clock
# (two presses are one double click if they are near enough), so among
# random messages they differ from run to run; tests/lua/buttons.lua has them.
#
# Usage: tests/run-midi.sh   (after qemu/build.sh; FREEZE=1 to accept)
#
. "$(dirname "$0")/lib.sh"

CONFIGS=(
	"MIDIThru=umidi1,umidi2 MIDIThru2=umidi1,ukbd1 MIDIThruIgnoreClock=1"
	"MIDISystemCCVol=1 MIDISystemCCPan=2 MIDISystemCCDetune=6 MIDIGlobalExpression=3 IgnoreAllNotesOff=1 MIDIRXProgramChange=0 MIDIThru=umidi2,umidi1 MIDIThruIgnoreActiveSensing=1 MIDIButtonCh=1"
	"MIDISystemCCVol=7 MIDISystemCCPan=7 MIDISystemCCDetune=1 MIDIGlobalExpression=17 MIDIButtonCh=0 MIDIThru=umidi1,umidi1"
)

STATUS=0
for i in "${!CONFIGS[@]}"; do
	n=$((i + 1))
	echo "== settings $n: ${CONFIGS[$i]}"
	# shellcheck disable=SC2086
	card ${CONFIGS[$i]}
	"$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/midi.cmd" || STATUS=1
	T=$OUT/midi.trace
	# (the Identity Reply's last four bytes: the build's version)
	grep -v "^menu " "$T" | sed -E 's/( F0 7E 7F 06 02 7D 4D 44 00 00)( ..){4} F7/\1 VERSION F7/' > "$OUT/midi-$n-other"
	grep "^menu " "$T" | grep -v "^menu event " > "$OUT/midi-$n-menu"
	for part in other menu; do
		expect "midi-$n-$part" "$OUT/midi-$n-$part" "midi $n: $part lines" || STATUS=1
	done
done
card	# back to the default settings
exit $STATUS
