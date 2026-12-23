#!/bin/bash
#
# Host tests of the stereo field (src/audio/effect_stereo.cpp). Needs g++.
#
# Usage: tests/host/stereo/stereo-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ -O2 -Wall -I"$HERE/../reverb" -I"$SRC/audio" -I"$SRC/support" -o "$OUT/stereo-test" \
	"$HERE/stereo-test.cpp" "$SRC/audio/effect_stereo.cpp"
"$OUT/stereo-test"
