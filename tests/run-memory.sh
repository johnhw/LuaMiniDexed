#!/bin/bash
#
# Memory running out (notes/memory.md). It is in two parts since the boot (CKernel::SplitMemory):
# large blocks (recordings, samples), and the heap for all the rest.
#   - A recording longer than its part gets less; the heap has as much as before, and gives
#     none to it. Its memory comes back when it is off, time after time.
#   - A script that takes all it can, beside it, gets "not enough memory", caught or not; Lua
#     goes on, notes play and a performance is saved, with no reset, at the first try. The same with little left
#     of the heap (md_test_use_memory: a leak, say).
#   - With nothing left C++ stops the kernel (on a Pi it restarts, 2 s later): silence, and
#     the reason in the log.
#
# Usage: tests/run-memory.sh   (after qemu/build.sh)
#
. "$(dirname "$0")/lib.sh"
STATUS=0
left() {	# KB: the commands on stdin run with that much left
	{
		echo 'wait until 9000 require("main").settled'
		echo "lua print('LEFT', require('native').test.md_test_use_memory($1))"
		cat
	} > "$OUT/memory-$1.cmd"
	card
	LUA_ERRORS_OK=1 "$TESTS/run-qemu.sh" -t 60 "$OUT/memory-$1.cmd" > "$OUT/memory-$1.out" 2>&1
}

left 9000000 <<'EOF2' || { STATUS=1; tail -3 "$OUT/memory-9000000.out"; }
lua N = require "native" H = N.md_heap_free() A = N.md_record_alloc(1e6, 0) print("ALL", A > 600, math.abs(N.md_heap_free() - H) < 4096)
lua local same = true for i = 1, 200 do local x = N.md_record_alloc(i % 3 == 0 and 0 or i % 2 == 0 and 1e6 or 30, 0) if i % 3 ~= 0 then same = same and x == (i % 2 == 0 and A or 30) end end print("AGAIN", same, math.abs(N.md_heap_free() - H) < 4096)
lua print("LEAVES", A - N.md_record_alloc(1e6, 100) > 100)
lua print("NONE", N.md_record_alloc(1e6, 4000), N.md_record_alloc(0, 0))
quit 0
EOF2
L=$OUT/memory-9000000.log
check "a recording longer than the memory: all there is, none of it the heap's" "$L" "ALL	true	true"
check "its memory comes back, 200 times" "$L" "AGAIN	true	true"
check "some of it left for others" "$L" "LEAVES	true"
check "more to be left than there is: none, and no harm" "$L" "NONE	0	0"

# (9000000: nothing used up)
for kb in 9000001 96000 64000; do
	left $kb <<'EOF2' || { STATUS=1; tail -3 "$OUT/memory-$kb.out"; }
lua local c = require "config" c.set("record.seconds", 10800) c.set("record.mode", "once") print("RECORDS", require("record").start())
wait 200
lua print("GREEDY", pcall(function() local t = {} for i = 1, 20000 do t[i] = ("x"):rep(65536) .. i end end))
wait 300
lua T = {} for i = 1, 20000 do T[i] = ("y"):rep(65536) .. i end
wait 300
lua T = nil
wait 300
midi 90 45 64
wait 300
lua print("PLAYS", (require("synth").voice_count(1)), require("native").md_tg_peak(1) > 0, require("record").status().state)
lua require("performance").save_as(false, function(ok, why) print("SAVED", ok, why) end)
wait 1500
lua KEEP = {} for i = 1, 400000 do KEEP[i] = { i } end
lua T = {} for i = 1, 20000 do T[i] = ("y"):rep(65536) .. i end
lua T = nil require("performance").save_as(false, function(ok, why) print("AT ONCE", ok, why) end)
wait 1500
quit 0
EOF2
	L=$OUT/memory-$kb.log
	check "$kb KB of the heap left, recording: a script is refused the rest" "$L" "GREEDY	false	not enough memory"
	check "$kb KB of the heap left: a note plays then, and is recorded" "$L" "PLAYS	1	true	recording"
	check "$kb KB of the heap left: a performance is saved" <(grep -a "lua: SAVED" "$L" | head -1) "SAVED	true"
	check "$kb KB of the heap left: and at once after a script took it all, where a collection takes long" "$L" "AT ONCE	true"
	grep -a "Full reset\|Lua stopped" "$L" && { echo "memory: $kb KB left: Lua was reset: FAILED"; STATUS=1; }
done

# Less than Lua leaves free for the rest, and than a new Lua needs: it goes on as it is
left 20000 <<'EOF2' || { STATUS=1; tail -3 "$OUT/memory-20000.out"; }
wait 500
midi 90 45 64
wait 300
lua print("PLAYS", (require("synth").voice_count(1)))
quit 0
EOF2
check "20 MB left: a note plays" "$OUT/memory-20000.log" "PLAYS	1"

# (within some seconds: whatever C++ makes next. Now and then the heap's lists hold all that it asks for in
# that time, and nothing stops: tried again then)
for _ in 1 2 3; do
	left 0 <<'EOF2' > /dev/null
wait 4000
lua print("NOT STOPPED")
quit 0
EOF2
	grep -aq "lua: NOT STOPPED" "$OUT/memory-0.log" || break
done
check "nothing left: the reason is logged" "$OUT/memory-0.log" "main: C\+\+ terminate \(out of memory\?\)"
card
exit $STATUS
