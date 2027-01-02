#!/bin/bash
#
# The audio load test on the Pi (tests/hw/load.lua): the longest audio
# chunk with every TG playing every voice and every effect on, against the
# time a chunk plays for. Over FTP only (no serial console). For the run,
# the card's minidexed.lua gets TGS and POLYPHONY appended (its other
# settings are kept) and load.lua replaces SD:/lua/startup.lua; both are
# put back at the end and the Pi reboots with them.
#
# Usage: tests/hw/load.sh [-g] [-k] [-F|-L] [-c CODE] [-x SETTING] [-e ENGINE] [-w WAVE | -T] [-s MINUTES [-q] [-H]] [TGS [POLYPHONY]]   (default: 16 32)
#   -g: engine.cpu_guard kept on (else off: the whole load, even slowed)
#   -F: a log line every 10 ms all the while (the HDMI screen scrolling)
#   -L: the log off all the while (nothing written, so nothing scrolls)
#   -c: Lua CODE run first (startup.lua), e.g. -c 'require("native").test.
#   md_test_screen_hold(1)' (repeatable)
#   -x: a line added to minidexed.lua for the run, e.g. -x 'screen.enabled =
#   false' (repeatable)
#   -e: engine.type ENGINE (msfa, mki or opl; default: the card's)
#   -k: first, each operator kernel's time for a block (the waves'; with
#   and without feedback)
#   -w: every operator of every TG on wave WAVE (1-8: W1-W8, or a name
#   in src/cores/dexed/lua/waves.lua, a blend at amount 70, a table wave at its
#   parameters' defaults; notes/waves.md)
#   -T: every operator on a table wave, as many different tables as the
#   engine has slots (64), spread over the TGs and operators: the cache
#   -s: then a soak of MINUTES, every note struck again twice a second,
#   while a 3 MB file goes to the card and back over FTP all the time;
#   -q: without the FTP traffic, -H: the notes held (not struck again)
#   needs $MINIDEXED_IP (tools/deploy.py). Takes about a minute (plus -s).
# Exit status 0 if every step is within its budget.
#
HERE=$(cd "$(dirname "$0")" && pwd)
SOAK= QUIET= HOLD= GUARD= WAVE= BENCH= TABLES= ENGINE= FLOOD= LOGOFF=
EXTRA=() CODE=()
while getopts "gkFLx:c:e:w:Ts:qH" opt; do
	case $opt in
	g) GUARD=1 ;;
	k) BENCH=1 ;;
	F) FLOOD=1 ;;
	L) LOGOFF=1 ;;
	c) CODE+=("$OPTARG") ;;
	x) EXTRA+=("$OPTARG") ;;
	e) ENGINE=$OPTARG ;;
	w) WAVE=$OPTARG ;;
	T) TABLES=1 ;;
	s) SOAK=$OPTARG ;;
	q) QUIET=1 ;;
	H) HOLD=1 ;;
	*) exit 2 ;;
	esac
done
shift $((OPTIND - 1))
TGS=${1:-16}
POLYPHONY=${2:-32}

. "$HERE/lib.sh"
card_settings
had_startup=
card_get lua/startup.lua "$OUT/card-startup.lua" && had_startup=1
# a few tries: the Pi may be starting again (it was not up to the load)
retry() {
	local i
	for i in 1 2 3 4 5 6; do "$@" >/dev/null 2>&1 && return 0; sleep 5; done
	echo "load.sh: failed: $*" >&2
	return 1
}
# deleted, or not there to begin with (deploy.py get: 3)
gone() {
	$DEPLOY rm "$1"
	local status=0
	$DEPLOY get "$1" "$OUT/gone.tmp" || status=$?
	rm -f "$OUT/gone.tmp"
	[ $status = 3 ]
}
# (the last run's result, left there, would be this one's)
retry gone loadtest.txt || exit 1
restore() {
	if [ -n "$traffic" ]; then	# the soak's transfers: the loop, then its current one
		kill $traffic 2>/dev/null; pkill -P $traffic 2>/dev/null; wait $traffic 2>/dev/null
	fi
	local ok=1
	retry $DEPLOY put "$OUT/card-minidexed.lua" minidexed.lua || ok=
	if [ -n "$had_startup" ]; then
		retry $DEPLOY put "$OUT/card-startup.lua" lua/startup.lua || ok=
	else
		retry gone lua/startup.lua || ok=
	fi
	$DEPLOY rm loadtest.txt >/dev/null 2>&1
	[ -n "$SOAK" ] && $DEPLOY rm soaktest.bin >/dev/null 2>&1
	retry $DEPLOY reboot || ok=
	if [ -n "$ok" ]; then
		echo "load.sh: the card's minidexed.lua and startup.lua are back; the Pi reboots with them"
	else
		echo "load.sh: RESTORE FAILED: by hand, put back $OUT/card-minidexed.lua, and $([ -n "$had_startup" ] && echo "card-startup.lua" || echo "delete SD:/lua/startup.lua (the card had none: this test runs at every boot while it is there)")" >&2
	fi
}
trap restore EXIT

