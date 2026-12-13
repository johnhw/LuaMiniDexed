#!/bin/bash
#
# Stage 3 of notes/debug_plan.md: the QEMU tests that need nothing but the card
# notes/make-hw-sd.sh makes, run on the Pi over the serial console, and
# compared with the QEMU expected outputs: smoke, queue and every in-kernel
# test (tests/lua/). FREEZE is not honoured: hardware must match QEMU.
#
# The Pi runs them with QEMU's settings where they matter: the card's
# minidexed.lua is replaced for the run (8 TGs, as QEMU has) over FTP and
# put back at the end, then the Pi reboots with it.
#
# Usage: tests/hw/run-hw.sh [NAME...]   (default: all; e.g. smoke jit)
#   needs $MINIDEXED_IP (tools/deploy.py) and the serial console
#   (tools/hwconsole.py: $MINIDEXED_SERIAL, default /dev/ttyUSB0)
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
		[ "$n" == hash ] || NAMES+=("$n")
	done
fi

# QEMU's settings, but the Pi's sound device and the network kept
python3 "$REPO/tools/ini2lua.py" config --defaults --set SoundDevice=pwm \
	--set network.enabled=true --set network.ftp=true \
	--set engine.tone_generators=8 -o "$OUT/test-minidexed.lua"
$DEPLOY get minidexed.lua "$OUT/card-minidexed.lua"
$DEPLOY put "$OUT/test-minidexed.lua" minidexed.lua
restore() {
	$DEPLOY put "$OUT/card-minidexed.lua" minidexed.lua || true
	python3 "$REPO/tools/hwconsole.py" send -t 1 reboot >/dev/null || true
	echo "run-hw.sh: the card's minidexed.lua is back; the Pi reboots with it"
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
		printf "test %s\nquit 0\n" "$name" > "$OUT/test-$name.cmd"
		errors_ok=; case $name in hooks|configlua) errors_ok=1 ;; esac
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
