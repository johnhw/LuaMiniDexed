#!/bin/bash
#
# notes/testing.md: the QEMU tests that need nothing but the card
# notes/make-hw-sd.sh makes, run on the Pi over the serial console, and
# compared with the QEMU expected outputs: smoke, queue and every in-kernel
# test (tests/lua/). FREEZE is not honoured: hardware must match QEMU.
#
# The Pi runs them with 8 TGs, as QEMU has: for the run, the card's
# minidexed.lua gets engine.tone_generators = 8 over FTP, and the settings
# QEMU's card gives the tests (qemu/make-sd.sh: the debug log, an LCD, no
# splash, dashboard or welcome) with the demo and OSC off; the network stays
# as it is. It is put back at the end, then the Pi reboots with it. The
# card's other settings should be the defaults.
#
# Usage: tests/hw/run-hw.sh [NAME...]   (default: all; e.g. smoke jit)
#   HASH_TRACE=1 logs each value a test hashes (to compare with QEMU's)
#   needs $MINIDEXED_IP (tools/deploy.py) and the console
#   (tools/hwconsole.py: $MINIDEXED_SERIAL, default /dev/ttyUSB0; or
#   tcp:IP for the console over telnet, network.telnet = true)
#
# Logs: qemu/out/hw/ (NAME.log, NAME.trace).
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
TESTS=$(cd "$HERE/.." && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out/hw
. "$TESTS/expected.sh"
unset FREEZE
export RUNNER=$HERE/run.sh
DEPLOY="python3 $REPO/tools/deploy.py"
mkdir -p "$OUT"
[ -n "$MINIDEXED_IP" ] || { echo "run-hw.sh: set MINIDEXED_IP" >&2; exit 1; }

NAMES=("$@")
if [ ${#NAMES[@]} -eq 0 ]; then
	NAMES=(smoke queue)
	for t in "$TESTS"/lua/*.lua; do
		n=$(basename "$t" .lua)
		case $n in hash|screentest) ;; *) NAMES+=("$n") ;; esac
	done
fi

# The card's settings with 8 TGs; nothing else changed. The copy is marked,
# so that a run cut short (before it put the card's back) is not taken for
# the card's own by the next
Mark="-- tests/hw/run-hw.sh: the test's settings (the card's are in qemu/out/hw/card-minidexed.lua)"
$DEPLOY get minidexed.lua "$OUT/card-minidexed.lua" || exit 1
if grep -qF -- "$Mark" "$OUT/card-minidexed.lua"; then
	echo "run-hw.sh: the card has the test's settings from a run cut short: put the card's own back first" >&2
	exit 1
fi
{ echo "$Mark"; sed -E 's/^(\s*tone_generators\s*=\s*)[^,]*,/\18,/' "$OUT/card-minidexed.lua"; } > "$OUT/test-minidexed.lua"
grep -Eq '^\s*tone_generators\s*=\s*8,' "$OUT/test-minidexed.lua" ||
	{ echo "run-hw.sh: no tone_generators line in the card's minidexed.lua" >&2; exit 1; }
# ... and what QEMU's card has for the tests (qemu/make-sd.sh): the debug log
# lines they read, an LCD, no splash, dashboard or welcome; and nothing that
# plays or listens on its own (the demo, OSC)
cat >> "$OUT/test-minidexed.lua" <<'SETTINGS'

-- (tests/hw/run-hw.sh: as QEMU's card)
debug = debug or {}; debug.log = "debug"; debug.demo = false
display = display or {}; display.type = "hd44780"; display.welcome = ""
screen = screen or {}; screen.splash = ""; screen.splash_white_ms = 0; screen.dashboard = ""
network = network or {}; network.osc = false
SETTINGS
cp "$OUT/card-minidexed.lua" "$OUT/card-minidexed.lua.keep"	# (the next run's get overwrites it)
$DEPLOY put "$OUT/test-minidexed.lua" minidexed.lua || exit 1
# The last test's quit reboots the Pi: the card is written once it is back
restore() {
	local i
	for i in $(seq 1 20); do
		if $DEPLOY put "$OUT/card-minidexed.lua" minidexed.lua >/dev/null 2>&1; then
			python3 "$REPO/tools/hwconsole.py" send -t 1 reboot >/dev/null 2>&1 || true
			echo "run-hw.sh: the card's minidexed.lua is back; the Pi reboots with it"
			return
		fi
		sleep 5
	done
	echo "run-hw.sh: RESTORE FAILED: put $OUT/card-minidexed.lua.keep back as SD:/minidexed.lua" >&2
}
trap restore EXIT

FAILED=()
run() {
	local name=$1; shift
	"$@" || FAILED+=("$name")
}

# run-qemu.sh writes to qemu/out: the runs go there, then are moved
QOUT=$REPO/qemu/out
mkdir -p "$QOUT"
for name in "${NAMES[@]}"; do
	case $name in
	smoke|queue)
		run "$name" "$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/$name.cmd"
		;;
	*)
		# (HASH_TRACE=1: each value a test hashes is logged, tests/lua/hash.lua)
		trace=; [ -n "$HASH_TRACE" ] && trace='lua require("tests.hash").Trace = true\n'
		printf "${trace}test %s\nquit 0\n" "$name" > "$OUT/test-$name.cmd"
		# as tests/run-all.sh: these make scripts, handlers, settings files, sources and tasks fail on purpose
		errors_ok=; case $name in hooks|live|configlua|modmatrix|tempo|sidecar|settings|hunt2|hunt3|hunt4|sched|panels|keys) errors_ok=1 ;; esac
		run "test $name" env LUA_ERRORS_OK=$errors_ok "$TESTS/run-qemu.sh" -t 120 "$OUT/test-$name.cmd"
		;;
	esac
	log=$name; [ "$name" == smoke ] || [ "$name" == queue ] || log=test-$name
	mv -f "$QOUT/$log.log" "$QOUT/$log.trace" "$OUT/" 2>/dev/null || true
	case $name in
	smoke) run "smoke trace" expect smoke "$OUT/smoke.trace" "smoke: trace" ;;
	queue)
		sed -n 's/^.*lua: \(events: .*\); Lua memory.*$/\1/p' "$OUT/queue.log" > "$OUT/queue-stats"
		run "queue stats" expect queue "$OUT/queue-stats" "queue: event counts"
		;;
	*)
		sed -n "s/^.*lua: \(test $name: hash .*\)$/\1/p" "$OUT/test-$name.log" | tr -d '\r' > "$OUT/test-$name.hash"
		run "test $name" expect "test-$name" "$OUT/test-$name.hash" "test $name"
		;;
	esac
done

if [ ${#FAILED[@]} -eq 0 ]; then
	echo "HARDWARE TESTS PASSED (${#NAMES[@]})"
else
	echo "FAILED: ${FAILED[*]}"
	exit 1
fi
