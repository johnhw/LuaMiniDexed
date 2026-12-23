#!/bin/bash
#
# Checks lua/i2c.lua and lua/spi.lua on the host, the natives stubbed: the
# bytes sent from a string or a table, and the string's buffer long enough
# (a byte past it was written: LuaJIT copies a string with its 0). With the
# host LuaJIT ($LUAJIT). Exit status 0 if all pass.
#
# Usage: tests/host/i2c.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
. "$HOST/luajit.sh"
"$LUAJIT" "$HOST/i2c.lua" "$REPO"
