#!/bin/bash
#
# Host test of the DX7 EG in Lua (examples/scripts/dx7eg.lua's model)
# against the engine's (Synth_Dexed's env.cpp, as patched): see
# dx7eg-test.lua. Needs g++ and a host LuaJIT.
#
# Usage: tests/host/dx7eg/dx7eg-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
REPO=$(cd "$SRC/.." && pwd)
DEXED=$REPO/Synth_Dexed
. "$REPO/tests/host/luajit.sh"
OUT=${TMPDIR:-/tmp}/dx7eg-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

if [ ! -f "$DEXED/src/env.cpp" ]; then
	echo "skipped: the Synth_Dexed submodule is not checked out"
	exit 77
fi

# MiniDexed's patches, as the build applies them (src/Synth_Dexed.mk)
[ "$(sh "$SRC/patches/apply-synth-dexed.sh" "$DEXED")" = yes ] || {
	echo "FAILED: the Synth_Dexed patches do not apply"
	exit 1
}

g++ -O2 -std=c++14 -w -D__circle__ -DRASPPI=4 -I"$REPO/tools/render/hostinc" -I"$DEXED/src" \
	-o "$OUT/dx7eg-env" "$HERE/dx7eg-env.cpp" "$DEXED/src/env.cpp"
"$LUAJIT" "$HERE/dx7eg-test.lua" "$REPO/examples/scripts/dx7eg.lua" "$OUT/dx7eg-env" "$SRC/lua"
