#!/bin/bash
#
# Host test of the pitch bend's steps and portamento's modes (synth-dexed-controls.diff:
# see controls-test.cpp). Builds Synth_Dexed from the submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/controls/controls-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
REPO=$(cd "$SRC/.." && pwd)
DEXED=$REPO/Synth_Dexed
OUT=${TMPDIR:-/tmp}/controls-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

if [ ! -f "$DEXED/src/fm_op_kernel.cpp" ]; then
	echo "skipped: the Synth_Dexed submodule is not checked out"
	exit 77
fi

# MiniDexed's patches, as the build applies them (src/Synth_Dexed.mk)
[ "$(sh "$SRC/patches/apply-synth-dexed.sh" "$DEXED")" = yes ] || {
	echo "FAILED: the Synth_Dexed patches do not apply"
	exit 1
}

# (the render tool's host headers stand in for Circle and CMSIS)
g++ -O2 -std=c++14 -w -D__circle__ -DRASPPI=4 -I"$REPO/tools/render/hostinc" -I"$DEXED/src" \
	-o "$OUT/controls-test" "$HERE/controls-test.cpp" "$DEXED"/src/*.cpp
"$OUT/controls-test"
