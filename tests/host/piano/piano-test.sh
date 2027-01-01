#!/bin/bash
#
# The core piano's sound (src/cores/piano): in tune at any rate, as loud from key to key, duller and softer by velocity, its decay and its
# damper, its parameters; its ends, and any values at all. Its description's names are its C++'s. To listen to: tools/hear/hear.sh piano.
# Needs g++ and a host LuaJIT.
#
# Usage: tests/host/piano/piano-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
cd "$SRC" || exit 1
need_cores piano
g++ -O2 -Wall -fsanitize=undefined,address -fno-sanitize-recover=all -std=c++17 -Wno-psabi -Icores/piano "${TGNotes[@]}" \
	-o "$OUT/piano-test" "$HERE/piano-test.cpp" cores/piano/tonegenerator.cpp
"$OUT/piano-test"
# shellcheck disable=SC2046
"$LUAJIT" "$REPO/tools/corecheck.lua" . piano $("$OUT/piano-test" names) || { echo "FAILED: its names"; exit 1; }
