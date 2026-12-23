#!/bin/bash
#
# Host test of a TG event queue (src/audio/dexedadapter.h): what ends sound
# see tgqueue-test.cpp). Builds Synth_Dexed from the submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/tgqueue/tgqueue-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_dexed

g++ -I"$HERE/inc" "${HostFlags[@]}" -I"$SRC/audio" -o "$OUT/tgqueue-test" "$HERE/tgqueue-test.cpp" "$DEXED"/src/*.cpp -pthread
"$OUT/tgqueue-test"
