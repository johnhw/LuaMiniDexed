#!/bin/bash
#
# notes/testing.md: the QEMU tests that need nothing but the card
# tools/make-hw-sd.sh makes, run on the Pi over the serial console, and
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
# First the current tests are put on the card over FTP: tests/lua as
# SD:/lua/tests, examples/scripts as SD:/examples ("test examples" loads
# them there) and SD:/lua/library, and, for the run only, the tests' start-up performance
# (tests/data/performance.lua: a performance such as First Light sets its
# own effects, curves and voice tables, and chorus, delay, reverb, fx,
# modmatrix, opstore, extsysex and smoke would differ from QEMU). The
# card's performance.lua is put back at the end with its minidexed.lua.
#
# Usage: tests/hw/run-hw.sh [--no-upload] [--one-boot] [--sim] [NAME...]   (default: all; e.g.
#        smoke jit)      --list: their names
#   --sim        not a Pi: the simulated one (tests/hostkernel/sim.sh, with no panel, on a card as the test
#                Pi's: QEMU's, its network on), on this
#                computer, over its telnet and FTP: this runner and its tools tried, with no Pi. HOSTCHECK=san: with
#                the sanitizers
#   A test in tests/hw/known.txt is known not to match, for the reason there: said, and no failure.
#   --no-upload  the tests, examples and performance as the card has them
#   --one-boot   the Pi restarts once, not before each test: Lua alone starts again (run.sh). Minutes, not an hour
#   ANY_BUILD=1  also if the Pi runs a kernel of another commit than these tests are of
#   HASH_TRACE=1 logs each value a test hashes (to compare with QEMU's)
#   needs $MINIDEXED_IP (tools/deploy.py) and the console: over telnet
#   (network.telnet = true), or $MINIDEXED_SERIAL (tools/hwconsole.py)
#
# Logs: qemu/out/hw/ (NAME.log, NAME.trace).
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
HwOut=$OUT			# (as it was set: tests/lib.sh gives it the suite's)
. "$HERE/../lib.sh"
[ "$1" = --list ] && { echo smoke queue $(inkernel_names); exit; }
OUT=$HwOut
# (--sim: the simulated Pi's address and ports, before lib.sh asks for them. Not those of a simulated Pi that
# someone uses, 10023 and 10021: HOST_PORTS)
case " $* " in *" --sim "*) export MINIDEXED_IP=127.0.0.1 MINIDEXED_SERIAL=tcp:127.0.0.1:20023 HOST_PORTS=20000 ;; esac
. "$HERE/lib.sh"
unset FREEZE
export RUNNER=$HERE/run.sh
export MINIDEXED_SERIAL=${MINIDEXED_SERIAL:-tcp:$MINIDEXED_IP}

UPLOAD=1 ONE_BOOT= SIM=
while :; do
	case $1 in
	--no-upload) UPLOAD= ;;
	--one-boot) ONE_BOOT=1 ;;
	--sim) SIM=1 ;;
	*) break ;;
	esac
	shift
done
export ONE_BOOT
# (before the card is touched: a name that is none was found after all of it, an option after the names taken for one)
for name in "$@"; do
	[[ " $(echo smoke queue $(inkernel_names)) " == *" $name "* ]] ||
		{ echo "run-hw.sh: no test \"$name\" (the options come before the names; --list: the names)" >&2; exit 2; }
done
stop_sim() { :; }
if [ -n "$SIM" ]; then
	DEPLOY="$DEPLOY --port 20021" NOT_ARM=1
	mkdir -p "$OUT"
	# (its card is the test Pi's, as tools/make-hw-sd.sh's: QEMU's, qemu/make-sd.sh, here with its network on)
	SimDir=$REPO/tests/hostkernel/out/sim-hw
	# (and any of this clone's left from a run cut short: it would hold the ports, and answer for the new one)
	stop_sim() {
		# (its group may be gone: set -e would end the run here, in silence)
		# (and its number may be another's by now: it is ours if its command names the file)
		if [ -s "$OUT/sim.pid" ] && grep -qaF "$OUT/sim.pid" "/proc/$(cat "$OUT/sim.pid")/cmdline" 2>/dev/null; then
			kill -- -"$(cat "$OUT/sim.pid")" 2>/dev/null || true
		fi
		rm -f "$OUT/sim.pid"
		pkill -f -- "^[^ ]*/hostkernel $SimDir/" 2>/dev/null || true
	}
	stop_sim
	QOUT=$SimDir/card "$REPO/qemu/make-sd.sh" network.enabled=true 'network.type="ethernet"' network.ftp=true \
		network.telnet=true > "$OUT/sim.log" 2>&1 || { tail "$OUT/sim.log" >&2; exit 1; }
	# (a session of its own, its group's number written down by itself: setsid may fork, and $! is then not it)
	SIM_DIR=$SimDir setsid bash -c 'echo $$ > "$1"; sleep 100000 | "$0" -c "$2" -b none' \
		"$REPO/tests/hostkernel/sim.sh" "$OUT/sim.pid" "$SimDir/card/sd.img" < /dev/null >> "$OUT/sim.log" 2>&1 &
	trap stop_sim EXIT
	for try in $(seq 121); do		# (the first time: the kernel and its card made)
		[ "$try" -le 120 ] || { echo "run-hw.sh: the simulated Pi did not answer on $MINIDEXED_SERIAL in 2 minutes ($OUT/sim.log)" >&2; exit 1; }
		# (the console answers before net.lua has started FTP, which the card's files go by)
		python3 "$REPO/tools/hwconsole.py" send -t 2 -u "lua: up" "echo up" >/dev/null 2>&1 &&
			python3 -c 'import socket; socket.create_connection(("127.0.0.1", 20021), 2).close()' 2>/dev/null && break
		[ ! -s "$OUT/sim.pid" ] || kill -0 "$(cat "$OUT/sim.pid")" 2>/dev/null || { tail -20 "$OUT/sim.log" >&2; echo "run-hw.sh: the simulated Pi did not start ($OUT/sim.log)" >&2; exit 1; }
		sleep 1
	done
	echo "run-hw.sh: the simulated Pi (tests/hostkernel/sim.sh), its log $OUT/sim.log"
