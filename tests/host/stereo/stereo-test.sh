#!/bin/bash
#
# Host tests of the stereo field (src/audio/effect_stereo.cpp). Needs g++.
#
# Usage: tests/host/stereo/stereo-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
OUT=${TMPDIR:-/tmp}/stereo-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

g++ -O2 -Wall -I"$HERE/../reverb" -I"$SRC/audio" -I"$SRC/support" -o "$OUT/stereo-test" \
	"$HERE/stereo-test.cpp" "$SRC/audio/effect_stereo.cpp"
"$OUT/stereo-test"
