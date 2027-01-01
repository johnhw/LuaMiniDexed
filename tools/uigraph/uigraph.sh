#!/bin/bash
#
# The menus as a graph of states and actions, walked in the real Lua on this computer, and what the
# graph says of them: whether one can get everywhere and back, how far it is, what a mistake costs,
# whether a control does the same everywhere, what cannot be taken back, or only by a reset, which
# ways are long with nothing to choose, too deep, or end in a refusal; and the dodgy places, worst first.
# They are walked again with a read-only card, with an empty one, and with one TG, to find the refusals. What each means, and what it leaves out: notes/ui-graph.md.
#
# Usage: tools/uigraph/uigraph.sh [-t TGS] [-s SYNTH,...] [-c FILE.lua] [-a] [-u]
#   -t TGS    the Pi's tone generators (8; 1 to 32)
#   -s SYNTHS the synths in the kernel, the first on every TG (dexed); all: all there are, the DX7 first
#   -c FILE   a Lua file run before the menus are built, as SD:/lua/startup.lua is: to try a change
#             of the menus (menu/layout.lua's tables) or of the controls (config.current.controls)
#   -a        all of each list, not its first lines
#   -u        as they usually are only: not the walks with a read-only card and the like (quicker)
#
# Needs g++ and a host LuaJIT (tests/host/luajit.sh finds it). 8 TGs take about a minute.
#
. "$(dirname "$0")/../../tests/host/lib.sh"
. "$REPO/tests/host/luajit.sh"
synths=dexed
args=()
while [ $# -gt 0 ]; do
	if [ "$1" = -s ]; then synths=${2:?uigraph.sh: -s: which synths (src/cores), or all}; shift; else args+=("$1"); fi
	shift
done
set -- "${args[@]}"
[ "$synths" != all ] || synths=$(echo dexed $(printf '%s\n' $Cores | grep -vx dexed) | tr ' ' ,)
for s in ${synths//,/ }; do
	[[ " $(echo $Cores) " == *" $s "* ]] || { echo "uigraph.sh: no synth \"$s\": $(echo $Cores), or all" >&2; exit 2; }
done
need_cores ${synths//,/ }
set -- "$@" -s "$synths"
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
