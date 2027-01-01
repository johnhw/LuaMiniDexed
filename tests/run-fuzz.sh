#!/bin/bash
# Suite: none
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
# Usage: tests/run-fuzz.sh [--host [--san|--coverage] [--cardfail "R W"] [--seeds K]] [api|ui|notes|all|A+B] [SECONDS [SEED [PER_TICK [FROM]]]]   (after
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
#   --coverage (after --host, not with --san): a measuring run, the JIT off and each Lua function
#        called noted (fuzzlib.coverage_start): tests/fuzz-coverage.py says what no fuzz reached, in
#        tests/hostkernel/out/fuzz-coverage.txt (all) or NAME/NAME.coverage.txt. Slower: not a test
#   --seeds K (after --host [--san] [--cardfail ...]): K seeds at once, SEED to SEED+K-1, each on a
#        card of its own (tests/hostkernel/out/NAME-sSEED/); with all, K of each of the four
#   A+B (fuzz, api, ui; not notes, whose model of the notes held others' notes upset): those at
#        once in one kernel, each with SECONDS and SEED, what each makes on purpose left out of the
#        others' faults (fuzzlib.meant): how they meet is fuzzed. Its log: NAME-NAME.log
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
COVERAGE=
[ -n "$HOST" ] && [ -z "$SAN" ] && [ "$1" = --coverage ] && { COVERAGE=1; shift; }
if [ -n "$HOST" ] && [ "$1" = --cardfail ]; then
	export HOST_CARD_FAIL="$2"
	shift 2
fi
SEEDS=1
[ -n "$HOST" ] && [ "$1" = --seeds ] && { SEEDS=$2; shift 2; }

# What is left after the options and the name. (One out of its place, or a word that is no fuzz's, was taken for SECONDS,
# and some fuzz ran)
arguments() {
	[ $# -le 4 ] && [[ $SEEDS =~ ^[1-9][0-9]*$ && ${1:-60} =~ ^[1-9][0-9]*$ && ${2:-1} =~ ^([0-9]+|random)$ && ${3:-nil} =~ ^([1-9][0-9]*|nil)$ && ${4:-nil} =~ ^([0-9]+|nil)$ ]] && return
	sed -n '/^# Usage/,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0"
	echo "run-fuzz.sh: what is \"$*\"? (above: what it takes, and in which order)" >&2
	exit 2
}

H=$(cd "$(dirname "$0")" && pwd)/hostkernel
if [ -n "$HOST" ] && { [ "$1" = all ] || [ "$SEEDS" != 1 ]; }; then
	WHAT=$1
	[ "$WHAT" = all ] && WHAT="fuzz api ui notes"
	shift
	arguments "$@"
	SEED=${2:-1}
	[ "$SEED" = random ] && SEED=$RANDOM
	echo "run-fuzz.sh: $WHAT at once in the host kernel${SAN:+ with the sanitizers}, ${1:-60} s each, seed $SEED${HOST_CARD_FAIL:+, the card failing ($HOST_CARD_FAIL)}$([ "$SEEDS" -gt 1 ] && echo " to $((SEED + SEEDS - 1))")"
	mkdir -p "$H/out"
	declare -A PIDS OUTS
	for f in $WHAT; do
		for ((k = 0; k < SEEDS; k++)); do
			s=$((SEED + k)) run="$f $s"
			OUTS[$run]=$H/out/fuzz-$f.txt
			[ "$SEEDS" -gt 1 ] && OUTS[$run]=$H/out/fuzz-$f-s$s.txt
			# (FUZZ_TAG: a card and a log of its own, beside the other seeds')
			FUZZ_TAG=$([ "$SEEDS" -gt 1 ] && echo "s$s") "$0" --host ${SAN:+--san} ${COVERAGE:+--coverage} "$f" "${1:-60}" "$s" ${3:+"$3"} ${4:+"$4"} > "${OUTS[$run]}" 2>&1 &
			PIDS[$run]=$!
		done
	done
	STATUS=0
	for f in $WHAT; do
		for ((k = 0; k < SEEDS; k++)); do
			s=$((SEED + k)) run="$f $s"
			NAMED=$f
			[ "$SEEDS" -gt 1 ] && NAMED="$f, seed $s"
			if wait "${PIDS[$run]}"; then echo "$NAMED: passed"
			else
				echo "$NAMED: FAILED"; sed 's/^/  /' "${OUTS[$run]}"; STATUS=1
				echo "run-fuzz.sh: again, alone: tests/run-fuzz.sh --host ${SAN:+--san }${HOST_CARD_FAIL:+--cardfail \"$HOST_CARD_FAIL\" }$f ${1:-60} $s"
			fi
		done
	done
	if [ -n "$COVERAGE" ]; then		# (what all of them reached)
		"$(dirname "$0")/fuzz-coverage.py" "${OUTS[@]}" > "$H/out/fuzz-coverage.txt"
		head -1 "$H/out/fuzz-coverage.txt"
		echo "run-fuzz.sh: each file's share, and what no fuzz reached: $H/out/fuzz-coverage.txt"
	fi
	exit $STATUS
fi
NAMES=()
case $1 in
	*+*)
		for f in ${1//+/ }; do
			case $f in
				api|ui) NAMES+=("fuzz$f") ;;
				fuzz) NAMES+=(fuzz) ;;
				*) echo "run-fuzz.sh: $f cannot run beside another (fuzz, api, ui can)" >&2; exit 2 ;;
			esac
		done
		shift ;;
	api|ui|notes) NAMES=("fuzz$1"); shift ;;
	fuzz) NAMES=(fuzz); shift ;;
	*) NAMES=(fuzz) ;;
