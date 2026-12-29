#!/bin/bash
#
# Host test of what a synth core has of the DX7 (src/audio/dx7notes.h, the core pad's): the envelope with its scaling by key
# and velocity, the pitch envelope, the LFO and what it moves, against the DX7's own engine (Synth_Dexed, the core dexed), block by
# block, for voices by chance, held, let go and edited meanwhile. Needs g++.
#
# Usage: tests/host/dx7notes/dx7notes-test.sh
#
. "$(dirname "$0")/../lib.sh"
SOURCES=()
for f in "${Dexed[@]}"; do [ "$(basename "$f")" = dx7note.cpp ] || SOURCES+=("$f"); done	# (the test has it, to look inside)
g++ "${HostFlags[@]}" -I"$SRC/core" -I"$SRC/support" -fsanitize=undefined -fno-sanitize-recover=all -fno-sanitize=shift,signed-integer-overflow \
	-o "$OUT/dx7notes-test" "$HERE/dx7notes-test.cpp" "${SOURCES[@]}"
"$OUT/dx7notes-test"
