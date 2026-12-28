#!/bin/bash
#
# Host tests of the TG's overdrive (Synth_Dexed's PluginFxDrive, as
# src/cores/dexed/synth_dexed has it): off, the engine's output
# is untouched; the harmonics, the aliasing and the level of driven sines; the
# made-up level of DX7 voices; no click as it comes and goes or as the drive
# moves; silence after silence; and any setting at any rate. Needs g++.
#
# Usage: tests/host/overdrive/overdrive-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ -O2 -std=c++14 -Wall -I"$DEXED" -I"$SRC/audio" -o "$OUT/overdrive-test" "$HERE/overdrive-test.cpp" \
	"$DEXED/PluginFx.cpp"
"$OUT/overdrive-test"
g++ "${HostFlags[@]}" -o "$OUT/overdrive-voices" "$HERE/overdrive-voices.cpp" "$DEXED"/*.cpp
"$OUT/overdrive-voices" "$SRC/cores/dexed/lua/voices_rom.lua"
