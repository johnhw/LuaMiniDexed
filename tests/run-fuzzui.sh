#!/bin/bash
#
# Fuzz the HDMI screen's UI in QEMU (tests/fuzzui.lua): a PC keyboard's
# reports at random, MIDI notes, and the layout, theme, frame rate and
# margins changed under it, from a timed task; then its report and the
# trap checks. Like tests/run-fuzz.sh, not part of tests/run-all.sh: random
# and slow. The card may be changed: run qemu/make-sd.sh after it.
#
# Usage: tests/run-fuzzui.sh [SECONDS [SEED [PER_TICK]]]   (after
#        qemu/build.sh and qemu/make-sd.sh; default 60 s, seed 1, 3 a tick)
#   The log: qemu/out/fuzzui.log. Exit status 0 if the run ended, nothing
#   threw, no error was caught, the keys were not trapped, no note was left
#   down and no Lua watchdog fired.
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
SECONDS_=${1:-60}
SEED=${2:-1}
PER=${3:-3}

export MTOOLS_SKIP_CHECK=1
mcopy -o -i "$OUT/sd.img" "$TESTS/fuzzui.lua" ::/lua/tests/fuzzui.lua || exit 1
cat > "$OUT/fuzzui.cmd" <<EOC
lua require("tests.fuzzui").start($SECONDS_, $SEED, $PER)
wait $((SECONDS_ * 1000 + 2000))
lua require("tests.fuzzui").report()
wait 1500
sched
stats
faults
quit 0
EOC
LUA_ERRORS_OK=1 "$TESTS/run-qemu.sh" -t $((SECONDS_ * 6 + 120)) "$OUT/fuzzui.cmd" >/dev/null
STATUS=$?
LOG=$OUT/fuzzui.log
grep -a "lua: fuzzui: \|lua: faults:\|watchdog\|fault: " "$LOG" | grep -v "watchdog on|off" | sed 's/^.*lua: //' | tr -d '\r'
# (the hostile panel's errors are what should happen: the canary checks the rest)
ERRS=$(grep -a "attempt to \|bad argument\|stack overflow\|table index is\|got no value\|expected, got" "$LOG" |
	grep -av "fault: panels hostile " |
	sed 's/^.*lua: //' | tr -d '\r' | sort | uniq -c | sort -rn)
[ -n "$ERRS" ] && { echo "Lua errors logged:"; echo "$ERRS" | head -40; STATUS=1; }
grep -aq "fuzzui: thrown: 0" "$LOG" || STATUS=1
grep -aq "fuzzui: errors caught: 0 " "$LOG" || STATUS=1
grep -aq "fuzzui: console focused after Esc, F12: false; pckeyboard.focus nil" "$LOG" || STATUS=1
grep -aq "fuzzui: a note key plays after: true" "$LOG" || STATUS=1
grep -aq "updates thrown: 0; canary updated: true" "$LOG" || STATUS=1
grep -aq "fuzzui: notes down after panic: 0" "$LOG" || STATUS=1
grep -aq "task done" "$LOG" || STATUS=1
grep -aqi "watchdog fired" "$LOG" && STATUS=1
exit $STATUS
