#!/bin/bash
#
# Host test of a voice edited while its notes sound (synth-dexed-held.diff:
# see voiceedit-test.cpp). Builds Synth_Dexed from the submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/voiceedit/voiceedit-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_dexed

g++ "${HostFlags[@]}" -o "$OUT/voiceedit-test" "$HERE/voiceedit-test.cpp" "$DEXED"/src/*.cpp
"$OUT/voiceedit-test"