esac
arguments "$@"
NAME=$(IFS=-; echo "${NAMES[*]}")
if [ -n "$HOST" ]; then
	export QOUT=$H/out/$NAME${FUZZ_TAG:+-$FUZZ_TAG} RUNNER=$H/run.sh HOSTCHECK=${SAN:+san}
	mkdir -p "$QOUT"
	# (one build at a time: all's four, or a suite's, in this clone)
	flock "$H/out/build.lock" make -s -C "$H/../../src" -f ../tests/hostkernel/Makefile -j"${JOBS:-$(nproc)}" ${SAN:+SAN=1} > "$QOUT/build.log" 2>&1 ||
		{ grep -E "error|undefined" "$QOUT/build.log" | head >&2; echo "run-fuzz.sh: the host kernel does not build: $QOUT/build.log" >&2; exit 1; }
	"$H/../../qemu/make-sd.sh" >/dev/null || { echo "run-fuzz.sh: qemu/make-sd.sh failed" >&2; exit 1; }
fi
. "$(dirname "$0")/lib.sh"
[ -n "$HOST" ] || kernel_fresh
SECONDS_=${1:-60}
SEED=${2:-1}
[ "$SEED" = random ] && SEED=$RANDOM && echo "run-fuzz.sh: seed $SEED"
PER=${3:-nil}
FROM=${4:-nil}

