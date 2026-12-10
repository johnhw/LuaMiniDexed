#!/bin/bash
#
# Transport parsing test: runs the parsing cases (tests/gen-parse-tests.py,
# tests/cmd/parse.cmd) in QEMU, with MIDI thru from two devices, and
# compares the synth and midi trace lines with the expected ones
# (tests/expected/parse-*.gz, frozen from the C++ parser and dispatch; see
# tests/expected.sh). Each category is compared on its own: a chunk's
# messages are all parsed (traced, sent thru) before the first is handled.
#
# Usage: tests/run-parse.sh   (after qemu/build.sh; FREEZE=1 to accept)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
. "$TESTS/expected.sh"

STATUS=0
# shellcheck disable=SC2086
"$REPO/qemu/make-sd.sh" MIDIThru=ttyS1,umidi1 MIDIThru2=ukbd1,umidi2 $BOOT >/dev/null
"$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/parse.cmd" || STATUS=1
for cat in synth midi; do
	grep "^$cat " "$OUT/parse.trace" > "$OUT/parse-$cat"
	expect "parse-$cat" "$OUT/parse-$cat" "parse: $cat lines" || STATUS=1
done
"$REPO/qemu/make-sd.sh" >/dev/null	# back to the default settings
exit $STATUS
