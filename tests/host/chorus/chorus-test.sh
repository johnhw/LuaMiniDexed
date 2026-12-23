#!/bin/bash
#
# Host tests of the chorus (src/audio/effect_chorus.cpp). Needs g++.
#
# Usage: tests/host/chorus/chorus-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
OUT=${TMPDIR:-/tmp}/chorus-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

g++ -O2 -Wall -I"$HERE/../reverb" -I"$SRC/audio" -I"$SRC/support" -o "$OUT/chorus-test" \
	"$HERE/chorus-test.cpp" "$SRC/audio/effect_chorus.cpp"
"$OUT/chorus-test"