fi
NAMES=("$@")
[ ${#NAMES[@]} -gt 0 ] || NAMES=($(for n in smoke queue $(inkernel_names); do [ -n "$ONE_BOOT" ] && grep -q "^$n boot " "$HERE/known.txt" || echo "$n"; done))

# The kernel that runs is this tree's, or the results say nothing of it
if [ -z "$ANY_BUILD" ]; then
	runs=$(python3 "$REPO/tools/hwconsole.py" -p "$MINIDEXED_SERIAL" send -t 5 -u "lua: BUILD=" 'lua print("BUILD=" .. require("buildinfo").sha)' 2>/dev/null | sed -n 's/.*lua: BUILD=\([0-9a-f]*\).*/\1/p')
	head=$(git -C "$REPO" rev-parse HEAD 2>/dev/null)
	# (no answer: nothing after would run either; said now, not as each test's failure)
	[ -n "$runs" ] || { echo "run-hw.sh: the Pi did not say which kernel it runs (no answer at $MINIDEXED_SERIAL in 5 s): is it on? (ANY_BUILD=1: do not ask)" >&2; exit 1; }
	if [ "$runs" != "$head" ]; then
		echo "run-hw.sh: the Pi runs a kernel of ${runs:0:8}, and these tests are of ${head:0:8}: put this tree's on (tools/deploy.py try), or ANY_BUILD=1" >&2
		exit 1
	fi
fi

# The card's settings with 8 TGs; nothing else changed. (The copy is marked:
# lib.sh)
card_settings
{ echo "$Mark"; cat "$OUT/card-minidexed.lua"; } > "$OUT/test-minidexed.lua"
# ... and what QEMU's card has for the tests (qemu/make-sd.sh): the debug log
# lines they read, an LCD, no splash, dashboard or welcome; and nothing that
# plays or listens on its own (the demo, OSC)
cat >> "$OUT/test-minidexed.lua" <<'SETTINGS'

-- (tests/hw/run-hw.sh: 8 TGs, and as QEMU's card)
engine = engine or {}; engine.tone_generators = 8
debug = debug or {}; debug.log = "debug"; debug.demo = false
display = display or {}; display.type = "hd44780"; display.welcome = ""
screen = screen or {}; screen.splash = ""; screen.splash_white_ms = 0; screen.dashboard = ""
network = network or {}; network.osc = false
-- (what the tests leave the box at is not to be there after them: asleft.lua)
modules = modules or {}; modules.asleft = { File = "SD:/test-as-left.lua" }
SETTINGS
$DEPLOY rm test-as-left.lua >/dev/null 2>&1 || true
rm -f "$OUT/card-performance.lua"
if [ -n "$UPLOAD" ]; then
	# (none: none is put back)
	if card_get performance.lua "$OUT/card-performance.lua"; then
		cp "$OUT/card-performance.lua" "$OUT/card-performance.lua.keep"
	fi
fi
$DEPLOY put "$OUT/test-minidexed.lua" minidexed.lua || exit 1
TestsPerf=			# (1: the tests' performance.lua is on the card)
# The last test's quit reboots the Pi: the card is written once it is back
restore() {
	local i
	for i in $(seq 1 20); do
		if $DEPLOY put "$OUT/card-minidexed.lua" minidexed.lua >/dev/null 2>&1; then
			if [ -f "$OUT/card-performance.lua" ]; then
				$DEPLOY put "$OUT/card-performance.lua" performance.lua >/dev/null 2>&1 ||
					echo "run-hw.sh: RESTORE FAILED: put $OUT/card-performance.lua.keep back as SD:/performance.lua" >&2
			elif [ -n "$TestsPerf" ]; then	# (the card had none)
				$DEPLOY rm performance.lua >/dev/null 2>&1 ||
					echo "run-hw.sh: RESTORE FAILED: delete SD:/performance.lua (the tests'; the card had none)" >&2
			fi
			$DEPLOY rm test-as-left.lua >/dev/null 2>&1 || true
			python3 "$REPO/tools/hwconsole.py" send -t 1 reboot >/dev/null 2>&1 || true
			echo "run-hw.sh: the card's settings are back; the Pi reboots with them"
			return
		fi
		sleep 5
	done
	echo "run-hw.sh: RESTORE FAILED: put $OUT/card-minidexed.lua back as SD:/minidexed.lua" >&2
	[ -f "$OUT/card-performance.lua" ] &&
		echo "run-hw.sh: and $OUT/card-performance.lua.keep as SD:/performance.lua" >&2
}
trap 'restore; stop_sim' EXIT
if [ -n "$UPLOAD" ]; then
	$DEPLOY put-dir "$TESTS/lua" lua/tests >/dev/null || exit 1
	$DEPLOY put-dir "$REPO/examples/scripts" examples >/dev/null || exit 1
	# (and where a release has them, for the menus' Scripts and Dashboard: the card's own are older)
	$DEPLOY put-dir "$REPO/examples/scripts" lua/library >/dev/null || exit 1
	# ("test library"'s files, as qemu/make-sd.sh has them)
	rm -rf "$OUT/library"
	python3 "$REPO/tests/host/library/make-files.py" "$OUT/library" || exit 1
	$DEPLOY put-dir "$OUT/library/sysex/library" test/library >/dev/null || exit 1
	TestsPerf=1
	$DEPLOY put "$TESTS/data/performance.lua" performance.lua >/dev/null || exit 1
	echo "run-hw.sh: the tests, the examples and the tests' performance are on the card"
fi

# (tests/lib.sh runs them as tests/run-all.sh does, in qemu/out: then
# their files are moved to qemu/out/hw)
mkdir -p "$QOUT"
if [ -n "$ONE_BOOT" ]; then	# (once, for the settings and the performance)
	console() { python3 "$REPO/tools/hwconsole.py" send "$@" >/dev/null 2>&1; }
	restart() {
		console -t 1 reboot || true
		sleep 8
		for try in $(seq 20); do console -t 4 -u "lua: up" "echo up" && break; sleep 2; done
	}
	restart
	# (what Lua had at most stays in Circle's lists of free blocks, each for its own size: some tests make so much garbage
	# at once that fifty of them in a boot leave too little. Then one more restart)
	low_memory() {
		python3 "$REPO/tools/hwconsole.py" send -t 5 -u "lua: memory (low|enough)" \
			'lua print("memory " .. (require("native").md_heap_free() < 110000 and "low" or "enough"))' 2>/dev/null | grep -q "lua: memory low"
	}
fi
for name in "${NAMES[@]}"; do
	[ -z "$ONE_BOOT" ] || ! low_memory || { echo "run-hw.sh: little memory is left: the Pi restarts"; restart; }
	set +e
	check_run "$name"
	set -e
	case $name in
	smoke) files=("$QOUT/smoke".{log,trace}) ;;
	queue) files=("$QOUT/queue".{log,trace,-stats}) ;;
	*) files=("$QOUT/test-$name".{cmd,log,trace,hash}) ;;
	esac
	mv -f "${files[@]}" "$OUT/" 2>/dev/null || true
