#!/bin/bash
#
# The HDMI screen when Lua fails (notes/hdmi.md §3.6, stage 6), with the
# main loop running (tests/lua/screenrobust.lua tests the rest):
#   - a script leaves a layout, changed colours and a frame rate; a full
#     reset ("reset"): the setting's layout, the palette's own colours and
#     the setting's rate again, before the new Lua state draws;
#   - the same when Lua stops (main.tick fails: an automatic reset), and
#     after the reset SysEx in safe mode;
#   - a script printing without end (stopped by the Lua watchdog): the
#     screen goes on drawing;
#   - a task printing 40 lines a tick to the log and a pane for 2 s: notes
#     still play, other tasks run, frames are drawn.
# The "screenfault:" lines (tests/screenfault.lua) and the synth note lines
# are compared with tests/expected/screenfault.gz.
#
# Usage: tests/run-screenfault.sh   (after qemu/build.sh; FREEZE=1 to accept)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
. "$TESTS/expected.sh"

F="lua require('tests.screenfault')"
{
	echo "trace synth on"
	echo "$F.check('at the start')"
	echo "$F.mess()"
	echo "$F.check('a script made its own')"
	echo "$F.mess()"
	echo "reset"
	echo "wait 300"
	echo "$F.check('after a reset')"
	echo "$F.mess()"
	echo "lua require('main').loop.ticks = 'x'"
	echo "wait 500"
	echo "$F.check('after Lua stopped')"
	echo "$F.mess()"
	echo "midi f0 7d 4d 44 05 01 f7"
	echo "wait 500"
	# (safe mode loads no modules from the card: the helper is run as a file)
	echo "lua loadstring(require('datafile').read('SD:/lua/tests/screenfault.lua'))().check('after a reset in safe mode')"
	echo "reset"
	echo "wait 300"
	echo "$F.mark()"
	echo "lua while true do print('endless') end"
	echo "wait 500"
	echo "$F.moved('after an endless print')"
	echo "midi 90 3c 64"
	echo "midi 80 3c 00"
	echo "$F.mess()"
	echo "$F.flood(2000, 40)"
	echo "wait 500"
	echo "midi 90 3e 64"
	echo "wait 100"
	echo "midi 80 3e 00"
	echo "wait 2000"
	echo "$F.flooded()"
	echo "reset"
	echo "wait 300"
	echo "$F.check('at the end')"
	echo "quit 0"
} > "$OUT/screenfault.cmd"

STATUS=0
export MTOOLS_SKIP_CHECK=1
"$REPO/qemu/make-sd.sh" >/dev/null
mcopy -o -i "$OUT/sd.img" "$TESTS/screenfault.lua" ::/lua/tests/screenfault.lua || exit 1
LUA_ERRORS_OK=1 LUA_STOP_OK=1 "$TESTS/run-qemu.sh" -t 120 "$OUT/screenfault.cmd" >/dev/null || STATUS=1
{
	grep "^synth key" "$OUT/screenfault.trace"
	tr -d '\r' < "$OUT/screenfault.log" | grep -a "lua: screenfault: \|kernel: Full reset\|Lua stopped\|lua: lua: watchdog" |
		grep -av "lua: > \|not compared" | sed 's/^[0-9:.]* //'
} > "$OUT/screenfault"
grep -a "not compared" "$OUT/screenfault.log" | sed 's/^.*lua: //' | tr -d '\r'
expect screenfault "$OUT/screenfault" "screenfault: screen lines and notes" || STATUS=1
exit $STATUS
