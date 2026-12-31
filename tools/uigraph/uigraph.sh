#!/bin/bash
#
# The menus as a graph of states and actions, walked in the real Lua on this computer, and what the
# graph says of them: whether one can get everywhere and back, how far it is, what a mistake costs,
# whether a control does the same everywhere, what cannot be taken back, or only by a reset, which
# ways are long with nothing to choose, too deep, or end in a refusal; and the dodgy places, worst first.
# They are walked again with a read-only card, with an empty one, and with one TG, to find the refusals. What each means, and what it leaves out: notes/ui-graph.md.
#
# Usage: tools/uigraph/uigraph.sh [-t TGS] [-c FILE.lua] [-a]
#   -t TGS    the Pi's tone generators (8; 1 to 32)
#   -c FILE   a Lua file run before the menus are built, as SD:/lua/startup.lua is: to try a change
#             of the menus (menu/layout.lua's tables) or of the controls (config.current.controls)
#   -a        all of each list, not its first lines
#   -u        as they usually are only: not the walks with a read-only card and the like (quicker)
#
# Needs g++ and a host LuaJIT (tests/host/luajit.sh finds it). 8 TGs take about a minute.
#
. "$(dirname "$0")/../../tests/host/lib.sh"
. "$REPO/tests/host/luajit.sh"
need_cores dexed
make_api
walk() { "$LUAJIT" "$HERE/uigraph.lua" "$REPO" "$@"; }
PIDS=()
if [[ " $* " != *" -u "* ]]; then
	for c in readonly empty one; do
		mkdir "$OUT/$c"
		cp "$OUT/api.lua" "$OUT/$c/"
		walk "$OUT/$c" "$@" -t 2 -w "$c" > "$OUT/$c/rude.lua" & PIDS+=($!)
	done
fi
status=0
for p in "${PIDS[@]}"; do wait "$p" || status=1; done
if [ $status -ne 0 ]; then
	echo "a walk with the menus not as usual failed:"
	grep -L "^return" "$OUT"/*/rude.lua | xargs -r head -20
	exit 1
fi
walk "$OUT" "$@"
