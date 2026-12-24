#!/bin/bash
#
# Checks the settings of each safe-boot level (config.lua, platform.SafeLevel:
# the boot-loop guard's, src/support/bootguard.h): 0 the file's, 1 the last
# good ones, 2 those without the network and the HDMI screen, 3 every
# default without them; and boot.mode (src/support/bootmode.h) through them,
# asked for and refused; slips in the file that Lua takes without a word; a
# board named on the release's card. On the host, with the host LuaJIT ($LUAJIT). Exit
# status 0 if they are.
#
# Usage: tests/host/safeboot.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
. "$HOST/luajit.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
"$LUAJIT" "$HOST/safeboot.lua" "$REPO" "$T"
