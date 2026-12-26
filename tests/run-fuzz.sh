#!/bin/bash
#
# Fuzz in QEMU, from a timed task, then the fuzz's report. Not part of
# tests/run-all.sh (random, and slow): run one after a change to what it
# covers. The card may be changed (performances saved over or deleted):
# run qemu/make-sd.sh after it.
#
#   (none)  tests/fuzz.lua: random menu keys, MIDI and actions
#   api     tests/fuzzapi.lua: console commands with odd arguments,
#           settings given every kind of value, target names, OSC packets,
#           damaged voices and JSON files, the HDMI screen's calls, SysEx
#   ui      tests/fuzzui.lua: the HDMI screen's UI: a PC keyboard's reports
#           at random, MIDI notes, the layout, theme, frame rate and
#           margins changed under it
#
#   notes   tests/fuzznotes.lua: notes with everything changed under them, all let go in the
#           end without a panic: none may hang (one that does is made short, and printed)
#
# Usage: tests/run-fuzz.sh [api|ui|notes] [SECONDS [SEED [PER_TICK]]]   (after
#        qemu/build.sh and qemu/make-sd.sh; default 60 s, seed 1, the
#        fuzz's own number a tick; notes: the most steps an episode)
#   The log: qemu/out/NAME.log (fuzz, fuzzapi, fuzzui, fuzznotes). Exit status 0 if
#   the fuzz's report says "verdict PASS" (its own checks: the task ended,
#   nothing thrown, no error caught, no note left down, ...), no Lua error
#   was logged that the fuzz does not make on purpose, and no Lua watchdog
#   fired.
#
. "$(dirname "$0")/lib.sh"
case $1 in
	api|ui|notes) NAME=fuzz$1; shift ;;
	*) NAME=fuzz ;;
esac
SECONDS_=${1:-60}
SEED=${2:-1}
PER=${3:-nil}

mcopy -o -i "$OUT/sd.img" "$TESTS/$NAME.lua" ::/lua/tests/$NAME.lua || exit 1
# (the report takes seconds in one go, as a test does: the watchdog off)
cat > "$OUT/$NAME.cmd" <<EOF
lua require("tests.$NAME").start($SECONDS_, $SEED, $PER)
wait $((SECONDS_ * 1000 + 2000))
watchdog off
lua require("tests.$NAME").report()
watchdog on
wait 1500
sched
stats
faults
quit 0
EOF
LUA_ERRORS_OK=1 "$TESTS/run-qemu.sh" -t $((SECONDS_ * 6 + 120)) "$OUT/$NAME.cmd" >/dev/null
STATUS=$?
LOG=$OUT/$NAME.log
grep -a "lua: $NAME: \|lua: faults:\|watchdog: Lua ran\|fault: " "$LOG" | sed 's/^.*lua: //' | tr -d '\r'
# Lua's own errors (a command's error is logged as "NAME: MESSAGE"), less
# those made on purpose: set's for a value that is not Lua, as typed
# ("value:1:"), and the hostile panel's
ERRS=$(grep -a "attempt to \|bad argument\|stack overflow\|table index is\|got no value\|expected, got" "$LOG" |
	grep -av "value:1:\|panels hostile " |
	sed 's/^.*lua: //' | tr -d '\r' | sort | uniq -c | sort -rn)
[ -n "$ERRS" ] && { echo "Lua errors logged:"; echo "$ERRS" | head -40; STATUS=1; }
grep -aq "lua: $NAME: verdict PASS" "$LOG" || STATUS=1
grep -aq "watchdog: Lua ran" "$LOG" && STATUS=1		# (Lua stopped: a pass over a second)
exit $STATUS
