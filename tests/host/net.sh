#!/bin/bash
#
# Checks lua/net.lua on the host, the natives stubbed: each service's ports
# (moved ones, a script's own), one refused or failed not published over
# mDNS, and a link that drops while a new mDNS name is being chosen. With
# the host LuaJIT ($LUAJIT). Exit status 0 if all pass.
#
# Usage: tests/host/net.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
. "$HOST/luajit.sh"
"$LUAJIT" "$HOST/net.lua" "$REPO"
