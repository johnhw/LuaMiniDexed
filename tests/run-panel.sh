#!/bin/bash
# Suite: host only
#
# The host kernel's panel (tests/hostkernel/panel.cpp, which tests/hostkernel/sim.sh uses): on the test card
# with the release's knobs and LCD (hwconfig/luaminidexed.lua's), keys that turn the menu knob and click it
# reach the menu through the encoder's interrupts and the button's pin; the LCD, decoded from the bytes its
# driver sends on I2C, is drawn; a long press of the volume knob is a panic; a note from the keyboard comes in on serial MIDI and is heard in the WAV file.
# Then its game pad (usbpad.cpp), as a second run: plugged in, the menus, a note, a stick; pulled out with a button down;
# and as a third, with no set-up: the chord, the stick and the triggers, and what ends them.
# The host kernel's only (tests/run-all.sh --host panel): QEMU has no panel.
#
# Usage: tests/run-all.sh --host panel
#
. "$(dirname "$0")/lib.sh"
[ -n "$HOST_CARD" ] || { echo "panel: the host kernel's only (tests/run-all.sh --host panel)" >&2; exit 1; }

STATUS=0
card
HOST_PANEL=1 HOST_WAV=$OUT/panel.wav RUN_OPTS="-a trace=2" with_settings panel "$TESTS/cmd/panel.cmd" <<SETTINGS || STATUS=1
display.type = "hd44780"
hd44780.i2c_address = 0x27
$(grep '^controls.encoders' "$REPO/hwconfig/luaminidexed.lua")
SETTINGS
LOG=$OUT/panel.log
check "the menu, by the knob" "$LOG" "panel-check menu Effects\|\|[A-Z][a-z]"
check "the LCD, drawn" "$LOG" "^│         Effects│$"
check "a long press of the volume knob: a panic" "$LOG" "^│ All notes off  │$"
check "the note, on serial MIDI" "$LOG" "trace: midi ttyS1 0 90 3C 64"
if python3 -c "
import array, sys, wave
w = wave.open(sys.argv[1])
a = array.array('h', w.readframes(w.getnframes()))
sys.exit(not (w.getframerate() == 48000 and w.getnframes() > 48000 and max(map(abs, a)) > 0))	# (the test card's voice is quiet: any sound)" "$OUT/panel.wav"; then
	echo "panel: the sound, in the WAV: as expected"
else
	echo "panel: the sound, in the WAV: FAILED (silent, or too short: $OUT/panel.wav)"
	STATUS=1
fi

HOST_PANEL=1 RUN_OPTS="-a trace=2" with_settings pad "$TESTS/cmd/pad.cmd" <<SETTINGS || STATUS=1
display.type = "hd44780"
hd44780.i2c_address = 0x27
gamepad.bindings = { x = "note:60" }
SETTINGS
LOG=$OUT/pad.log
check "a pad plugged in is found" "$LOG" "pad 1: 045e:028e"
check "the menus, by the pad" "$LOG" "pad-check menu Effects\|\|[A-Z][a-z]"
check "a button's note and a stick on a route" "$LOG" "pad-check held	1	1	-40	1"
check "pulled out: the note ends, the route is at rest" "$LOG" "pad-check pulled	0	0	0"
check "  (its note off)" "$LOG" "trace: midi upad1 0 80 3C"
check "with none, a button is refused" "$LOG" "pad: it is not plugged in"
check "plugged in again: nothing held, and it rumbles" "$LOG" "pad-check back	1	0	true"
check "after a reset it is there" "$LOG" "pad-check reset	1"
check "what a pad cannot do is refused" "$LOG" "lt: not on, off"

HOST_PANEL=1 RUN_OPTS="-a trace=2" with_settings padplay "$TESTS/cmd/padplay.cmd" <<SETTINGS || STATUS=1
display.type = "hd44780"
hd44780.i2c_address = 0x27
SETTINGS
LOG=$OUT/padplay.log
check "with no set-up: the display says that it plays" "$LOG" "padplay-check told Game pad\|\|X plays a chord"
check "  (on 16 columns)" "$LOG" "^│ X plays a chord│$"
check "the chord, the stick and the triggers" "$LOG" "padplay-check held	[1-9][0-9]*	1	1	true	1$"
for how in pulled panic performance let-go; do
	check "$how: nothing is left" "$LOG" "padplay-check $how	0	0	0	false	0$"
done
check "Back and Start: a reset, and nothing is left" "$LOG" "padplay-check reset	0	0$"
# Two independent views, the second spanning two backpacks. Inspect the
# RAM with the ordinary I2C API as well as what the panel draws from it.
HOST_PANEL=1 HOST_I2C="lcd:27 seven:70 alpha:71 alpha:72" with_settings segments "$TESTS/cmd/segments.cmd" <<SETTINGS || STATUS=1
display.type = "hd44780"
hd44780.i2c_address = 0x27
display.segments = { { mode = "tg", zeros = true }, { address = 0x71, digits = 8, kind = "alpha", brightness = 9 } }
SETTINGS
LOG=$OUT/segments.log
check "automatic TG" "$LOG" "seg-auto 63,0,63,0,0,0,63,0,6,0"
check "unpopulated address" "$LOG" "seg-absent nil"
check "point and colon" "$LOG" "seg-ram 112 6,0,219,0,2,0,79,0,102,0"
check "left quad" "$LOG" "seg-ram 113 247,0,143,18,57,0,15,18,0,0"
check "right quad" "$LOG" "seg-ram 114 6,0,219,0,143,0,230,0,0,0"
check "drawing the lit board" "$LOG" "HT16K33 0x71 alpha brightness 9$"
check "seven: upper colon dot and bars" "$LOG" "^│    │     │ [.]    │ │   │ │$"
check "seven: decimal point" "$LOG" "^│       ─── [.]  ───        │$"
check "alpha: upper diagonals" "$LOG" "^│ ╲ ╱               ╲ ╱  │$"
check "alpha: lower diagonals" "$LOG" "^│ ╱ ╲               ╱ ╲  │$"
check "alpha: decimal point" "$LOG" "^│     [.]                  │$"
check "automatic TG after release" "$LOG" "seg-back 63,0,63,0,0,0,63,0,6,0"
exit $STATUS
