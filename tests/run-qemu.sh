#!/bin/bash
# Suite: none
#
# Run a console command file in QEMU and collect its trace lines.
#
# The command file (see src/lua/console.lua) is sent to the serial console.
# It should end with "quit". The "trace: ..." lines of the log, without
# timestamps, are written to qemu/out/NAME.trace, and compared with EXPECTED
# if given. The full log is in qemu/out/NAME.log.
#
# Usage: tests/run-qemu.sh [-t SECS] CMDFILE [EXPECTED]
#   -t SECS   time limit (default 60)
#   RUN_OPTS  (environment) more options for qemu/run.sh, e.g. "-a trace=64"
#             (word-split; an option's value cannot contain spaces)
#   RUNNER    (environment) what runs the file: default qemu/run.sh;
#             tests/hw/run.sh runs it on real hardware, tests/hostkernel/run.sh
#             on this computer
#   QOUT      (environment) the folder for the card and the output (default
#             qemu/out)
#   LUA_ERRORS_OK  (environment) if set, Lua errors in the log do not fail
#             the run (for tests that cause them on purpose)
#   LUA_STOP_OK  (environment) if set, "Lua stopped" (the watchdog, or a
#             fault, stopping Lua) in the log does not fail the run
#
# Exit status: 0 if the run reached "quit" (and the trace matches EXPECTED),
# 1 otherwise. Run qemu/build.sh and qemu/make-sd.sh first.
#
set -e

REPO=$(cd "$(dirname "$0")/.." && pwd)
TIMEOUT=60

while getopts "t:" opt; do
	case $opt in
	t) TIMEOUT=$OPTARG ;;
	*) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0" >&2; exit 1 ;;
	esac
done
shift $((OPTIND-1))

CMDFILE=$1
EXPECTED=$2
[ -f "$CMDFILE" ] || { sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0" >&2; exit 1; }

NAME=$(basename "$CMDFILE" .cmd)
OUT=${QOUT:-$REPO/qemu/out}
LOG=$OUT/$NAME.log
TRACE=$OUT/$NAME.trace
mkdir -p "$OUT"

# QEMU sends the file at once: past Circle's serial buffer (2048 bytes) the
# console loses what it has not read yet
if [ "$(wc -c < "$CMDFILE")" -gt 2000 ]; then
	echo "$NAME: $CMDFILE is over 2000 bytes: the console may lose its end" >&2
fi

# Over telnet (tests/hw/run.sh with MINIDEXED_SERIAL=tcp:...) the console
# comes up after the boot's first lines and goes before the exit line: its
# echo of a command shows the start, its echo of quit the end
STARTED="logger: Circle .* started"
EXITED="luaapi: Exit \\("
if [ -n "$RUNNER" ] && [ "${MINIDEXED_SERIAL#tcp:}" != "$MINIDEXED_SERIAL" ]; then
	STARTED="$STARTED|lua: > "
	EXITED="$EXITED|lua: > quit\\b"
fi

# QEMU sometimes hangs before the kernel prints anything (seen with the
# USB network device): then the run is tried once more
for try in 1 2; do
	# shellcheck disable=SC2086
	RAN=0
	"${RUNNER:-$REPO/qemu/run.sh}" -t "$TIMEOUT" -L 3 $RUN_OPTS -i "$CMDFILE" > "$LOG" 2>&1 || RAN=$?
	grep -Eq "$STARTED" "$LOG" && break
	# (the runner refused before it began, a kernel or a card missing: its own words, and no second try)
	if { [ $RAN = 1 ] || [ $RAN = 2 ]; } && [ -s "$LOG" ] && [ "$(wc -l < "$LOG")" -le 5 ]; then
		echo "$NAME: the runner did not start: $(head -3 "$LOG" | paste -sd' ')" >&2
		break
	fi
	[ $try = 1 ] && echo "$NAME: QEMU printed nothing; trying again" >&2
done

sed -n 's/^.* trace: //p' "$LOG" | tr -d '\r' > "$TRACE"

STATUS=0
if [ $RAN != 0 ]; then
	echo "$NAME: the runner ended with status $RAN (see $LOG)" >&2
	STATUS=1
fi
if ! grep -Eq "$EXITED" "$LOG"; then
	echo "$NAME: did not reach 'quit' within $TIMEOUT s (see $LOG)" >&2
	STATUS=1
fi
if grep -q "test .*: FAIL" "$LOG"; then
	grep "test .*: FAIL" "$LOG" >&2
	STATUS=1
fi
if grep -q "trace lines dropped" "$LOG"; then
	echo "$NAME: trace lines were dropped, so the trace is incomplete" >&2
	STATUS=1
fi
if { [ -z "$LUA_STOP_OK" ] && grep -q "Lua stopped" "$LOG"; } || { [ -z "$LUA_ERRORS_OK" ] &&
   grep -q "unknown command\|stack traceback\|\.lua:[0-9]*: " "$LOG"; }; then
	echo "$NAME: Lua or console errors (see $LOG)" >&2
	STATUS=1
fi

# The watchdog acts on real time: on a busy host QEMU can be slow enough to
# trip it, and then C++ handles MIDI that Lua would have (the trace differs)
if [ "$NAME" != watchdog ] && grep -aq "late note ons skipped\|watchdog: Lua ran" "$LOG"; then
	echo "$NAME: note: the Lua watchdog fired (host too busy?), see $LOG" >&2
fi

if [ -n "$EXPECTED" ]; then
	if diff -u "$EXPECTED" "$TRACE"; then
		echo "$NAME: trace matches $(basename "$EXPECTED") ($(wc -l < "$TRACE") lines)"
	else
		echo "$NAME: trace DIFFERS from $(basename "$EXPECTED")" >&2
		STATUS=1
	fi
else
	echo "$NAME: $(wc -l < "$TRACE") trace lines in $TRACE"
fi

exit $STATUS
