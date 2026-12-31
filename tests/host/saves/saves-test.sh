#!/bin/bash
#
# What a save leaves when the card fails, or the power goes, at each thing it does to the card (saves.lua): voices with
# what is beside them, performances, scripts, checkpoints, in the real Lua over the made-up natives and card of
# ../perfs/world.lua.
#
# Usage: tests/host/saves/saves-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
need_cores dexed
make_api
"$LUAJIT" "$HERE/saves.lua" "$REPO" "$OUT"
