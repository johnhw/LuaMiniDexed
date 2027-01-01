#!/bin/bash
#
# The core analog's sound (src/cores/analog): how little is beside each wave's harmonics, with sync and with its width moved;
# its pitch; one oscillator moving the other, against the sums of it; the filter's slopes and where it sings; its ends; any values at all.
# Its description's names are its C++'s. To listen to: tools/hear/hear.sh analog. Needs g++ and a host LuaJIT.
#
# Usage: tests/host/analog/analog-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
cd "$SRC" || exit 1
need_cores analog
g++ -O2 -std=c++14 -Wall -Wno-psabi -fsanitize=undefined,address -fno-sanitize-recover=all -Icores/analog "${TGNotes[@]}" \
	-o "$OUT/analog-test" "$HERE/analog-test.cpp" cores/analog/tonegenerator.cpp
"$OUT/analog-test"
# shellcheck disable=SC2046
"$LUAJIT" "$REPO/tools/corecheck.lua" . analog $("$OUT/analog-test" names) || { echo "FAILED: its names"; exit 1; }
