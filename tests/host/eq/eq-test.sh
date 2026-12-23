#!/bin/bash
#
# Host tests of the equalizer (src/audio/effect_eq.cpp). Needs g++.
#
# Usage: tests/host/eq/eq-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
OUT=${TMPDIR:-/tmp}/eq-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

g++ -O2 -Wall -I"$HERE/../reverb" -I"$SRC/audio" -I"$SRC/support" -o "$OUT/eq-test" \
	"$HERE/eq-test.cpp" "$SRC/audio/effect_eq.cpp"
"$OUT/eq-test"
