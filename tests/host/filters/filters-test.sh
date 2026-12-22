#!/bin/bash
#
# Host tests of the TG filter's modes (Synth_Dexed's PluginFx, as
# src/patches/synth-dexed-filters.diff leaves it): the classic filter's
# output bit for bit as before the patch; the nonlinear SVF's and the
# ladder's responses at a low level against their linear transfer functions;
# self-oscillation held to a level; no NaN or runaway at any setting; and
# each mode's cost on the host (the Pi's: tests/hw/filterbench.lua). Needs
# g++ and the Synth_Dexed submodule checked out.
#
# Usage: tests/host/filters/filters-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
REPO=$(cd "$SRC/.." && pwd)
DEXED=$REPO/Synth_Dexed
OUT=${TMPDIR:-/tmp}/filters-test.$$
mkdir -p "$OUT/base"
trap 'rm -rf "$OUT"' EXIT

[ "$(sh "$SRC/patches/apply-synth-dexed.sh" "$DEXED")" = yes ] || {
	echo "FAILED: the Synth_Dexed patches do not apply"
	exit 1
}
# the filter before the patch (no earlier patch changes PluginFx), as a class
# of another name
git -C "$DEXED" show HEAD:src/PluginFx.h > "$OUT/base/PluginFx.h"
cp "$OUT/base/PluginFx.h" "$OUT/base/PluginFxBase.h"
git -C "$DEXED" show HEAD:src/PluginFx.cpp > "$OUT/base/PluginFx.cpp"
FLAGS=(-O2 -std=c++14 -Wall -I"$DEXED/src")
g++ "${FLAGS[@]}" -DPluginFx=PluginFxBase -c -o "$OUT/base.o" "$OUT/base/PluginFx.cpp"
g++ "${FLAGS[@]}" -c -o "$OUT/fx.o" "$DEXED/src/PluginFx.cpp"
g++ "${FLAGS[@]}" -I"$OUT/base" -o "$OUT/filters-test" "$HERE/filters-test.cpp" "$OUT/fx.o" "$OUT/base.o"
"$OUT/filters-test"
