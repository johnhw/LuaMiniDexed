#!/bin/bash
#
# Host tests of the master compressor (src/audio/effect_compressor.cpp):
# its levels, timing, linked channels, DC blocker and cost; and, with the
# Synth_Dexed submodule checked out (MiniDexed's patches applied, as the
# build applies them), that it compresses as each TG's compressor does
# with the same settings. Needs g++.
#
# Usage: tests/host/compressor/compressor-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
REPO=$(cd "$SRC/.." && pwd)
DEXED=$REPO/Synth_Dexed
OUT=${TMPDIR:-/tmp}/compressor-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

FLAGS=()
if [ -f "$DEXED/src/compressor.h" ]; then
	PATCHES=()
	for p in $(sed -n 's/^SYNTH_DEXED_PATCHES := $(foreach p,\([^,]*\),.*/\1/p' "$SRC/Synth_Dexed.mk"); do
		PATCHES+=("$SRC/patches/synth-dexed-$p.diff")
	done
	[ "$(sh "$SRC/patches/apply-synth-dexed.sh" "$DEXED" "${PATCHES[@]}")" = yes ] || {
		echo "FAILED: the Synth_Dexed patches do not apply"
		exit 1
	}
	FLAGS=(-DWITH_DEXED -D__circle__ -DRASPPI=4 -I"$DEXED/src")
else
	echo "(the Synth_Dexed submodule is not checked out: no comparison with the TGs' compressor)"
fi

# (the render tool's host headers stand in for Circle and CMSIS)
g++ -O2 -std=c++14 -Wall -Wno-unused-function -I"$REPO/tools/render/hostinc" -I"$SRC/audio" "${FLAGS[@]}" \
	-o "$OUT/compressor-test" "$HERE/compressor-test.cpp" "$SRC/audio/effect_compressor.cpp"
"$OUT/compressor-test"
