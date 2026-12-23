#!/bin/bash
#
# Host tests of the chorus (src/audio/effect_chorus.cpp). Needs g++.
#
# Usage: tests/host/chorus/chorus-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ -O2 -Wall -I"$HERE/../reverb" -I"$SRC/audio" -I"$SRC/support" -o "$OUT/chorus-test" \
	"$HERE/chorus-test.cpp" "$SRC/audio/effect_chorus.cpp"
"$OUT/chorus-test"
