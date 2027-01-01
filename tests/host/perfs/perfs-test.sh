#!/bin/bash
#
# Performances loaded, saved, undone and taken from, with the menus and scripts, in the real
# Lua (src/lua, the DX7's core) over made-up natives, a folder as the card and a clock of its
# own (world.lua): what must never be lost (perfs.lua).
#
# Usage: tests/host/perfs/perfs-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
need_cores dexed
make_api
for part in "" broken few two small kept drive; do
	"$LUAJIT" "$HERE/perfs.lua" "$REPO" "$OUT" $part
done
