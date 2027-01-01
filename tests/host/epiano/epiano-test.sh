#!/bin/bash
#
# The core epiano's sound (src/cores/epiano): every strike's numbers, and some notes, against the original that its engine/ is from
# (reference.sh made them); its knobs; that a key has one tine; its ends, its loudness, and any values at all. Its description's names are
# its C++'s. To listen to: tools/hear/hear.sh epiano. Needs g++ and a host LuaJIT.
#
# Usage: tests/host/epiano/epiano-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
cd "$SRC" || exit 1
need_cores epiano
Strict=(-O2 -Wall -fsanitize=undefined,address -fno-sanitize-recover=all)
gcc "${Strict[@]}" -std=c99 -c -o "$OUT/epiano-engine.o" cores/epiano/engine/epiano.c
g++ "${Strict[@]}" -std=c++17 -Wno-psabi -fno-access-control -Icores/epiano "${TGNotes[@]}" \
	-o "$OUT/epiano-test" "$HERE/epiano-test.cpp" cores/epiano/tonegenerator.cpp "$OUT/epiano-engine.o"
gunzip -c "$HERE/reference.bin.gz" > "$OUT/epiano-reference.bin"
"$OUT/epiano-test" "$OUT/epiano-reference.bin"
# shellcheck disable=SC2046
"$LUAJIT" "$REPO/tools/corecheck.lua" . epiano $("$OUT/epiano-test" names) || { echo "FAILED: its names"; exit 1; }
