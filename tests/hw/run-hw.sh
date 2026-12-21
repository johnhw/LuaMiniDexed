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
# First the current tests are put on the card over FTP: tests/lua as
# SD:/lua/tests, examples/scripts as SD:/examples ("test examples" loads
# them there), and, for the run only, the tests' start-up performance
# (tests/data/performance.lua: a performance such as First Light sets its
# own effects, curves and voice tables, and chorus, delay, reverb, fx,
# modmatrix, opstore, extsysex and smoke would differ from QEMU). The
# card's performance.lua is put back at the end with its minidexed.lua.
#
# Usage: tests/hw/run-hw.sh [--no-upload] [NAME...]   (default: all; e.g.
#        smoke jit)
#   --no-upload  the tests, examples and performance as the card has them
#   HASH_TRACE=1 logs each value a test hashes (to compare with QEMU's)
#   needs $MINIDEXED_IP (tools/deploy.py) and the console
#   (tools/hwconsole.py: $MINIDEXED_SERIAL, default /dev/ttyUSB0; or
#   tcp:IP for the console over telnet, network.telnet = true)
#
# Logs: qemu/out/hw/ (NAME.log, NAME.trace).
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$(cd "$HERE/../.." && pwd)/qemu/out/hw
. "$HERE/../lib.sh"
unset FREEZE
export RUNNER=$HERE/run.sh
DEPLOY="python3 $REPO/tools/deploy.py"
mkdir -p "$OUT"
[ -n "$MINIDEXED_IP" ] || { echo "run-hw.sh: set MINIDEXED_IP" >&2; exit 1; }

UPLOAD=1
[ "$1" = --no-upload ] && { UPLOAD=; shift; }
NAMES=("$@")
[ ${#NAMES[@]} -gt 0 ] || NAMES=(smoke queue $(inkernel_names))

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
rm -f "$OUT/card-performance.lua"
if [ -n "$UPLOAD" ]; then
	$DEPLOY get performance.lua "$OUT/card-performance.lua" >/dev/null 2>&1 ||
		rm -f "$OUT/card-performance.lua"	# (none: none is put back)
	[ -f "$OUT/card-performance.lua" ] && cp "$OUT/card-performance.lua" "$OUT/card-performance.lua.keep"
fi
$DEPLOY put "$OUT/test-minidexed.lua" minidexed.lua || exit 1
# The last test's quit reboots the Pi: the card is written once it is back
restore() {
	local i
	for i in $(seq 1 20); do
		if $DEPLOY put "$OUT/card-minidexed.lua" minidexed.lua >/dev/null 2>&1; then
			if [ -f "$OUT/card-performance.lua" ] &&
			   ! $DEPLOY put "$OUT/card-performance.lua" performance.lua >/dev/null 2>&1; then
				echo "run-hw.sh: RESTORE FAILED: put $OUT/card-performance.lua.keep back as SD:/performance.lua" >&2
			fi
			python3 "$REPO/tools/hwconsole.py" send -t 1 reboot >/dev/null 2>&1 || true
			echo "run-hw.sh: the card's settings are back; the Pi reboots with them"
			return
		fi
		sleep 5
	done
	echo "run-hw.sh: RESTORE FAILED: put $OUT/card-minidexed.lua.keep back as SD:/minidexed.lua" >&2
	[ -f "$OUT/card-performance.lua" ] &&
		echo "run-hw.sh: and $OUT/card-performance.lua.keep as SD:/performance.lua" >&2
}
trap restore EXIT
if [ -n "$UPLOAD" ]; then
	$DEPLOY put-dir "$TESTS/lua" lua/tests >/dev/null || exit 1
	$DEPLOY put-dir "$REPO/examples/scripts" examples >/dev/null || exit 1
	$DEPLOY put "$TESTS/data/performance.lua" performance.lua >/dev/null || exit 1
	echo "run-hw.sh: the tests, the examples and the tests' performance are on the card"
fi

# (tests/lib.sh runs them as tests/run-all.sh does, in qemu/out: then
# their files are moved to qemu/out/hw)
mkdir -p "$QOUT"
for name in "${NAMES[@]}"; do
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

if [ ${#FAILED[@]} -eq 0 ]; then
	echo "HARDWARE TESTS PASSED (${#NAMES[@]})"
else
	echo "FAILED: ${FAILED[*]}"
	exit 1
fi
