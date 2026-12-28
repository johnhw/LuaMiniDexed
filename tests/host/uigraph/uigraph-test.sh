#!/bin/bash
#
# Host test of tools/uigraph: the menus as a graph.
#   graph-test.lua   the measures, on small graphs, against the plainest way to work each out
#   planted.lua      faults put into the menus of a Pi with one TG: a screen with no way out, a command that
#                    writes over a file with no question: the report must name them
#   fickle.lua       a control that does not do the same each time: the walk must say that it cannot be believed
# and the menus as they are, with two TGs: no way in or out may be missing, and what the walk met is what its model has.
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"

"$LUAJIT" "$HERE/graph-test.lua" "$REPO"

tool=$REPO/tools/uigraph/uigraph.sh
"$tool" -a -t 2 > "$OUT/now" 2>&1 & now=$!
"$tool" -a -t 1 -c "$HERE/planted.lua" > "$OUT/planted" 2>&1 & planted=$!
"$tool" -a -t 1 -c "$HERE/fickle.lua" > "$OUT/fickle" 2>&1 & fickle=$!

status=0
failed() { echo "FAILED: $1"; status=1; }
has() { grep -qF -- "$2" "$OUT/$1" || failed "$1: no \"$2\""; }
has_not() { ! grep -qF -- "$2" "$OUT/$1" || failed "$1: \"$2\""; }

wait $now || { failed "the walk of the menus"; tail -20 "$OUT/now"; }
has now "Yes: from every state there is a way to every other"
has now "/Performance/Save: Overwrite"
has_not now "Wipe"

wait $planted || { failed "the walk with faults planted"; tail -20 "$OUT/planted"; }
has planted "No: 2 strongly connected components"
has planted " 1. /TG1/Trap"
has planted "/TGn: Wipe"
has planted "nothing takes it back (performance.lua)"
has planted "one click too many at /TG1 > Wipe does it"

if wait $fickle; then failed "a control that does not do the same each time was believed"; fi
has fickle "another time, the same actions came to"
exit $status
