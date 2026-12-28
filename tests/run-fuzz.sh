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
# Usage: tests/run-fuzz.sh [--host [--san] [--cardfail "R W"]] [api|ui|notes|all] [SECONDS [SEED [PER_TICK [FROM]]]]   (after
#        qemu/build.sh and qemu/make-sd.sh; default 60 s, seed 1, the
#        fuzz's own number a tick; notes: the most steps an episode). SEED "random": one
#        drawn, and said. A seed plays the same steps again (fuzzlib.lua). FROM: a step
#        from which each is logged before it is played (to find what a crash followed; not notes)
#   --host: in the host kernel (tests/hostkernel), which this makes, with a card of its own made
#        each time: some 15 to 40 times as fast as QEMU (its clock is its own: SECONDS are
#        the kernel's, and pass in a few seconds of this computer's a minute). --san: its
#        build with the sanitizers, about half as fast, and what they say fails the run.
#        What the host cannot show (interrupts, two cores, Circle's drivers) QEMU's run must.
#        all: the four at once, each with the same SECONDS and SEED (the tranches: medium and full)
#        --cardfail "R W" (after --host [--san]): the card fails one read in R and one write in W, after
#        the boot (tests/hostkernel/host.cpp): what comes after a failure is fuzzed. Its errors may be
#        said in the log, and must be no more than that
#   The log: qemu/out/NAME.log (fuzz, fuzzapi, fuzzui, fuzznotes; --host:
#   tests/hostkernel/out/NAME/). Exit status 0 if
#   the fuzz's report says "verdict PASS" (its own checks: the task ended,
#   nothing thrown, no error caught, no note left down, ...), no Lua error
#   was logged that the fuzz does not make on purpose, and no Lua watchdog
#   fired.
#
HOST= SAN=
[ "$1" = --host ] && { HOST=1; shift; }
[ -n "$HOST" ] && [ "$1" = --san ] && { SAN=1; shift; }
if [ -n "$HOST" ] && [ "$1" = --cardfail ]; then
	export HOST_CARD_FAIL="$2"
	shift 2
fi
H=$(cd "$(dirname "$0")" && pwd)/hostkernel
if [ -n "$HOST" ] && [ "$1" = all ]; then
	shift
	SEED=${2:-1}
	[ "$SEED" = random ] && SEED=$RANDOM
	echo "run-fuzz.sh: the four at once in the host kernel${SAN:+ with the sanitizers}, ${1:-60} s each, seed $SEED"
	mkdir -p "$H/out"
	declare -A PIDS
	for f in fuzz api ui notes; do
		"$0" --host ${SAN:+--san} "$f" "${1:-60}" "$SEED" ${3:+"$3"} ${4:+"$4"} > "$H/out/fuzz-$f.txt" 2>&1 &
		PIDS[$f]=$!
	done
	STATUS=0
	for f in fuzz api ui notes; do
		if wait "${PIDS[$f]}"; then echo "$f: passed"; else echo "$f: FAILED"; sed 's/^/  /' "$H/out/fuzz-$f.txt"; STATUS=1; fi
	done
	[ $STATUS = 0 ] || echo "run-fuzz.sh: again, alone: tests/run-fuzz.sh --host ${SAN:+--san }NAME ${1:-60} $SEED"
	exit $STATUS
fi
case $1 in
	api|ui|notes) NAME=fuzz$1; shift ;;
	fuzz) NAME=fuzz; shift ;;
	*) NAME=fuzz ;;
esac
if [ -n "$HOST" ]; then
	export QOUT=$H/out/$NAME RUNNER=$H/run.sh HOSTCHECK=${SAN:+san}
	mkdir -p "$QOUT"
	# (one build at a time: all's four, or a suite's, in this clone)
	flock "$H/out/build.lock" make -s -C "$H/../../src" -f ../tests/hostkernel/Makefile -j"$(nproc)" ${SAN:+SAN=1} > "$QOUT/build.log" 2>&1 ||
		{ grep -E "error|undefined" "$QOUT/build.log" | head >&2; echo "run-fuzz.sh: the host kernel does not build: $QOUT/build.log" >&2; exit 1; }
	"$H/../../qemu/make-sd.sh" >/dev/null || { echo "run-fuzz.sh: qemu/make-sd.sh failed" >&2; exit 1; }
