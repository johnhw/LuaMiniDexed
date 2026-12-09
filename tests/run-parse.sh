#!/bin/bash
#
# Phase D2 equivalence test: runs the transport parsing cases
# (tests/gen-parse-tests.py) in QEMU parsed by C++ (tests/cmd/parse-cpp.cmd),
# parsed by Lua (parse-lua.cmd), and parsed and handled by Lua
# (parse-lua-route.cmd), with MIDI thru from both devices. The trace lines
# must be the same (for parse-lua-route, per category). Exit status 0 if they are.
#
# Usage: tests/run-parse.sh   (after qemu/build.sh)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out

STATUS=0
"$REPO/qemu/make-sd.sh" MIDIThru=ttyS1,umidi1 MIDIThru2=ukbd1,umidi2 >/dev/null
"$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/parse-cpp.cmd" || STATUS=1
"$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/parse-lua.cmd" "$OUT/parse-cpp.trace" || STATUS=1
# When Lua also handles the messages, a chunk's messages are all parsed
# (traced, sent thru) before the first is handled: the synth and midi lines
# interleave differently, so each category is compared on its own.
"$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/parse-lua-route.cmd" || STATUS=1
for cat in synth midi; do
	if cmp -s <(grep "^$cat " "$OUT/parse-cpp.trace") <(grep "^$cat " "$OUT/parse-lua-route.trace"); then
		echo "parse-lua-route: $cat lines match ($(grep -c "^$cat " "$OUT/parse-cpp.trace") lines)"
	else
		echo "parse-lua-route: $cat lines DIFFER" >&2
		diff <(grep "^$cat " "$OUT/parse-cpp.trace") <(grep "^$cat " "$OUT/parse-lua-route.trace") | head -20 >&2
		STATUS=1
	fi
done
"$REPO/qemu/make-sd.sh" >/dev/null	# back to the default settings
exit $STATUS
