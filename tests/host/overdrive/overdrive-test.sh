#!/bin/bash
#
# Host tests of the TG's overdrive (Synth_Dexed's PluginFxDrive, as
# src/cores/dexed/patches/synth-dexed-overdrive.diff leaves it): off, the engine's output
# is untouched; the harmonics, the aliasing and the level of driven sines; the
# made-up level of DX7 voices; no click as it comes and goes or as the drive
# moves; silence after silence; and any setting at any rate. Needs g++ and the
# Synth_Dexed submodule checked out.
#
# Usage: tests/host/overdrive/overdrive-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_dexed

g++ -O2 -std=c++14 -Wall -I"$DEXED/src" -o "$OUT/overdrive-test" "$HERE/overdrive-test.cpp" \
	"$DEXED/src/PluginFx.cpp"
"$OUT/overdrive-test"
g++ "${HostFlags[@]}" -o "$OUT/overdrive-voices" "$HERE/overdrive-voices.cpp" "$DEXED"/src/*.cpp
"$OUT/overdrive-voices" "$SRC/cores/dexed/lua/voices_rom.lua"
