#!/bin/bash
#
# Host test of the TX81Z's waves in Synth_Dexed's operator kernel (its C
# code; see waves-test.cpp). Builds from the Synth_Dexed submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/waves/waves-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
DEXED=$(cd "$SRC/.." && pwd)/Synth_Dexed
OUT=${TMPDIR:-/tmp}/waves-test.$$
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

g++ -O2 -Wall -std=c++11 -I"$DEXED/src" -o "$OUT/waves-test" \
	"$HERE/waves-test.cpp" "$DEXED/src/fm_op_kernel.cpp" "$DEXED/src/sin.cpp"
"$OUT/waves-test"
