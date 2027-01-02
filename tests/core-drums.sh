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
lua T.keys(1, 0, 31, 1)
lua T.keys(1, 32, 63, 1)
lua T.keys(1, 64, 95, 1)
lua T.keys(1, 96, 127, 1)
lua T.keys(5, 0, 127, 7)
lua T.keys(10, 0, 127, 7)
lua T.keys_said()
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
check "drums: press and turn: the same item of the next" "$L" "NEXT	/TG1/Edit Voice/Drums 1-4/3 Closed hat/Filter/Cutoff	TG1 Drum 3[|]Cutoff[|]4.7 kHz"
check "drums: and it is that one's" "$L" "SET	111	100"
check "drums: Back goes to its own list" "$L" "BACK	/TG1/Edit Voice/Drums 1-4/3 Closed hat$"
check "drums: from the fourth, to the next four" "$L" "OVER	/TG1/Edit Voice/Drums 5-8/5 Tom/Filter/Cutoff"
check "drums: and Back is to that list" "$L" "LIST	/TG1/Edit Voice/Drums 5-8	5 Tom"
check "drums: and that list's item above it" "$L" "ABOVE	/TG1/Edit Voice	Drums 5-8"
check "drums: and back to the four before" "$L" "UNDER	/TG1/Edit Voice/Drums 1-4/4 Open hat/On"
check "drums: called by what they are" "$L" "CALLED	true	true	true"
check "drums: a pitch as a note: no frequency" "$L" "NOTE	true	(nil|false)"
check "drums: fixed: a frequency" "$L" "FIXED	true	TG1 Drum 1[|]Frequency[|]100 Hz"
check "drums: a hundredth up" "$L" "HZ	101$"
check "drums: and down, finer below 100" "$L" "HZ	98[.]5$"
check "drums: a time, as time" "$L" "TIME	true	TG1 Drum 1[|]Time[|]351 ms"
check "drums: Drum by Key waits" "$L" "WAITS	true	TG1[|]Drum by Key[|]Play a key"
check "drums: and goes to the drum that is struck" "$L" "FOUND	/TG1/Edit Voice/Drums 1-4/3 Closed hat$"
check "drums: elsewhere a key only plays" "$L" "STAYS	/TG1/Edit Voice/Play"
