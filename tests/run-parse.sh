#!/bin/bash
# Suite: host too
#
# Transport parsing test: runs the parsing cases (tests/gen-parse-tests.py,
# tests/cmd/parse.cmd) in QEMU, with MIDI thru from two devices, and
# compares the synth and midi trace lines with the expected ones
# (tests/expected/parse-*.gz, frozen from the C++ parser and dispatch; see
# tests/lib.sh). Each category is compared on its own: a chunk's
# messages are all parsed (traced, sent thru) before the first is handled.
#
# Usage: tests/run-parse.sh   (after qemu/build.sh; FREEZE=1 to accept)
#
. "$(dirname "$0")/lib.sh"

STATUS=0
card MIDIThru=ttyS1,umidi1 MIDIThru2=ukbd1,umidi2
"$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/parse.cmd" || STATUS=1
expect_lines parse "$OUT/parse.trace" parse synth midi || STATUS=1
card	# back to the default settings
exit $STATUS
