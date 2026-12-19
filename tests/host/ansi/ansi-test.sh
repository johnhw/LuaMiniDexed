#!/bin/bash
#
# Host test of tools/ansi2lua.py (ANSI art as pictures for the HDMI screen;
# see ansi-test.py). Needs python3 and a host LuaJIT ($LUAJIT).
#
# Usage: tests/host/ansi/ansi-test.sh
#
HERE=$(cd "$(dirname "$0")" && pwd)
LUAJIT=${LUAJIT:-$HOME/build/luajit-host/src/luajit}
exec python3 "$HERE/ansi-test.py" "$LUAJIT"
