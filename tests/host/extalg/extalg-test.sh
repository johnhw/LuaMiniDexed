#!/bin/bash
#
# Host test of the extended algorithms (extalg-test.cpp; the programs from
# lua/algorithms.lua's compiler, extalg-gen.lua). Builds Synth_Dexed from
# the submodule with MiniDexed's patches applied (as the build applies
# them). Needs g++ and a host LuaJIT.
#
# Usage: tests/host/extalg/extalg-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
need_dexed

"$LUAJIT" "$HERE/extalg-gen.lua" "$SRC" "$DEXED/src/fm_core.cpp" > "$OUT/programs"
g++ "${HostFlags[@]}" -o "$OUT/extalg-test" "$HERE/extalg-test.cpp" "$DEXED"/src/*.cpp -pthread
"$OUT/extalg-test" < "$OUT/programs"
