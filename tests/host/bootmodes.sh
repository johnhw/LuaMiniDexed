#!/bin/bash
#
# Checks the table of the boot's modes (lua/bootmodes.lua) against what has to agree with it:
#   - the names and their order: C++'s (support/bootmode.h's enum, bootmode.cpp), the
#     schema's choices, tools/deploy.py and tools/lua-sysex.py;
#   - each setting it holds is one, and the value it is held at is valid;
#   - each boot.has.NAME that C++ reads (core/config.h) and each config.has("NAME") in the
#     Lua is a capability; each capability without settings is asked for by one of them;
#   - docs/configuring.md's table (Read-only, iron and lockdown) says the same, mode by mode;
# and what each mode comes to, resolved from settings that ask for everything, by the file
# and by a board. On the host, with the host LuaJIT ($LUAJIT). Exit status 0 if all is so.
#
# Usage: tests/host/bootmodes.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
. "$HOST/luajit.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
"$LUAJIT" "$HOST/bootmodes.lua" "$REPO" "$T"
