#!/bin/bash
#
# Watchdog and full reset test (Step 8):
#   - Lua busy for 300 ms, a note on at 250 ms: it waited 50 ms, under
#     lua.late_note (100 ms), and plays when Lua comes back;
#   - serial MIDI bytes in two chunks (running status) at 250 and 280 ms:
#     parsed by C++ as they arrive, played when Lua comes back;
#   - a note on queued at 0 ms: too late when Lua comes back, skipped; its
#     note off still plays;
#   - All Sound Off at 100 ms while Lua is busy: C++ silences the TGs at
#     once, and Lua does too when it is back (two synth lines per TG);
#   - an endless loop is stopped after lua.watchdog_stop (1000 ms) and Lua
#     goes on; so is a pattern match backtracking for ever (in C);
#   - so is a loop in a module of the user's own, which a script requires (it
#     is not compiled), and one that catches the error each time, at the hard
#     stop, 10 s;
#   - a script whose tick handler waits in a loop for a file (each look kicks
#     the watchdog) is stopped at the hard stop and unloaded; no reset;
#   - main.tick() fails: an automatic full reset; again within 60 s: one
#     in safe mode;
#   - "reset": a new Lua state boots, the console goes on, notes play; the
#     watchdog, turned off before it, is on again;
#   - the reset SysEx (F0 7D 4D 44 05 01 F7): the same in safe mode, without
#     startup.lua or the scripts (the settings are read);
#   - a script that loops as it loads is stopped after 10 s though lua.watchdog_stop is 0
#     (on a Pi the boot's hardware watchdog would come at 15 s).
# The synth note lines and the marked log lines are compared with
# tests/expected/watchdog.gz.
#
# Usage: tests/run-watchdog.sh   (after qemu/build.sh; FREEZE=1 to accept)
#
. "$(dirname "$0")/lib.sh"

# The console's input must stay under 2048 bytes (Circle's serial buffer;
# QEMU sends it all at once), so the busy loops use one helper:
# B(ms, {{at_ms, device, byte, ...}, ...}) keeps the main loop for ms ms and
# injects each message at its time (ttyS1: as raw serial bytes); any not
# yet injected when the time is up (a slow host) are injected then
helper="lua _G.B=function(ms,ev) local N,ffi=require'native',require'ffi'; local function J(e) local n=#e-2; local b=ffi.new('uint8_t[?]',n,{unpack(e,3)}); if e[2]=='ttyS1' then N.md_midi_inject_raw(e[2],b,n) else N.md_midi_inject(e[2],b,n,0) end end; local t,i=N.md_clock_us(),1; while N.md_clock_us()-t<ms*1000 do local e=ev[i]; if e and N.md_clock_us()-t>=e[1]*1000 then J(e); i=i+1 end end; for j=i,#ev do J(ev[j]) end end"
{
	echo "trace synth on"
	echo "$helper"
	echo "echo -- busy 300 ms; a note on at 250 ms plays when Lua is back"
	echo "lua B(300,{{250,'umidi1',0x90,60,100}})"
	echo "wait 50"
	echo "midi 80 3c 00"
	echo "echo -- busy 300 ms; serial bytes at 250 and 280 ms (90 3E | 64 3E 00): played when Lua is back"
	echo "lua B(300,{{250,'ttyS1',0x90,62},{280,'ttyS1',100,62,0}})"
	echo "wait 50"
	echo "echo -- a note on queued at 0 ms is skipped; its note off (at 299 ms) still plays"
	echo "lua B(300,{{0,'umidi1',0x90,62,100},{299,'umidi1',0x80,62,0}})"
	echo "wait 50"
	echo "echo -- All Sound Off at 100 ms while Lua is busy: C++ takes it at once"
	echo "midi 90 43 64"
	echo "lua B(300,{{100,'umidi1',0xB0,120,0}})"
	echo "wait 50"
	echo "echo -- an endless loop is stopped"
	echo "lua while true do end"
	echo "wait 50"
	echo "echo -- a pattern match that backtracks for ever (in C) is stopped too"
	echo "lua string.rep('a',3000):find(string.rep('a-',12)..'b')"
	echo "wait 50"
	echo "run loops.cmd"
	echo "wait 50"
	echo "midi 90 3d 64"
	echo "midi 80 3d 00"
	echo "echo -- main.tick() fails: an automatic reset"
	echo "lua require('main').loop.ticks = 'x'"
	echo "wait 300"
	echo "lua print('safe mode', MINIDEXED_SAFE and 1 or 0)"
	echo "echo -- it fails again within 60 s: a reset in safe mode"
	echo "lua require('main').loop.ticks = 'x'"
	echo "wait 300"
	echo "lua print('safe mode', MINIDEXED_SAFE and 1 or 0)"
	echo "midi 90 3f 64"
	echo "midi 80 3f 00"
	echo "echo -- full reset (the watchdog off before it)"
	echo "watchdog off"
	echo "reset"
	echo "wait 100"
	echo "lua print('safe mode', MINIDEXED_SAFE and 1 or 0)"
	echo "echo -- the watchdog is on again after the reset"
	echo "lua while true do end"
	echo "wait 50"
	echo "midi 90 40 64"
	echo "midi 80 40 00"
	echo "echo -- full reset in safe mode, by SysEx"
	echo "midi f0 7d 4d 44 05 01 f7"
	echo "wait 100"
	echo "lua print('safe mode', MINIDEXED_SAFE and 1 or 0)"
	echo "midi 90 41 64"
	echo "midi 80 41 00"
	echo "quit 0"
} > "$OUT/watchdog.cmd"

