#!/bin/bash
#
# Watchdog and full reset test (Step 8):
#   - Lua busy for 300 ms, a note arriving at 200 ms: C++ plays it (it took
#     over after LuaWatchdogTakeover, 100 ms);
#   - serial MIDI bytes in two chunks (running status) while C++ has taken
#     over: the C++ parser (CMIDIParser) plays them;
#   - a note on queued for Lua before the takeover is dropped when Lua
#     comes back (too late), its note off still plays;
#   - an endless loop is stopped after LuaWatchdogStop (1000 ms) and Lua
#     goes on;
#   - "reset": a new Lua state boots, the console goes on, notes play;
#   - the reset SysEx (F0 7D 4D 44 05 01 F7): the same in safe mode, without
#     startup.lua or the scripts (the settings are read).
# The synth note lines and the marked log lines are compared with
# tests/expected/watchdog.gz.
#
# Usage: tests/run-watchdog.sh   (after qemu/build.sh; FREEZE=1 to accept)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
. "$TESTS/expected.sh"

# a Lua chunk that keeps the main loop for MS ms, then runs CODE
busy() {
	echo "lua local N=require'native'; local ffi=require'ffi'; local t=N.md_clock_us(); $2; while N.md_clock_us()-t < $1*1000 do $3 end; $4"
}
{
	echo "trace synth on"
	echo "echo -- busy 300 ms; a note at 200 ms: C++ plays it"
	busy 300 "local on=ffi.new('uint8_t[3]',0x90,60,100); local sent=false" \
		"if not sent and N.md_clock_us()-t > 200000 then N.md_midi_inject('umidi1',on,3,0); sent=true end"
	echo "wait 50"
	echo "midi 80 3c 00"
	echo "echo -- busy 300 ms; serial bytes at 150 and 200 ms (90 3E | 64 3E 00): C++ parses and plays them"
	busy 300 "local a=ffi.new('uint8_t[2]',0x90,62); local b=ffi.new('uint8_t[3]',100,62,0); local n=0" \
		"if n==0 and N.md_clock_us()-t > 150000 then N.md_midi_inject_raw('ttyS1',a,2); n=1 elseif n==1 and N.md_clock_us()-t > 200000 then N.md_midi_inject_raw('ttyS1',b,3); n=2 end"
	echo "wait 50"
	echo "echo -- a note on queued at 0 ms is dropped; its note off still plays"
	busy 300 "local on=ffi.new('uint8_t[3]',0x90,62,100); local off=ffi.new('uint8_t[3]',0x80,62,0); N.md_midi_inject('umidi1',on,3,0)" \
		"" "N.md_midi_inject('umidi1',off,3,0)"
	echo "wait 50"
	echo "echo -- an endless loop is stopped"
	echo "lua while true do end"
	echo "wait 50"
	echo "midi 90 3d 64"
	echo "midi 80 3d 00"
	echo "echo -- full reset"
	echo "reset"
	echo "wait 100"
	echo "lua print('safe mode', require'native'.md_safe_mode())"
	echo "midi 90 40 64"
	echo "midi 80 40 00"
	echo "echo -- full reset in safe mode, by SysEx"
	echo "midi f0 7d 4d 44 05 01 f7"
	echo "wait 100"
	echo "lua print('safe mode', require'native'.md_safe_mode())"
	echo "midi 90 41 64"
	echo "midi 80 41 00"
	echo "quit 0"
} > "$OUT/watchdog.cmd"

STATUS=0
"$REPO/qemu/make-sd.sh" >/dev/null
LUA_ERRORS_OK=1 "$TESTS/run-qemu.sh" -t 60 "$OUT/watchdog.cmd" || STATUS=1
{
	grep "^synth key" "$OUT/watchdog.trace"
	tr -d '\r' < "$OUT/watchdog.log" |
		grep -a "lua: -- \|lua: lua: watchdog\|kernel: Full reset\|safe mode\|Safe mode\|C++ played" |
		grep -v "lua: > " | sed 's/^[0-9:.]* //; s/busy for [0-9]* ms/busy for N ms/'
} > "$OUT/watchdog"
expect watchdog "$OUT/watchdog" "watchdog: notes and log lines" || STATUS=1
exit $STATUS
