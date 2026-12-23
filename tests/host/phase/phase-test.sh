#!/bin/bash
#
# Host test of the phase a note's oscillators start at (Dexed::setPhaseMode:
# see phase-test.cpp). Builds Synth_Dexed from the submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/phase/phase-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_dexed

g++ "${HostFlags[@]}" -o "$OUT/phase-test" "$HERE/phase-test.cpp" "$DEXED"/src/*.cpp
"$OUT/phase-test"
