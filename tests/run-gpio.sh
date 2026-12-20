#!/bin/bash
#
# GPIO from Lua and the MIDI LED (tests/cmd/gpio.cmd): GPIO writes read
# back, and the LED flashes for a MIDI message (not for the clock or
# active sensing), active high or low, and stops when its pin is 0. The
# "gpio" trace lines are compared with tests/expected/gpio.gz.
#
# The controls (tests/cmd/controls.cmd), with midi.cc buttons bound to
# actions (CCs on channel 16; QEMU has no GPIO input), and
# controls.encoders fed levels by md_test_control_encoder: a click, a
# long press, a double click, a detent run their actions; System Reset
# unmutes.
# Their "synth" trace lines (mute, tune_offset, master_volume_change) and
# the actions' log lines
# are compared with tests/expected/controls.gz.
#
# The two-knob example script (tests/cmd/knobs.cmd): see below.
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
midi.cc[20] = { click = "mute" }
midi.cc[21] = { long_press = "tune_up:7" }
midi.cc[22] = { double_click = "tune_reset", click = "no_such_action" }
controls.encoders = {
	{ clock = 17, data = 27, switch = 22, turn = "volume:4", click = "mute" },
	{ clock = 5, data = 6, turn = "tune", resolution = "half" },
}
LUA
mcopy -o -i "$OUT/sd.img" "$OUT/controls-minidexed.lua" ::/minidexed.lua
"$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/controls.cmd" >/dev/null || STATUS=1
mcopy -o -i "$OUT/sd.img" "$OUT/minidexed.lua" ::/minidexed.lua	# back
grep -a "trace: synth \(mute\|tune_offset\|master_volume_change\)\|trace: gpio encoder\|lua: ui: \|lua: controls: \|lua: -- " "$OUT/controls.log" |
	sed 's/^.*\(trace: \|lua: \)/\1/' | tr -d '\r' > "$OUT/controls.lines"
expect controls "$OUT/controls.lines" "controls: buttons bound to actions" || STATUS=1
# The two-knob example (examples/scripts/twoknobs.lua, tests/cmd/knobs.cmd):
# one encoder moves through the menu items, the other changes the value
# shown; goto:PATH actions on MIDI buttons. menu.current() and the TG 1
# cutoff are printed after each step, and compared with
# tests/expected/knobs.gz.
cat "$OUT/minidexed.lua" - > "$OUT/knobs-minidexed.lua" <<'LUA'
controls.midi_channel = 16
display.type = "none"
midi.cc[23] = { click = "goto:/TG1/Detune" }
midi.cc[24] = { click = "goto:/TG1/Note Limits" }
midi.cc[25] = { click = "goto:/TG1/No Such Item" }
controls.encoders = {
	{ clock = 17, data = 27, switch = 22, turn = "knob_move", click = "select", long_press = "back" },
	{ clock = 5, data = 6, turn = "knob_value" },
}
LUA
mcopy -o -i "$OUT/sd.img" "$OUT/knobs-minidexed.lua" ::/minidexed.lua
mmd -i "$OUT/sd.img" ::/lua/scripts 2>/dev/null
mcopy -o -i "$OUT/sd.img" "$REPO/examples/scripts/twoknobs.lua" ::/lua/scripts/twoknobs.lua
"$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/knobs.cmd" >/dev/null || STATUS=1
mdel -i "$OUT/sd.img" ::/lua/scripts/twoknobs.lua
mcopy -o -i "$OUT/sd.img" "$OUT/minidexed.lua" ::/minidexed.lua	# back
grep -a "trace: synth \|lua: -- \|lua: goto\|lua: ui: \|lua: controls: \|lua: scripts" "$OUT/knobs.log" |
	sed 's/^.*\(trace: \|lua: \)/\1/' | tr -d '\r' > "$OUT/knobs.lines"
expect knobs "$OUT/knobs.lines" "knobs: two encoders and goto" || STATUS=1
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
