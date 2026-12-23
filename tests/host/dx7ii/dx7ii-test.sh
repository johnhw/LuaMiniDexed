#!/bin/bash
#
# Host test of the DX7II and TX802 voice features in Synth_Dexed's Dx7Note (see
# dx7ii-test.cpp). Builds from the Synth_Dexed submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/dx7ii/dx7ii-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
DEXED=$(cd "$SRC/.." && pwd)/Synth_Dexed
OUT=${TMPDIR:-/tmp}/dx7ii-test.$$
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

g++ -O2 -Wall -std=c++11 -I"$DEXED/src" -o "$OUT/dx7ii-test" \
	"$HERE/dx7ii-test.cpp" "$DEXED/src/dx7note.cpp" "$DEXED/src/env.cpp" "$DEXED/src/pitchenv.cpp" \
	"$DEXED/src/porta.cpp" "$DEXED/src/freqlut.cpp" "$DEXED/src/exp2.cpp" "$DEXED/src/sin.cpp" \
	"$DEXED/src/fm_op_kernel.cpp" "$DEXED/src/fm_core.cpp" "$DEXED/src/EngineMsfa.cpp"
"$OUT/dx7ii-test"
