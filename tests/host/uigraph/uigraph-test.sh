#!/bin/bash
#
# Host test of tools/uigraph: the menus as a graph.
#   graph-test.lua   the measures, on small graphs, against the plainest way to work each out
#   planted.lua      faults put into the menus of a Pi with one TG, one of each kind (its comments say which): the
#                    report must name them
#   fickle.lua       a control that does not do the same each time: the walk must say that it cannot be believed
# and the menus as they are, with two TGs: no way in or out may be missing, and what the walk met is what its model has.
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"

"$LUAJIT" "$HERE/graph-test.lua" "$REPO"

tool=$REPO/tools/uigraph/uigraph.sh
"$tool" -a -t 2 > "$OUT/now" 2>&1 & now=$!
"$tool" -a -t 1 -c "$HERE/planted.lua" > "$OUT/planted" 2>&1 & planted=$!
"$tool" -u -a -t 1 -c "$HERE/fickle.lua" > "$OUT/fickle" 2>&1 & fickle=$!

status=0
failed() { echo "FAILED: $1"; status=1; }
has() { grep -qF -- "$2" "$OUT/$1" || failed "$1: no \"$2\""; }
has_not() { ! grep -qF -- "$2" "$OUT/$1" || failed "$1: \"$2\""; }

wait $now || { failed "the walk of the menus"; tail -20 "$OUT/now"; }
has now "Yes: from every state there is a way to every other"
has now "0 arcs whose only way back is through a reset"
has now "When one TG"
for item in Wipe TGn/Send Smash Rail1; do has_not now $item; done

wait $planted || { failed "the walk with faults planted"; tail -20 "$OUT/planted"; }
has planted "No: 2 strongly connected components"
has planted " 1. /TG1/Trap"
has planted "/TGn: Wipe"
has planted "nothing takes it back (performance.lua)"
has planted "one click too many at /TG1 > Wipe does it"
# under HEADING, a line with all the WORDS
under() { sed -n "/^$1/,/^\$/p" "$OUT/planted" | grep -F -- "$2" | grep -qF -- "$3" || failed "planted: $1: no \"$2\" with \"$3\""; }
# LINE of the dodgy places, and the next: the place, and why
dodgy() { sed -n '/^The dodgy/,$p' "$OUT/planted" | grep -A1 -F -- "$1" | grep -qF -- "$2" || failed "planted: $1: not \"$2\""; }
has planted "1 arcs whose only way back is through a reset (double click). The first: /TG1 > Pit, click"
dodgy "/TG1 > Pit" "the only way back is through a reset"
dodgy "/TGn: Smash" "only by loading the performance again"
under Rude "refused" "/TGn/Send"
under Rude "not kept" "/TGn/Keeper"
under Rude "nothing" "/TGn/Rail1"
dodgy "/TGn/Send (" "read-only (boot.mode): a walk to a refusal"
dodgy "/TGn/Keeper (" "not kept, which the display does not say"
under Railroads "5 at the most" "/TG1/Rail1 > Rail2"
dodgy "/TG1/Rail1 > Rail2" "a railroad"
dodgy "/TGn/Rail1/Rail2" "a level for one item"

if wait $fickle; then failed "a control that does not do the same each time was believed"; fi
has fickle "another time, the same actions came to"
exit $status
