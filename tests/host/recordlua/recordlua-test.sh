#!/bin/bash
#
# Host test of the recorder's Lua where a drive is pulled or full part way through a loop's save, where a reset comes while it
# records, and of the memory that the synths share (see recordlua.lua): the real Lua over made-up natives, with the host LuaJIT.
#
# Usage: tests/host/recordlua/recordlua-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
need_cores dexed
make_api
for what in pulled full reset hand memory; do
	"$LUAJIT" "$HERE/recordlua.lua" "$REPO" "$OUT" $what
done
