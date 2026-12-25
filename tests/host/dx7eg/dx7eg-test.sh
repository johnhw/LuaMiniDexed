#!/bin/bash
#
# Host test of the DX7 EG in Lua (examples/scripts/dx7eg.lua's model)
# against the engine's (Synth_Dexed's env.cpp, as patched): see
# dx7eg-test.lua. Needs g++ and a host LuaJIT.
#
# Usage: tests/host/dx7eg/dx7eg-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
need_dexed

g++ "${HostFlags[@]}" -o "$OUT/dx7eg-env" "$HERE/dx7eg-env.cpp" "$DEXED/src/env.cpp"
"$LUAJIT" "$HERE/dx7eg-test.lua" "$REPO/examples/scripts/dx7eg.lua" "$OUT/dx7eg-env" "$SRC/lua" "$SRC/cores/dexed/lua"
