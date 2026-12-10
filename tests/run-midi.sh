#!/bin/bash
#
# MIDI dispatch test: runs the MIDI dispatch cases (tests/gen-midi-tests.py,
# tests/cmd/midi.cmd) in QEMU under several minidexed.ini settings, and
# compares the trace with the expected one (tests/expected/midi-N-*.gz,
# frozen from the C++ dispatch it replaced; see tests/expected.sh).
#
# The menu lines are compared on their own: the redraw after a deferred
# performance load ("menu event 3") is traced from the main loop, and where
# it falls among the timed MIDI input (and the menu events of MIDI buttons)
# varies from run to run, so only the number of redraws is compared.
#
# Usage: tests/run-midi.sh   (after qemu/build.sh; FREEZE=1 to accept)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
. "$TESTS/expected.sh"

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
	"$REPO/qemu/make-sd.sh" ${CONFIGS[$i]} $BOOT >/dev/null
	"$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/midi.cmd" || STATUS=1
	T=$OUT/midi.trace
	grep -v "^menu " "$T" > "$OUT/midi-$n-other"
	grep "^menu \(event [^3]\|[^e]\)" "$T" > "$OUT/midi-$n-menu"	# but the redraws
	grep -c "^menu event 3$" "$T" > "$OUT/midi-$n-redraws"		# how many
	for part in other menu redraws; do
		expect "midi-$n-$part" "$OUT/midi-$n-$part" "midi $n: $part lines" || STATUS=1
	done
done
"$REPO/qemu/make-sd.sh" >/dev/null	# back to the default settings
exit $STATUS
