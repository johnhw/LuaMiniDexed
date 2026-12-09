#!/bin/bash
#
# Phase E equivalence test: runs the UI input cases (tests/cmd/ui-body.cmd:
# MIDI buttons as CCs and notes, encoder events) with C++ handling them
# (ui-cpp.cmd), with Lua (ui-lua.cmd), and with Lua also dispatching the MIDI
# (ui-lua-route.cmd), under two sets of settings. The menu lines and the
# synth lines must each be the same. Exit status 0 if they are.
#
# GPIO buttons are off: QEMU reads every GPIO pin as 0 (pressed), so their
# events would depend on when the polling starts. The button state machine
# itself is compared by "test buttons" (tests/lua/buttons.lua).
#
# Usage: tests/run-ui.sh   (after qemu/build.sh)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out

NOGPIO="ButtonPinBack=0 ButtonPinSelect=0 ButtonPinHome=0 ButtonPinShortcut=0"
CONFIGS=(
	"$NOGPIO"
	"$NOGPIO MIDIButtonCh=2 MIDIButtonNotes=1 MIDIButtonPrev=60 MIDIButtonNext=62 MIDIButtonBack=64 MIDIButtonSelect=65 MIDIButtonHome=0"
)

STATUS=0
for i in "${!CONFIGS[@]}"; do
	echo "== settings $((i + 1)): ${CONFIGS[$i]}"
	# shellcheck disable=SC2086
	"$REPO/qemu/make-sd.sh" ${CONFIGS[$i]} >/dev/null
	"$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/ui-cpp.cmd" || STATUS=1
	cp "$OUT/ui-cpp.trace" "$OUT/ui-cpp-$((i + 1)).trace"
	for t in ui-lua ui-lua-route; do
		"$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/$t.cmd" || STATUS=1
		# Per category: Lua sees a MIDI button message when the queue
		# drains, after C++ has played it, so the menu and synth lines
		# interleave differently when C++ dispatches the MIDI
		for cat in menu synth; do
			a=$(grep "^$cat " "$OUT/ui-cpp-$((i + 1)).trace")
			b=$(grep "^$cat " "$OUT/$t.trace")
			if [ "$a" == "$b" ]; then
				echo "$t: $cat lines match ($(grep -c "^$cat " "$OUT/$t.trace") lines)"
			else
				echo "$t: $cat lines DIFFER" >&2
				diff <(echo "$a") <(echo "$b") | head -20 >&2
				STATUS=1
			fi
		done
	done
done
"$REPO/qemu/make-sd.sh" >/dev/null	# back to the default settings
exit $STATUS
