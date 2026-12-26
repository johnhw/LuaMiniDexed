#!/bin/bash
#
# Checks pinsafe (src/lua/pinsafe.lua, src/lua/pinsafe/) and pinguard on the
# host: a made-up circuit (circuit.lua) wired rightly and in the ways that go
# wrong, and what is found and advised for each; no pin driven against a short
# for longer than a few millionths of a second; wpa_supplicant.conf files with
# the slips people make; EDIDs; and what the network, the display and the
# power are said to be. With the host LuaJIT ($LUAJIT). Exit status 0 if all pass.
#
# Usage: tests/host/pinsafe/pinsafe-test.sh
#        SHOW=1 prints a report as it goes on the card
#
HOST=$(cd "$(dirname "$0")/.." && pwd)
REPO=$(cd "$HOST/../.." && pwd)
. "$HOST/luajit.sh"
"$LUAJIT" "$HOST/pinsafe/pinsafe-test.lua" "$REPO"
