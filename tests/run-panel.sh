#!/bin/bash
#
# The host kernel's panel (tests/hostkernel/panel.cpp, which tests/hostkernel/sim.sh uses): on the test card
# with the release's knobs and LCD (hwconfig/luaminidexed.lua's), keys that turn the menu knob and click it
# reach the menu through the encoder's interrupts and the button's pin; the LCD, decoded from the bytes its
# driver sends on I2C, is drawn; a note from the keyboard comes in on serial MIDI and is heard in the WAV file.
# The host kernel's only (tests/run-all.sh --host panel): QEMU has no panel.
#
# Usage: tests/run-all.sh --host panel
#
. "$(dirname "$0")/lib.sh"
[ -n "$HOST_CARD" ] || { echo "panel: the host kernel's only (tests/run-all.sh --host panel)" >&2; exit 1; }

STATUS=0
card
HOST_PANEL=1 HOST_WAV=$OUT/panel.wav RUN_OPTS="-a trace=2" with_settings panel "$TESTS/cmd/panel.cmd" <<'SETTINGS' || STATUS=1
display.type = "hd44780"
hd44780.i2c_address = 0x27
controls.encoders = { { clock = 5, data = 6, switch = 13, turn = "menu", click = "select", double_click = "home", long_press = "back" }, { clock = 12, data = 16, switch = 26, turn = "volume:4", click = "mute" } }
SETTINGS
LOG=$OUT/panel.log
check "the menu, by the knob" "$LOG" "panel-check menu Effects\|\|[A-Z][a-z]"
check "the LCD, drawn" "$LOG" "^│         Effects│$"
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
exit $STATUS