fi
. "$(dirname "$0")/lib.sh"
SECONDS_=${1:-60}
SEED=${2:-1}
[ "$SEED" = random ] && SEED=$RANDOM && echo "run-fuzz.sh: seed $SEED"
PER=${3:-nil}
FROM=${4:-nil}

mcopy -o -i "$OUT/sd.img" "$TESTS/$NAME.lua" "$TESTS/fuzzlib.lua" ::/lua/tests/ || exit 1
# (the report takes seconds in one go, as a test does: the watchdog off)
cat > "$OUT/$NAME.cmd" <<EOF
lua require("tests.$NAME").start($SECONDS_, $SEED, $PER, $FROM)
wait $((SECONDS_ * 1000 + 2000))
watchdog off
lua require("tests.$NAME").report()
lua for _, e in ipairs(require("tests.$NAME").Expected or {}) do print("expected: " .. e) end
watchdog on
wait 1500
sched
stats
faults
quit 0
EOF
# (the time limit: QEMU takes up to six times the fuzz's; the host kernel a fifth or less, and has no
# Lua watchdog to stop a command that never ends: this is what does)
LIMIT=$((SECONDS_ * 6 + 120))
[ -n "$HOST" ] && LIMIT=$((SECONDS_ / 2 + 300))
LUA_ERRORS_OK=1 "$TESTS/run-qemu.sh" -t $LIMIT "$OUT/$NAME.cmd" >/dev/null
STATUS=$?
LOG=$OUT/$NAME.log
grep -a "lua: $NAME: \|lua: faults:\|watchdog: Lua ran\|fault: " "$LOG" | sed 's/^.*lua: //' | tr -d '\r'
# Lua's own errors (a command's error is logged as "NAME: MESSAGE"), less
# those the fuzz makes on purpose: its M.Expected, which it says after its report
grep -a "lua: expected: " "$LOG" | sed 's/^.*lua: expected: //' | tr -d '\r' > "$OUT/$NAME.expected"
echo "(none)" >> "$OUT/$NAME.expected"	# (grep -v -f of an empty file drops every line)
ERRS=$(grep -a "attempt to \|bad argument\|stack overflow\|table index is\|got no value\|expected, got" "$LOG" |
	grep -avF -f "$OUT/$NAME.expected" |
	sed 's/^.*lua: //' | tr -d '\r' | sort | uniq -c | sort -rn)
[ -n "$ERRS" ] && { echo "Lua errors logged:"; echo "$ERRS" | head -40; STATUS=1; }
grep -aq "lua: $NAME: verdict PASS" "$LOG" || STATUS=1
# (on the host, whose clock is its own, a task of 5 ms ticks has all its ticks: fewer, and it was held up)
if [ -n "$HOST" ] && [ "$NAME" != fuzznotes ]; then
	TICKS=$(grep -a "lua: $NAME: [0-9]* ticks" "$LOG" | sed 's/^.*lua: [a-z]*: \([0-9]*\) ticks.*$/\1/' | head -1)
	[ "${TICKS:-0}" -ge $((SECONDS_ * 200 * 9 / 10)) ] || { echo "$NAME: ${TICKS:-no} ticks, of $((SECONDS_ * 200)): held up"; STATUS=1; }
fi
if [ -n "$SAN" ] && grep -aq "runtime error: " "$LOG"; then
	echo "(UBSan's stack: UBSAN_OPTIONS=print_stacktrace=1 tests/run-fuzz.sh --host --san ..., which may abort in LuaJIT's machine code)"
fi
if [ -n "$SAN" ]; then			# (what the sanitizers say, each place once)
	MEM=$(grep -aE -A6 "runtime error: |ERROR: AddressSanitizer" "$LOG" | sed -E 's/^==[0-9]+== ?//; s/0x[0-9A-F]+: //')
	[ -n "$MEM" ] && { echo "The sanitizers:"; echo "$MEM" | head -40; STATUS=1; }
fi
grep -aq "^reboot" "$LOG" && { echo "the kernel rebooted"; STATUS=1; }
grep -aq "watchdog: Lua ran" "$LOG" && STATUS=1		# (Lua stopped: a pass over a second)
exit $STATUS
