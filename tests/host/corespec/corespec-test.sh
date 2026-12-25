#!/bin/bash
#
# A synth core's description (src/lua/corespec.lua), and the performance files of a
# core that has one (src/lua/synthcore.lua, with the core square): corespec-test.lua.
# Needs a host LuaJIT.
#
# Usage: tests/host/corespec/corespec-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
"$LUAJIT" "$HERE/corespec-test.lua" "$SRC"
