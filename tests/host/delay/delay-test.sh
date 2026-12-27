#!/bin/bash
#
# Host tests of the feedback delay (src/audio/effect_delay.cpp). Needs g++.
#
# Usage: tests/host/delay/delay-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ -O2 -Wall -I"$SRC/audio" -I"$SRC/support" -o "$OUT/delay-test" \
	"$HERE/delay-test.cpp" "$SRC/audio/effect_delay.cpp"
# (notemod.lua's list of the notes in time)
mapfile -t SYNCS < <(sed -n '/^M.Syncs/,/}/p' "$SRC/lua/notemod.lua" | grep -o '"[^"]*"' | tr -d '"')
"$OUT/delay-test" "${SYNCS[@]}"