FILES=()
for N in "${NAMES[@]}"; do FILES+=("$TESTS/$N.lua"); done
mcopy -o -i "$OUT/sd.img" "${FILES[@]}" "$TESTS/fuzzlib.lua" ::/lua/tests/ || exit 1
# (the report takes seconds in one go, as a test does: the watchdog off)
{
	[ -n "$COVERAGE" ] && echo 'lua require("tests.fuzzlib").coverage_start()'
	for N in "${NAMES[@]}"; do echo "lua require(\"tests.$N\").start($SECONDS_, $SEED, $PER, $FROM)"; done
	echo "wait $((SECONDS_ * 1000 + 2000))"
	echo "watchdog off"
	[ -n "$COVERAGE" ] && echo 'lua require("tests.fuzzlib").coverage_report()'	# (before the reports: not theirs)
	for N in "${NAMES[@]}"; do
		echo "lua require(\"tests.$N\").report()"
		echo "lua for _, e in ipairs(require(\"tests.$N\").Expected or {}) do print(\"expected: \" .. e) end"
	done
	printf 'watchdog on\nwait 1500\nsched\nstats\nfaults\nquit 0\n'
} > "$OUT/$NAME.cmd"
# (the time limit: QEMU takes up to six times the fuzz's; the host kernel a fifth or less, and has no
# Lua watchdog to stop a command that never ends: this is what does)
LIMIT=$((SECONDS_ * 6 + 120))
# (the host's own clock runs faster than this computer's, four times or more alone; twelve sanitized at once, beside
# other work, ran slower than half: so its limit is twice the fuzz's seconds, which only a hang outlasts: three in one kernel, for 1200 s
# beside a loaded computer's other work, had come to 1081 when 1500 of the processor's were gone)
[ -n "$HOST" ] && LIMIT=$((SECONDS_ * 2 + 300))
LUA_ERRORS_OK=1 "$TESTS/run-qemu.sh" -t $LIMIT "$OUT/$NAME.cmd" >/dev/null
STATUS=$?
LOG=$OUT/$NAME.log
grep -a "lua: \(${NAME//-/\\|}\): \|lua: faults:\|watchdog: Lua ran\|fault: " "$LOG" | sed 's/^.*lua: //' | tr -d '\r'
# Lua's own errors (a command's error is logged as "NAME: MESSAGE"), less
# those the fuzz makes on purpose: its M.Expected, which it says after its report
grep -a "lua: expected: " "$LOG" | sed 's/^.*lua: expected: //' | tr -d '\r' > "$OUT/$NAME.expected"
echo "(none)" >> "$OUT/$NAME.expected"	# (grep -v -f of an empty file drops every line)
ERRS=$(grep -a "attempt to \|bad argument\|stack overflow\|table index is\|got no value\|expected, got" "$LOG" |
	grep -avF -f "$OUT/$NAME.expected" |
	sed 's/^.*lua: //' | tr -d '\r' | sort | uniq -c | sort -rn)
grep -a "lua: fuzz: not on purpose: " "$LOG" | sed 's/^.*lua: //' | tr -d '\r' | head -20
[ -n "$ERRS" ] && { echo "Lua errors logged:"; echo "$ERRS" | head -40; STATUS=1; }
for N in "${NAMES[@]}"; do
	grep -aq "lua: $N: verdict PASS" "$LOG" || STATUS=1
	# (on the host, whose clock is its own, a task of 5 ms ticks has all its ticks: fewer, and it was held up)
	if [ -n "$HOST" ] && [ "$N" != fuzznotes ]; then
		TICKS=$(grep -a "lua: $N: [0-9]* ticks" "$LOG" | sed 's/^.*lua: [a-z]*: \([0-9]*\) ticks.*$/\1/' | head -1)
		[ "${TICKS:-0}" -ge $((SECONDS_ * 200 * 9 / 10)) ] || { echo "$N: ${TICKS:-no} ticks, of $((SECONDS_ * 200)): held up"; STATUS=1; }
	fi
done
if [ -n "$SAN" ] && grep -aq "runtime error: " "$LOG"; then
	echo "(UBSan's stack: UBSAN_OPTIONS=print_stacktrace=1 tests/run-fuzz.sh --host --san ..., which may abort in LuaJIT's machine code)"
fi
if [ -n "$SAN" ]; then			# (what the sanitizers say, each place once)
	MEM=$(grep -aE -A6 "runtime error: |ERROR: AddressSanitizer" "$LOG" | sed -E 's/^==[0-9]+== ?//; s/0x[0-9A-F]+: //')
	[ -n "$MEM" ] && { echo "The sanitizers:"; echo "$MEM" | head -40; STATUS=1; }
fi
grep -aq "^reboot" "$LOG" && { echo "the kernel rebooted"; STATUS=1; }
if [ -n "$COVERAGE" ]; then
	grep -a "lua: coverage: " "$LOG" | sed 's/^.*lua: //' | tr -d '\r'
	"$(dirname "$0")/fuzz-coverage.py" "$LOG" > "$OUT/$NAME.coverage.txt"
fi
grep -aq "watchdog: Lua ran" "$LOG" && STATUS=1		# (Lua stopped: a pass over a second)
exit $STATUS
