#!/bin/bash
#
# What a performance's file has that this version does not understand is there after
# a save (kept.lua): settings, choices, values past their range, voices and their waves,
# as Lua and as JSON. On the host, with the host LuaJIT ($LUAJIT); on the
# synthesizer: tests/lua/kept.lua.
#
# Usage: tests/host/kept/kept-test.sh
#
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
. "$REPO/tests/host/luajit.sh"
"$LUAJIT" "$HERE/kept.lua" "$REPO"
