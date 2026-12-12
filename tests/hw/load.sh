#!/bin/bash
#
# The audio load test on the Pi (tests/hw/load.lua): the longest audio
# chunk with every TG playing every voice and every effect on, against the
# time a chunk plays for. Over FTP only (no serial console). For the run,
# the card's minidexed.lua gets TGS and POLYPHONY appended (its other
# settings are kept) and load.lua replaces SD:/lua/startup.lua; both are
# put back at the end and the Pi reboots with them.
#
# Usage: tests/hw/load.sh [TGS [POLYPHONY]]   (default: 16 32)
#   needs $MINIDEXED_IP (tools/deploy.py). Takes about a minute.
# Exit status 0 if every step is within its budget.
#
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
OUT=$REPO/qemu/out/hw
DEPLOY="python3 $REPO/tools/deploy.py"
TGS=${1:-16}
POLYPHONY=${2:-32}
mkdir -p "$OUT"
[ -n "$MINIDEXED_IP" ] || { echo "load.sh: set MINIDEXED_IP" >&2; exit 1; }

$DEPLOY get minidexed.lua "$OUT/card-minidexed.lua" >/dev/null || exit 1
had_startup=
$DEPLOY get lua/startup.lua "$OUT/card-startup.lua" >/dev/null 2>&1 && had_startup=1
restore() {
	$DEPLOY put "$OUT/card-minidexed.lua" minidexed.lua >/dev/null || true
	if [ -n "$had_startup" ]; then
		$DEPLOY put "$OUT/card-startup.lua" lua/startup.lua >/dev/null || true
	else
		$DEPLOY rm lua/startup.lua >/dev/null 2>&1 || true
	fi
	$DEPLOY rm loadtest.txt >/dev/null 2>&1 || true
	$DEPLOY reboot >/dev/null 2>&1 || true
	echo "load.sh: the card's minidexed.lua and startup.lua are back; the Pi reboots with them"
}
trap restore EXIT

{ cat "$OUT/card-minidexed.lua"
  printf '\n-- tests/hw/load.sh\nengine.tone_generators = %s\nengine.polyphony = %s\n' "$TGS" "$POLYPHONY"
} > "$OUT/load-minidexed.lua"
$DEPLOY rm loadtest.txt >/dev/null 2>&1
$DEPLOY put "$OUT/load-minidexed.lua" minidexed.lua >/dev/null || exit 1
$DEPLOY put "$HERE/load.lua" lua/startup.lua >/dev/null || exit 1
$DEPLOY reboot >/dev/null 2>&1

rm -f "$OUT/loadtest.txt"
deadline=$((SECONDS + 180))
until $DEPLOY get loadtest.txt "$OUT/loadtest.txt" >/dev/null 2>&1 && grep -q '^done' "$OUT/loadtest.txt"; do
	if [ $SECONDS -ge $deadline ]; then
		echo "load.sh: no result after 180 s" >&2
		cat "$OUT/loadtest.txt" 2>/dev/null
		exit 1
	fi
	sleep 3
done
cat "$OUT/loadtest.txt"
if grep -q 'OVER\|failed' "$OUT/loadtest.txt"; then
	echo "LOAD TEST FAILED"
	exit 1
fi
echo "LOAD TEST PASSED"
