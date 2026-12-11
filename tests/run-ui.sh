#!/bin/bash
#
# UI input test: runs the UI input cases (tests/cmd/ui-body.cmd: MIDI
# buttons as CCs and notes, the menu encoder and its switch; tests/cmd/ui.cmd)
# under two sets of settings, and compares the menu and synth trace lines
# with the expected ones (tests/expected/ui-N-*.gz, first frozen from the
# C++ UI; see tests/expected.sh).
#
# QEMU reads every GPIO pin as 0 (pressed): the test sets the encoder
# switch's level with the console's "pin" command, and turns the encoder
# with "encoder". The second settings are the old MIDIButton* names, as
# tools/ini2lua.py converts them. The button state machine itself is
# tested by "test buttons" (tests/lua/buttons.lua).
#
# Usage: tests/run-ui.sh   (after qemu/build.sh; FREEZE=1 to accept)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
. "$TESTS/expected.sh"

CONFIGS=(
	""
	"MIDIButtonCh=2 MIDIButtonNotes=1 MIDIButtonPrev=60 MIDIButtonNext=62 MIDIButtonBack=64 MIDIButtonSelect=65 MIDIButtonHome=0"
)

STATUS=0
for i in "${!CONFIGS[@]}"; do
	n=$((i + 1))
	echo "== settings $n: ${CONFIGS[$i]}"
	# shellcheck disable=SC2086
	"$REPO/qemu/make-sd.sh" ${CONFIGS[$i]} >/dev/null
	"$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/ui.cmd" || STATUS=1
	for cat in menu synth; do
		grep "^$cat " "$OUT/ui.trace" > "$OUT/ui-$n-$cat"
		expect "ui-$n-$cat" "$OUT/ui-$n-$cat" "ui $n: $cat lines" || STATUS=1
	done
done
"$REPO/qemu/make-sd.sh" >/dev/null	# back to the default settings
exit $STATUS
