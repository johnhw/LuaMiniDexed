#!/bin/bash
#
# Fuzz in QEMU (tests/fuzz.lua): random menu keys, MIDI and actions for
# SECONDS from a timed task, then its report: errors caught, problems,
# notes left down after a panic, the Lua memory. Not part of
# tests/run-all.sh (it is random, and slow): run it after a change to the
# menus, MIDI or actions. The card's performances may be saved over or
# deleted: run qemu/make-sd.sh after it.
#
# Usage: tests/run-fuzz.sh [SECONDS [SEED [PER_TICK]]]   (after qemu/build.sh
#        and qemu/make-sd.sh; default 60 s, seed 1, 3 a tick)
#   The log: qemu/out/fuzz.log. Exit status 0 if the run ended and no
#   error was caught, no note was left down and no Lua watchdog fired.
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
SECONDS_=${1:-60}
SEED=${2:-1}
PER=${3:-3}

export MTOOLS_SKIP_CHECK=1
mcopy -o -i "$OUT/sd.img" "$TESTS/fuzz.lua" ::/lua/tests/fuzz.lua || exit 1
cat > "$OUT/fuzz.cmd" <<EOF
lua require("tests.fuzz").start($SECONDS_, $SEED, $PER)
wait $((SECONDS_ * 1000 + 2000))
lua require("tests.fuzz").report()
stats
faults
quit 0
EOF
LUA_ERRORS_OK=1 "$TESTS/run-qemu.sh" -t $((SECONDS_ * 6 + 120)) "$OUT/fuzz.cmd" >/dev/null
STATUS=$?
grep -a "lua: fuzz: \|lua: events:\|lua: faults:\|watchdog\|fault: " "$OUT/fuzz.log" |
	sed 's/^.*lua: //' | tr -d '\r'
grep -aq "fuzz: errors caught: 0 " "$OUT/fuzz.log" || STATUS=1
grep -aq "fuzz: notes down after panic: 0" "$OUT/fuzz.log" || STATUS=1
grep -aq "task done" "$OUT/fuzz.log" || STATUS=1
grep -aqi "watchdog fired" "$OUT/fuzz.log" && STATUS=1
exit $STATUS
