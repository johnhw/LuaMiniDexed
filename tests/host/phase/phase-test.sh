#!/bin/bash
#
# Host test of the phase a note's oscillators start at (Dexed::setPhaseMode:
# see phase-test.cpp). Builds Synth_Dexed from the submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/phase/phase-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ "${HostFlags[@]}" -o "$OUT/phase-test" "$HERE/phase-test.cpp" "$DEXED"/*.cpp
"$OUT/phase-test"
