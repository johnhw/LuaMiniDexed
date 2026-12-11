#!/bin/bash
#
# GPIO from Lua and the MIDI LED (tests/cmd/gpio.cmd): GPIO writes read
# back, and the LED flashes for a MIDI message (not for the clock or
# active sensing), active high or low, and stops when its pin is 0. The
# "gpio" trace lines are compared with tests/expected/gpio.gz.
#
# Usage: tests/run-gpio.sh   (after qemu/build.sh and qemu/make-sd.sh;
# FREEZE=1 to accept)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
. "$TESTS/expected.sh"

STATUS=0
"$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/gpio.cmd" >/dev/null || STATUS=1
grep -a "trace: gpio \|lua: write" "$OUT/gpio.log" | sed 's/^.*\(trace: \|lua: \)/\1/' | tr -d '\r' > "$OUT/gpio.lines"
expect gpio "$OUT/gpio.lines" "gpio: writes and the MIDI LED" || STATUS=1
exit $STATUS
