# core-drums.sh: what the core drums has of its own (src/cores/drums): the menus find the drum that a key plays, as the engine does;
# the pages of a drum's menu. Run by tests/run-core.sh, with its kernel.
#
D=$OUT/core-drums
mkdir -p "$D"
card
mcopy -o -i "$OUT/sd.img" "$OUT/core-minidexed.lua" ::/minidexed.lua
mmd -D s -i "$OUT/sd.img" ::/lua 2> /dev/null
mcopy -o -i "$OUT/sd.img" "$TESTS/core-drums.lua" ::/lua/drumtest.lua
cat > "$D/own.cmd" <<'E2'
wait until 9000 require("main").settled
lua T = require "drumtest"
lua T.keys()
lua T.menus()
midi 90 2a 50
wait 200
lua T.found()
midi 90 24 50
wait 200
lua T.stays()
quit 0
E2
"$TESTS/run-qemu.sh" -t 160 "$D/own.cmd" > "$D/own.out" 2>&1 || { STATUS=1; tail -5 "$D/own.out"; }
L=$OUT/own.log
check "drums: a key's drum, in the menus and in the engine" "$L" "KEYS	0	1[0-9][0-9]"
check "drums: a page of a drum" "$L" "PAGE	true	TG1 Drum 2[|]Cutoff[|]2.6 kHz"
check "drums: press and turn: the same item of the next" "$L" "NEXT	/TG1/Edit Voice/Drum 3/Filter/Cutoff	TG1 Drum 3[|]Cutoff[|]4.7 kHz"
check "drums: and it is that one's" "$L" "SET	111	100"
check "drums: Back goes to its own list" "$L" "BACK	/TG1/Edit Voice/Drum 3$"
check "drums: a time, as time" "$L" "TIME	true	TG1 Drum 1[|]Time[|]351 ms"
check "drums: Drum by Key waits" "$L" "WAITS	true	TG1[|]Drum by Key[|]Play a key"
check "drums: and goes to the drum that is struck" "$L" "FOUND	/TG1/Edit Voice/Drum 3$"
check "drums: elsewhere a key only plays" "$L" "STAYS	/TG1/Edit Voice/Play"
