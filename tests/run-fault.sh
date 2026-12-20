#!/bin/bash
#
# Fault injection test (Step 8): breaks parts of the built-in Lua code at
# run time (console "lua" commands) and checks that the instrument goes on:
#   - a MIDI handler that fails on every note: they are reported and
#     dropped (C++ does not play them), and play again once it is fixed;
#   - a CC handler that fails: the error is reported, later notes play;
#   - a main-loop part (ui.tick) that fails on every pass: logged once,
#     then counted; MIDI and the console go on;
#   - a performance load that fails half way: reported once, not retried;
#   - a script that swallows every message: All Sound Off, Reset All
#     Controllers, All Notes Off and System Reset still work (C++ takes
#     them, then Lua), and the midi.panic hook sees them.
# The synth trace lines and the "faults" counts are compared with
# tests/expected/fault.gz; the number of "fault:" log lines must stay small
# (the repeats are counted, not logged).
#
# Usage: tests/run-fault.sh   (after qemu/build.sh; FREEZE=1 to accept)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
. "$TESTS/expected.sh"

notes() { printf "midi 90 3c 64\nmidi 80 3c 00\n"; }
{
	# one frame a second: in QEMU a frame's DMA copy is emulated on the
	# CPU and slows the main loop, which ui.tick's failures count
	echo "lua require('native').md_screen_rate(1, 4000)"
	echo "trace synth on"
	echo "echo -- working"
	notes
	echo "echo -- every note fails in Lua: reported and dropped"
	echo "lua _G.saved_button = require('ui').midi_button"
	echo "lua require('ui').midi_button = function() error('injected: note') end"
	notes
	notes
	echo "lua require('ui').midi_button = _G.saved_button"
	notes
	echo "echo -- the volume CC fails; notes still play in Lua"
	echo "lua require('midi').cc[7] = function() error('injected: cc') end"
	echo "midi b0 07 40"
	echo "midi b0 07 41"
	notes
	echo "echo -- ui.tick fails on every pass; MIDI and the console go on"
	echo "lua _G.saved_tick = require('ui').tick"
	echo "lua require('ui').tick = function() error('injected: tick') end"
	echo "wait 300"
	notes
	echo "lua require('ui').tick = _G.saved_tick"
	echo "echo -- a performance load fails half way: logged, not retried"
	echo "lua _G.saved_md_volume = require('synth').md_volume"
	echo "lua require('synth').md_volume = function() error('injected: load') end"
	echo "perf load 1"
	echo "wait 300"
	echo "lua require('synth').md_volume = _G.saved_md_volume"
	notes
	echo "echo -- a script swallows every message: panics still work"
	echo "lua require('hooks').on('midi.in', function() return true end, 'swallow')"
	echo "lua require('hooks').on('midi.panic', function(ch, cc) print('panic hook', ch, cc) end, 'seen')"
	notes
	echo "midi b0 78 00"
	echo "midi b1 79 00"
	echo "midi b0 7b 00"
	echo "midi ff"
	echo "lua require('hooks').off('midi.in', 'swallow')"
	echo "faults"
	echo "quit 0"
} > "$OUT/fault.cmd"

STATUS=0
"$REPO/qemu/make-sd.sh" >/dev/null
LUA_ERRORS_OK=1 "$TESTS/run-qemu.sh" -t 60 "$OUT/fault.cmd" || STATUS=1
{
	grep "^synth " "$OUT/fault.trace"
	grep -a "lua: panic hook" "$OUT/fault.log" | sed 's/^.*lua: //' | tr -d '\r'
	# ui.tick fails on every pass: how many depends on the timing
	grep -a "lua: faults" "$OUT/fault.log" | sed 's/^.*lua: //' | tr -d '\r' |
		sed 's/^faults: ui: [0-9]\{2,\}$/faults: ui: many/'
} > "$OUT/fault"
expect fault "$OUT/fault" "fault: synth lines and fault counts" || STATUS=1
n=$(grep -ac "lua: fault: " "$OUT/fault.log")
echo "fault: $n fault lines in the log"
if [ "$n" -gt 10 ]; then
	echo "fault: too many fault lines (repeats should be counted)" >&2
	STATUS=1
fi
exit $STATUS
