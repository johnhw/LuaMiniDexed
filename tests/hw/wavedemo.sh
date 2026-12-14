#!/bin/bash
#
# The operator waves by ear on a real Pi: puts tests/hw/wavedemo.lua on the
# card as SD:/lua/startup.lua and reboots, so TG 1 plays one plain note
# over and over, cycling through the waves (the display and the log name
# each). "noise": the noise wave alone, its width swept (wavedemo.lua).
# "remove" puts back the card's own startup.lua (or removes the demo's)
# and reboots.
#
# Usage: MINIDEXED_IP=... tests/hw/wavedemo.sh [all | noise | remove] [NOTE]
#   NOTE   the MIDI note played (default 57, A3, 220 Hz; 84: C6, 1047 Hz)
#
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
OUT=$REPO/qemu/out/hw
DEPLOY="python3 $REPO/tools/deploy.py"
[ -n "$MINIDEXED_IP" ] || { echo "wavedemo.sh: set MINIDEXED_IP" >&2; exit 1; }
mkdir -p "$OUT"
SAVED=$OUT/wavedemo-card-startup.lua	# the card's own, while the demo is on
NONE=$OUT/wavedemo-card-had-none

if [ "$1" = remove ]; then
	if [ -f "$SAVED" ]; then
		$DEPLOY put "$SAVED" lua/startup.lua >/dev/null || exit 1
		rm -f "$SAVED"
	elif [ -f "$NONE" ]; then
		$DEPLOY rm lua/startup.lua >/dev/null || exit 1
		rm -f "$NONE"
	else
		echo "wavedemo.sh: the demo is not on (nothing saved in $OUT)" >&2
		exit 1
	fi
	$DEPLOY reboot >/dev/null 2>&1
	echo "wavedemo.sh: removed; the Pi reboots with its own startup"
	exit 0
fi

if [ ! -f "$SAVED" ] && [ ! -f "$NONE" ]; then	# (not already on: keep the card's)
	if $DEPLOY get lua/startup.lua "$SAVED" >/dev/null 2>&1; then :
	else rm -f "$SAVED"; touch "$NONE"; fi
fi
NOTE=${2:-57}
case $NOTE in *[!0-9]*|'') echo "wavedemo.sh: NOTE is a MIDI note number" >&2; exit 1 ;; esac
{ [ "$1" = noise ] && printf 'WAVEDEMO_SET = "noise"\n'
  printf 'WAVEDEMO_NOTE = %d\n' "$NOTE"
  cat "$HERE/wavedemo.lua"; } > "$OUT/wavedemo-startup.lua"
$DEPLOY put "$OUT/wavedemo-startup.lua" lua/startup.lua >/dev/null || exit 1
$DEPLOY reboot >/dev/null 2>&1
echo "wavedemo.sh: on; the Pi reboots and starts in about 10 s (TG 1, note $NOTE)"
echo "wavedemo.sh: to stop: MINIDEXED_IP=$MINIDEXED_IP tests/hw/wavedemo.sh remove"
