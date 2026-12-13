#!/bin/bash
#
# GPIO from Lua and the MIDI LED (tests/cmd/gpio.cmd): GPIO writes read
# back, and the LED flashes for a MIDI message (not for the clock or
# active sensing), active high or low, and stops when its pin is 0. The
# "gpio" trace lines are compared with tests/expected/gpio.gz.
#
# The controls (tests/cmd/controls.cmd), with controls.buttons bound to
# MIDI buttons (CCs on channel 16; QEMU has no GPIO input), and
# controls.encoders fed levels by md_test_control_encoder: a click, a
# long press, a double click, a detent run their actions; System Reset
# unmutes.
# Their "synth" trace lines (mute, tune_offset, master_volume_change) and
# the actions' log lines
# are compared with tests/expected/controls.gz.
#
# The fault LED (tests/cmd/faultled.cmd, fault_led.pin 13, hold 500 ms):
# lit after an error and a failing hook, off after the hold, blinking in
# safe mode (the blinks are summed up as "blinks" if there are 4 or more),
# off after a normal reset. Compared with tests/expected/faultled.gz.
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

export MTOOLS_SKIP_CHECK=1
cat "$OUT/minidexed.lua" - > "$OUT/controls-minidexed.lua" <<'LUA'
controls.midi_channel = 16
display.type = "none"		-- an HD44780's GPIO pins (4, 17, 22-25) are the encoder's here
controls.buttons = {
	{ cc = 20, click = "mute" },
	{ cc = 21, long_press = "tune_up:7" },
	{ cc = 22, double_click = "tune_reset", click = "no_such_action" },
}
controls.encoders = {
	{ clock = 17, data = 27, switch = 22, turn = "volume:4", click = "mute" },
	{ clock = 5, data = 6, turn = "tune", resolution = "half" },
}
LUA
mcopy -o -i "$OUT/sd.img" "$OUT/controls-minidexed.lua" ::/minidexed.lua
"$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/controls.cmd" >/dev/null || STATUS=1
mcopy -o -i "$OUT/sd.img" "$OUT/minidexed.lua" ::/minidexed.lua	# back
grep -a "trace: synth \(mute\|tune_offset\|master_volume_change\)\|trace: gpio encoder\|lua: ui: \|lua: -- " "$OUT/controls.log" |
	sed 's/^.*\(trace: \|lua: \)/\1/' | tr -d '\r' > "$OUT/controls.lines"
expect controls "$OUT/controls.lines" "controls: buttons bound to actions" || STATUS=1
cat "$OUT/minidexed.lua" - > "$OUT/faultled-minidexed.lua" <<'LUA'
fault_led.pin = 13
fault_led.hold = 500
LUA
mcopy -o -i "$OUT/sd.img" "$OUT/faultled-minidexed.lua" ::/minidexed.lua
LUA_ERRORS_OK=1 "$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/faultled.cmd" >/dev/null || STATUS=1	# errors on purpose
mcopy -o -i "$OUT/sd.img" "$OUT/minidexed.lua" ::/minidexed.lua	# back
grep -a "trace: gpio fault_led \|lua: -- " "$OUT/faultled.log" |
	sed 's/^.*\(trace: \|lua: \)/\1/' | tr -d '\r' |
	awk '/fault_led pin=/ { lit = $NF }
	     /^lua: -- a safe reset/ { print; safe = 1; n = 0; next }
	     safe && /^lua: -- / { if (n >= 4) print "blinks"; else print "blinked " n " times"; safe = 0 }
	     safe { if (n == 0) print; n++; next }
	     /^lua: -- a reset/ { print; after = 1; next }
	     after && /fault_led pin=/ { next }	# off now, or already (blink phase)
	     { print }
	     END { print "at the end: " lit }' > "$OUT/faultled.lines"
expect faultled "$OUT/faultled.lines" "fault LED: errors, safe mode" || STATUS=1
exit $STATUS