done

# (what does not match on a Pi for a known reason: tests/hw/known.txt)
New=() NoScreen=()
for name in $(printf '%s\n' "${FAILED[@]}" | sed -E 's/^test //; s/ (trace|stats)$//' | sort -u); do
	read -r _ how why < <(grep -m 1 "^$name " "$HERE/known.txt") || how=
	log=$OUT/test-$name.log
	[ "$how" = boot ] && how=
	[ "$how" = differs ] && [ -f "$TESTS/lua/$name.lua" ] && ! grep -q "test $name: PASS" "$log" && how=
	# (no monitor, and no hdmi_force_hotplug in config.txt: nothing to test, and that is said. Not of the simulated Pi)
	if [ -z "$SIM$how" ] && grep -q "test $name: no screen (" "$log" 2>/dev/null; then NoScreen+=("$name"); continue; fi
	if [ -n "$how" ]; then echo "$name: $how, as known: $why"; else New+=("$name"); fi
done
FAILED=("${New[@]}")
[ ${#NoScreen[@]} -eq 0 ] || echo "NOT TESTED, the Pi has no screen (a monitor, or hdmi_force_hotplug=1 in config.txt): ${NoScreen[*]}"
if [ ${#FAILED[@]} -eq 0 ]; then
	echo "HARDWARE TESTS PASSED ($((${#NAMES[@]} - ${#NoScreen[@]})))"
else
	echo "FAILED: ${FAILED[*]}"
	exit 1
fi