# (on the card, for the console's 2048 bytes)
{
	echo "echo -- so is a loop in a module of the user's own"
	echo "lua require('ownloop')()"
	echo "wait 50"
	echo "echo -- a loop that catches the error is stopped at the hard stop"
	echo "lua while true do pcall(function() while true do end end) end"
	echo "wait 50"
	echo "echo -- a script that waits for a file is stopped at the hard stop, and unloaded"
	echo "lua require'scripts'.load('waits', require'datafile'.read('SD:/lua/waits.lua'))"
	echo "wait 50"
	echo "lua print('loaded', require'scripts'.is_loaded('waits'))"
} > "$OUT/loops.cmd"

STATUS=0
card
mcopy -o -i "$OUT/sd.img" "$OUT/loops.cmd" ::/test/loops.cmd
echo "return function() while true do end end" > "$OUT/ownloop.lua"
echo "require('hooks').on('tick', function() local f repeat f = io.open('SD:/no.txt') until f end)" > "$OUT/waits.lua"
mcopy -o -i "$OUT/sd.img" "$OUT/ownloop.lua" ::/lua/ownloop.lua
mcopy -o -i "$OUT/sd.img" "$OUT/waits.lua" ::/lua/waits.lua
LUA_ERRORS_OK=1 LUA_STOP_OK=1 "$TESTS/run-qemu.sh" -t 300 "$OUT/watchdog.cmd" || STATUS=1
{
	grep "^synth key\|^synth panic" "$OUT/watchdog.trace"
	tr -d '\r' < "$OUT/watchdog.log" |
		grep -a "lua: -- \|lua: lua: watchdog\|kernel: Full reset\|safe mode\|Safe mode\|late note ons\|Lua stopped\|main.tick() \|scripts: waits" |
		grep -v "lua: > " | sed 's/^[0-9:.]* //; s/busy for [0-9]* ms/busy for N ms/; s/stopped [1-9][0-9][0-9]* times/stopped N times/; s/stopped [2-9] times/stopped N times/' |
		grep -v "stopped N times"	# (after the hard stop: logged or not by where it landed)
} > "$OUT/watchdog"
expect watchdog "$OUT/watchdog" "watchdog: notes and log lines" || STATUS=1

card lua.watchdog_stop=0
echo "while true do end" > "$OUT/loops.lua"
mmd -D s -i "$OUT/sd.img" ::/lua/scripts 2>/dev/null
mcopy -o -i "$OUT/sd.img" "$OUT/loops.lua" ::/lua/scripts/loops.lua
printf 'lua print("STARTED", require("scripts").is_loaded("loops"))\nquit 0\n' > "$OUT/watchdog-start.cmd"
LUA_ERRORS_OK=1 LUA_STOP_OK=1 "$TESTS/run-qemu.sh" -t 60 "$OUT/watchdog-start.cmd" > /dev/null || STATUS=1
check "a loop as a script loads: stopped after 10 s" "$OUT/watchdog-start.log" "watchdog: Lua ran for over 10000 ms, stopped"
check "... and the start goes on" "$OUT/watchdog-start.log" "STARTED	false"
card
exit $STATUS
