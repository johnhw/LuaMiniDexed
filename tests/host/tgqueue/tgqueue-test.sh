#!/bin/bash
#
# Host test of a TG event queue (src/audio/dexedadapter.h): what ends sound
# see tgqueue-test.cpp). Builds Synth_Dexed from the submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/tgqueue/tgqueue-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
REPO=$(cd "$SRC/.." && pwd)
DEXED=$REPO/Synth_Dexed
OUT=${TMPDIR:-/tmp}/tgqueue-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

if [ ! -f "$DEXED/src/fm_op_kernel.cpp" ]; then
	echo "skipped: the Synth_Dexed submodule is not checked out"
	exit 0
fi

# The patches, in the build's order (Synth_Dexed.mk)
PATCHES=()
for p in $(sed -n 's/^SYNTH_DEXED_PATCHES := $(foreach p,\([^,]*\),.*/\1/p' "$SRC/Synth_Dexed.mk"); do
	PATCHES+=("$SRC/patches/synth-dexed-$p.diff")
done
[ "$(sh "$SRC/patches/apply-synth-dexed.sh" "$DEXED" "${PATCHES[@]}")" = yes ] || {
	echo "FAILED: the Synth_Dexed patches do not apply"
	exit 1
}

# (the render tool's host headers stand in for Circle and CMSIS)
g++ -O2 -std=c++14 -w -D__circle__ -DRASPPI=4 -I"$HERE/inc" -I"$REPO/tools/render/hostinc" -I"$DEXED/src" -I"$SRC/audio" \
	-o "$OUT/tgqueue-test" "$HERE/tgqueue-test.cpp" "$DEXED"/src/*.cpp
"$OUT/tgqueue-test"
