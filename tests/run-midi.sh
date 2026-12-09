#!/bin/bash
#
# Phase D1 equivalence test: runs the MIDI dispatch cases
# (tests/gen-midi-tests.py) in QEMU with C++ handling the messages
# (tests/cmd/midi-cpp.cmd), with Lua (tests/cmd/midi-lua.cmd) and with Lua
# owning the performances too (tests/cmd/midi-perf.cmd) and running the
# synthesizer (tests/cmd/midi-synth.cmd, its state checked against C++'s), under
# several minidexed.ini settings. Their trace lines must be the same, in
# the same order, except that the menu lines are compared on their own:
# the redraw after a deferred performance load ("menu event 3") is traced
# from the main loop, and where it falls among the timed MIDI input (and
# the menu events of MIDI buttons) varies from run to run, so only the
# number of redraws is compared. Exit status 0 if they are, for every
# setting.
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

# A *-synth or *-boot run compares synth.lua's state with C++'s after every
# change (synth verify on): its log must have no mismatch and a clean final
# check. A *-boot run starts with LuaSynth=1: C++ has no voice banks then,
# and Lua loads them and the start-up performance.
check_synth() {
	local log=$OUT/$1.log
	case $1 in *-synth|*-boot) ;; *) return 0 ;; esac
	if grep -q "synth MISMATCH" "$log" || ! grep -q "synth check: 0 mismatches" "$log"; then
		echo "$1: synth state DIFFERS from C++'s" >&2
		grep "synth MISMATCH\|synth check" "$log" | head -10 >&2
		return 1
	fi
	echo "$1: synth state matches C++'s after every change"
}

STATUS=0
for i in "${!CONFIGS[@]}"; do
	echo "== settings $((i + 1)): ${CONFIGS[$i]}"
	# shellcheck disable=SC2086
	"$REPO/qemu/make-sd.sh" ${CONFIGS[$i]} >/dev/null
	"$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/midi-cpp.cmd" || STATUS=1
	cp "$OUT/midi-cpp.trace" "$OUT/midi-cpp-$((i + 1)).trace"
	for t in midi-lua midi-perf midi-synth midi-boot; do
		if [ $t == midi-boot ]; then
			# shellcheck disable=SC2086
			"$REPO/qemu/make-sd.sh" ${CONFIGS[$i]} LuaSynth=1 >/dev/null
			cp "$TESTS/cmd/midi-synth.cmd" "$OUT/midi-boot.cmd"	# under its own name
			"$TESTS/run-qemu.sh" -t 120 "$OUT/midi-boot.cmd" || STATUS=1
		else
			"$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/$t.cmd" || STATUS=1
		fi
		cp "$OUT/$t.trace" "$OUT/$t-$((i + 1)).trace"
		check_synth $t || STATUS=1
		for part in other menu redraw; do
			case $part in
			other) filter=(grep -v "^menu ") ;;
			menu) filter=(grep "^menu \(event [^3]\|[^e]\)") ;;	# but the redraws
			redraw) filter=(grep -c "^menu event 3$") ;;		# how many
			esac
			a=$("${filter[@]}" "$OUT/midi-cpp-$((i + 1)).trace")
			b=$("${filter[@]}" "$OUT/$t.trace")
			if [ -z "$a" ] && [ $part == other ]; then
				echo "$t: no trace lines" >&2
				STATUS=1
			elif [ "$a" == "$b" ]; then
				echo "$t: $part lines match ($(echo -n "$b" | grep -c '') lines)"
			else
				echo "$t: $part lines DIFFER" >&2
				diff <(echo "$a") <(echo "$b") | head -20 >&2
				STATUS=1
			fi
		done
	done
done
"$REPO/qemu/make-sd.sh" >/dev/null	# back to the default settings
exit $STATUS
