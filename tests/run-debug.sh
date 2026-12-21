#!/bin/bash
#
# The debug features: the demo mode (debug.demo) and the log level
# (debug.log, the console's "log").
#
# The demo plays its scale on channel 1 (TG 1 of the default performance
# listens there) until a note on comes in: the notes are checked against
# the scale (how many play depends on QEMU's speed, so only the order is
# compared), every demo note must be released, and after the note on only
# that note may play (C#, not in the scale). Then lines are logged at each level. Compared with
# tests/expected/debug.gz.
#
# Usage: tests/run-debug.sh   (after qemu/build.sh and qemu/make-sd.sh;
# FREEZE=1 to accept)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
. "$TESTS/expected.sh"

STATUS=0
export MTOOLS_SKIP_CHECK=1
cat "$OUT/minidexed.lua" - > "$OUT/debug-minidexed.lua" <<'LUA'
debug.demo = true
modules.demo = { Step = 200 }
LUA
mcopy -o -i "$OUT/sd.img" "$OUT/debug-minidexed.lua" ::/minidexed.lua
"$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/debug.cmd" >/dev/null || STATUS=1
mcopy -o -i "$OUT/sd.img" "$OUT/minidexed.lua" ::/minidexed.lua	# back
grep -a "trace: synth key\(down\|up\) tg=1 \|lua: demo\|lua: log\|lua: hidden\|lua: shown" "$OUT/debug.log" |
	sed 's/^.*\(trace: \|lua: \)/\1/' | tr -d '\r' |
	awk 'BEGIN { split("60 62 64 65 67 69 71 72 71 69 67 65 64 62", scale, " ") }
	     /^lua: demo: a note on arrived/ {
		print (n >= 3 && bad == 0) ? "demo: the scale in order, 3 notes or more" : "demo: " n " notes, " bad " out of order"
		print; stopped = 1; next }
	     /keydown/ { split($5, a, "="); note = a[2] }
	     /keyup/ { split($5, a, "="); note = a[2] }
	     !stopped && /keydown/ { if (note != scale[n % 14 + 1]) bad++; n++; down++; next }
	     !stopped && /keyup/ { up++; next }
	     # (a demo note queued as the note on came: it plays and is released after)
	     stopped && /keydown/ && note != 61 { down++; next }
	     stopped && /keyup/ && note != 61 { up++; next }
	     stopped && /key/ { print; next }
	     { print }
	     END { print (down == up) ? "demo: every note released" : "demo: " down " notes, " up " released" }' > "$OUT/debug.lines"
expect debug "$OUT/debug.lines" "debug: the demo and the log level" || STATUS=1
exit $STATUS
