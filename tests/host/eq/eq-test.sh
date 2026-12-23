#!/bin/bash
#
# Host tests of the equalizer (src/audio/effect_eq.cpp). Needs g++.
#
# Usage: tests/host/eq/eq-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ -O2 -Wall -I"$HERE/../reverb" -I"$SRC/audio" -o "$OUT/eq-test" \
	"$HERE/eq-test.cpp" "$SRC/audio/effect_eq.cpp"
"$OUT/eq-test"
