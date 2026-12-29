#!/bin/bash
#
# The core retro's sound (src/cores/retro): how little is beside each wave's harmonics at the plain rate, linked, coarse and
# with its width moved; its pitch, to a tenth of a cent; its steps, in level and in time; its ends; and any values at all.
# Its description's names are its C++'s. To listen to: tools/hear/hear.sh retro. Needs g++ and a host LuaJIT.
#
# Usage: tests/host/retro/retro-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
cd "$SRC" || exit 1
need_cores retro
g++ -O2 -std=c++14 -Wall -Wno-psabi -fsanitize=undefined,address -fno-sanitize-recover=all -Icores/retro "${TGNotes[@]}" \
	-o "$OUT/retro-test" "$HERE/retro-test.cpp" cores/retro/tonegenerator.cpp cores/retro/chiposc.cpp
"$OUT/retro-test"
# shellcheck disable=SC2046
"$LUAJIT" "$REPO/tools/corecheck.lua" . retro $("$OUT/retro-test" names) || { echo "FAILED: its names"; exit 1; }
