#!/bin/bash
#
# Host test of the pitch bend's steps and portamento's modes (synth_dexed's controls:
# see controls-test.cpp). Builds Synth_Dexed from the submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/controls/controls-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ "${HostFlags[@]}" -o "$OUT/controls-test" "$HERE/controls-test.cpp" "$DEXED"/*.cpp
"$OUT/controls-test"