{ echo "$Mark"
  cat "$OUT/card-minidexed.lua"
  printf '\n-- tests/hw/load.sh\nengine.tone_generators = %s\nengine.polyphony = %s\n' "$TGS" "$POLYPHONY"
  [ -n "$ENGINE" ] && printf 'engine.type = "%s"\n' "$ENGINE"
  for x in "${EXTRA[@]}"; do printf '%s\n' "$x"; done
} > "$OUT/load-minidexed.lua"
$DEPLOY put "$OUT/load-minidexed.lua" minidexed.lua >/dev/null || exit 1
{ [ -n "$SOAK" ] && printf 'LOAD_SOAK_MINUTES = %d\n' "$SOAK"
  [ -n "$HOLD" ] && printf 'LOAD_SOAK_HOLD = true\n'
  [ -n "$GUARD" ] && printf 'LOAD_KEEP_GUARD = true\n'
  [ -n "$WAVE" ] && printf 'LOAD_WAVE = "%s"\n' "$WAVE"
  [ -n "$BENCH" ] && printf 'LOAD_BENCH = true\n'
  [ -n "$TABLES" ] && printf 'LOAD_TABLES = true\n'
  [ -n "$FLOOD" ] && printf 'LOAD_SCREEN_FLOOD = true\n'
  [ -n "$LOGOFF" ] && printf 'LOAD_LOG_OFF = true\n'
  for c in "${CODE[@]}"; do printf '%s\n' "$c"; done
  cat "$HERE/load.lua"; } > "$OUT/load-startup.lua"
$DEPLOY put "$OUT/load-startup.lua" lua/startup.lua >/dev/null || exit 1
$DEPLOY reboot >/dev/null 2>&1

rm -f "$OUT/loadtest.txt"
begun=$SECONDS
deadline=$((SECONDS + 180 + ${SOAK:-0} * 60))
traffic=
if [ -n "$SOAK" ] && [ -z "$QUIET" ]; then
	head -c 3000000 /dev/urandom > "$OUT/soaktest.bin"
	( sleep 40		# booted, the test under way
	  while :; do
		$DEPLOY put "$OUT/soaktest.bin" soaktest.bin >/dev/null 2>&1
		$DEPLOY get soaktest.bin "$OUT/soaktest.back" >/dev/null 2>&1
		sleep 1
	  done ) &
	traffic=$!
fi
until $DEPLOY get loadtest.txt "$OUT/loadtest.txt" >/dev/null 2>&1 && grep -q '^done' "$OUT/loadtest.txt"; do
	if [ $SECONDS -ge $deadline ]; then
		echo "load.sh: no result in time" >&2
		cat "$OUT/loadtest.txt" 2>/dev/null
		exit 1
	fi
	# (the soak is over: its traffic ends, which holds the Pi's one FTP connection: the result was not got in time)
	[ -z "$traffic" ] || [ $SECONDS -lt $((begun + 80 + SOAK * 60)) ] || { kill "$traffic" 2>/dev/null; traffic=; }
	sleep 3
done
cat "$OUT/loadtest.txt"
if grep -q 'OVER\|failed' "$OUT/loadtest.txt"; then
	echo "LOAD TEST FAILED"
	exit 1
fi
echo "LOAD TEST PASSED"
