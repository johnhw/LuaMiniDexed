#!/bin/bash
#
# Host tests of the TG filter's modes (Synth_Dexed's PluginFx, as
# src/cores/dexed/synth_dexed has it): the classic filter's
# output bit for bit as before the patch; the nonlinear SVF's and the
# ladder's responses at a low level against their linear transfer functions;
# self-oscillation held to a level; no NaN or runaway at any setting; and
# each mode's cost on the host (the Pi's: tests/hw/filterbench.lua). Needs g++.
#
# Usage: tests/host/filters/filters-test.sh
#
. "$(dirname "$0")/../lib.sh"

mkdir -p "$OUT/base"

# the classic filter as upstream has it (upstream/, never edited), as a class of another name
cp "$HERE"/upstream/PluginFx.* "$OUT/base/"
cp "$OUT/base/PluginFx.h" "$OUT/base/PluginFxBase.h"
FLAGS=(-O2 -std=c++14 -Wall -I"$DEXED" -I"$SRC/audio")
g++ "${FLAGS[@]}" -DPluginFx=PluginFxBase -c -o "$OUT/base.o" "$OUT/base/PluginFx.cpp"
g++ "${FLAGS[@]}" -c -o "$OUT/fx.o" "$SRC/audio/tgfilter.cpp"
g++ "${FLAGS[@]}" -I"$OUT/base" -o "$OUT/filters-test" "$HERE/filters-test.cpp" "$OUT/fx.o" "$OUT/base.o"
"$OUT/filters-test"
