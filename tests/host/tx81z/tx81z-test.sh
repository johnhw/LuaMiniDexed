#!/bin/bash
#
# Host test of the TX81Z's operator features in Synth_Dexed's Dx7Note (see
# tx81z-test.cpp). Builds from the Synth_Dexed submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/tx81z/tx81z-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
DEXED=$(cd "$SRC/.." && pwd)/Synth_Dexed
OUT=${TMPDIR:-/tmp}/tx81z-test.$$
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

g++ -O2 -Wall -std=c++11 -I"$DEXED/src" -o "$OUT/tx81z-test" \
	"$HERE/tx81z-test.cpp" "$DEXED/src/dx7note.cpp" "$DEXED/src/env.cpp" "$DEXED/src/pitchenv.cpp" \
	"$DEXED/src/porta.cpp" "$DEXED/src/freqlut.cpp" "$DEXED/src/exp2.cpp" "$DEXED/src/sin.cpp" \
	"$DEXED/src/fm_op_kernel.cpp" "$DEXED/src/fm_core.cpp" "$DEXED/src/EngineMsfa.cpp"
"$OUT/tx81z-test"
