#!/bin/bash
#
# Host test of the extended algorithms (extalg-test.cpp; the programs from
# lua/algorithms.lua's compiler, extalg-gen.lua). Builds Synth_Dexed from
# the submodule with MiniDexed's patches applied (as the build applies
# them). Needs g++ and a host LuaJIT.
#
# Usage: tests/host/extalg/extalg-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
REPO=$(cd "$SRC/.." && pwd)
DEXED=$REPO/Synth_Dexed
. "$REPO/tests/host/luajit.sh"
OUT=${TMPDIR:-/tmp}/extalg-test.$$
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

"$LUAJIT" "$HERE/extalg-gen.lua" "$SRC" "$DEXED/src/fm_core.cpp" > "$OUT/programs"
# (the render tool's host headers stand in for Circle and CMSIS)
g++ -O2 -std=c++14 -w -D__circle__ -DRASPPI=4 -I"$REPO/tools/render/hostinc" -I"$DEXED/src" \
	-o "$OUT/extalg-test" "$HERE/extalg-test.cpp" "$DEXED"/src/*.cpp -pthread
"$OUT/extalg-test" < "$OUT/programs"
