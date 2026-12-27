#!/bin/bash
#
# Host test of lua/card.lua's reboot, which waits for a save, and of main.lua's
# part of the boot-loop guard: when the settings are kept as the last good
# ones, and when a safe boot restarts by itself (tests/host/card.lua).
#
# Usage: tests/host/card.sh   (needs a host LuaJIT: tests/host/luajit.sh)
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
. "$HOST/luajit.sh"
"$LUAJIT" "$HOST/card.lua" "$REPO"
