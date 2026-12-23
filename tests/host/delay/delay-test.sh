#!/bin/bash
#
# Host tests of the feedback delay (src/audio/effect_delay.cpp). Needs g++.
#
# Usage: tests/host/delay/delay-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ -O2 -Wall -I"$HERE/../reverb" -I"$SRC/audio" -I"$SRC/support" -o "$OUT/delay-test" \
	"$HERE/delay-test.cpp" "$SRC/audio/effect_delay.cpp"
"$OUT/delay-test"
