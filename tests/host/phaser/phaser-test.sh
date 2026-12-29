#!/bin/bash
#
# Host tests of the phaser and flanger (src/audio/effect_phaser.cpp). Needs g++.
#
# Usage: tests/host/phaser/phaser-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
OUT=${TMPDIR:-/tmp}/phaser-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

g++ -O2 -Wall -I"$SRC/audio" -I"$SRC/support" -o "$OUT/phaser-test" \
	"$HERE/phaser-test.cpp" "$SRC/audio/effect_phaser.cpp"
"$OUT/phaser-test"
