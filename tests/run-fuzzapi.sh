#!/bin/bash
#
# Fuzz the interfaces in QEMU (tests/fuzzapi.lua): console commands with
# odd arguments, settings given every kind of value, target names, OSC
# packets, damaged voices and JSON files, the HDMI screen's calls, from a
# timed task; then its
# report. Like tests/run-fuzz.sh, not part of tests/run-all.sh: random and
# slow. The card may be changed: run qemu/make-sd.sh after it.
#
# Usage: tests/run-fuzzapi.sh [SECONDS [SEED [PER_TICK]]]   (after
#        qemu/build.sh and qemu/make-sd.sh; default 60 s, seed 1, 2 a tick)
#   The log: qemu/out/fuzzapi.log. Exit status 0 if the run ended, nothing
#   threw, no error was caught or logged by a command, no note was left
#   down and no Lua watchdog fired.
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
SECONDS_=${1:-60}
SEED=${2:-1}
PER=${3:-2}

export MTOOLS_SKIP_CHECK=1
mcopy -o -i "$OUT/sd.img" "$TESTS/fuzzapi.lua" ::/lua/tests/fuzzapi.lua || exit 1
cat > "$OUT/fuzzapi.cmd" <<EOC
lua require("tests.fuzzapi").start($SECONDS_, $SEED, $PER)
wait $((SECONDS_ * 1000 + 2000))
lua require("tests.fuzzapi").report()
stats
faults
quit 0
EOC
LUA_ERRORS_OK=1 "$TESTS/run-qemu.sh" -t $((SECONDS_ * 6 + 120)) "$OUT/fuzzapi.cmd" >/dev/null
STATUS=$?
LOG=$OUT/fuzzapi.log
grep -a "lua: fuzzapi: \|lua: faults:\|watchdog\|fault: " "$LOG" | grep -v "watchdog on|off" | sed 's/^.*lua: //' | tr -d '\r'
# a command's own error is logged as "NAME: MESSAGE": Lua's errors in one
# (not "value:1:": set's own error for a value that is not Lua, as typed)
ERRS=$(grep -a "attempt to \|bad argument\|stack overflow\|table index is\|got no value\|expected, got" "$LOG" |
	grep -av "value:1:" |
	sed 's/^.*lua: //' | tr -d '\r' | sort | uniq -c | sort -rn)
[ -n "$ERRS" ] && { echo "Lua errors logged:"; echo "$ERRS" | head -40; STATUS=1; }
grep -aq "fuzzapi: throws: 0" "$LOG" || STATUS=1
grep -aq "fuzzapi: errors caught: 0 " "$LOG" || STATUS=1
grep -aq "fuzzapi: notes down after panic: 0" "$LOG" || STATUS=1
grep -aq "fuzzapi: screen cells wrong: [1-9]" "$LOG" && STATUS=1
grep -aq "task done" "$LOG" || STATUS=1
grep -aqi "watchdog fired" "$LOG" && STATUS=1
exit $STATUS
