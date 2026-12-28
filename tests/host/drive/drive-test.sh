#!/bin/bash
#
# Host tests of the drive on the whole mix (src/audio/effect_drive.cpp). Needs g++.
#
# Usage: tests/host/drive/drive-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
OUT=${TMPDIR:-/tmp}/drive-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

g++ -O2 -Wall -I"$SRC/audio" -I"$SRC/support" -o "$OUT/drive-test" \
	"$HERE/drive-test.cpp" "$SRC"/audio/{effect_drive,overdrive}.cpp
"$OUT/drive-test"
