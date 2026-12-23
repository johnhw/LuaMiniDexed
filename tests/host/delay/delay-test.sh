#!/bin/bash
#
# Host tests of the feedback delay (src/audio/effect_delay.cpp). Needs g++.
#
# Usage: tests/host/delay/delay-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
OUT=${TMPDIR:-/tmp}/delay-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

g++ -O2 -Wall -I"$HERE/../reverb" -I"$SRC/audio" -I"$SRC/support" -o "$OUT/delay-test" \
	"$HERE/delay-test.cpp" "$SRC/audio/effect_delay.cpp"
"$OUT/delay-test"
