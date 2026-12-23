#!/bin/bash
#
# Host test of the pitch bend's steps and portamento's modes (synth-dexed-controls.diff:
# see controls-test.cpp). Builds Synth_Dexed from the submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/controls/controls-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_dexed

g++ "${HostFlags[@]}" -o "$OUT/controls-test" "$HERE/controls-test.cpp" "$DEXED"/src/*.cpp
"$OUT/controls-test"
