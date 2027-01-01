#!/bin/bash
#
# pinsafe (src/lua/pinsafe.lua) through whole boots with the demo on, as its owner
# meets it. QEMU has no pins, so the card's copy of pinguard.lua has a made-up
# circuit in their place (tests/host/pinsafe/circuit.lua), wired wrongly: a display
# at another address, one knob on other pins, the other's + and ground swapped, the
# MIDI LED's pin to ground. Checked: what the log, the display and
# SD:/WIRING-REPORT.txt say; that the display is used where it is; that the knob is
# found as it is turned; that the shorted pin is left alone, also after a Lua reset.
#
# Then QEMU as it is, with no pins: nothing is said of the wiring, and nothing
# fails. And with the demo off: no report, and pinsafe is not loaded.
#
# Usage: tests/run-pinsafe.sh   (after qemu/build.sh)
#
. "$(dirname "$0")/lib.sh"
STATUS=0
IMG=$OUT/sd.img

report() { mtype -i "$IMG" ::/WIRING-REPORT.txt 2>/dev/null | tr -d '\r' > "$OUT/pinsafe-report.txt"; }
boot() {	# NAME SECONDS CMDFILE
	"$TESTS/run-qemu.sh" -t "$2" "$3" >/dev/null || { echo "pinsafe: $1: the run failed" >&2; STATUS=1; }
	report
}
no() {	# LABEL FILE PATTERN: as check, but no line may match
	if grep -Eq "$3" "$2"; then
		echo "pinsafe: $1: FAILED (a line matches: $3)"; STATUS=1
	else
		echo "pinsafe: $1: as expected"
	fi
}

simulated() {	# LUA: the card's pinguard.lua reads a made-up header, wired by LUA
	{
		sed '/^return M$/d' "$REPO/src/lua/pinguard.lua"
		cat <<LUA
local circuit = require("tests.circuit").new { threshold = 1.3 }
$1
circuit:solve(100)
M.circuit, M.io = circuit, circuit.io
M.io.shorted = function(pins) return native.md_gpio_shorted(pins) end	-- (C++'s: a Lua reset keeps it)
return M
LUA
	} > "$OUT/pinguard-sim.lua"
	mcopy -o -i "$IMG" "$OUT/pinguard-sim.lua" ::/lua/pinguard.lua
	mcopy -o -i "$IMG" "$TESTS/host/pinsafe/circuit.lua" ::/lua/tests/circuit.lua
}

Knobs='controls.encoders={ { clock = 5, data = 6, switch = 13, turn = "menu" }, { clock = 12, data = 16, switch = 26, turn = "volume:4" } }'

card debug.demo=true 'display.type="hd44780"' 'hd44780.i2c_address=0x27' midi_led.pin=7 'sound.also_hdmi=false' \
	lua.watchdog_stop=0 "$Knobs"	# (the made-up circuit is slow)
simulated 'circuit:device(2, 3, 0x3F):ky040(12, 16, 26, "ground", "3.3V"):wire(7, "ground", 0)'
boot miswired 90 "$TESTS/cmd/pinsafe.cmd"
L=$OUT/pinsafe.log R=$OUT/pinsafe-report.txt
check "the shorted LED" "$L" "wiring: GPIO 7 \(pin 26\), midi_led.pin, is shorted to ground"
check "the display at another address" "$L" "Display: the settings say an LCD at 0x27, but .* answers at 0x3F"
check "it is used there" "$L" "pinsafe-check display 63"
check "the swapped knob" "$L" "Volume knob: its \+ and GND wires are swapped"
check "the small display says it" "$L" "pinsafe-check lcd (Display|Volume knob|LED|Menu knob|Sound|MIDI IN)"
check "the knob found where it is" "$L" "Menu knob: it is wired to GPIO 22 \(pin 15\) and GPIO 23 \(pin 16\)"
check "it is only said: the settings' pins stay" "$L" "pinsafe-check knob 5 6"
check "the report: a line to copy" "$R" "^ +hd44780.i2c_address = 0x3F"
check "the report: the knob" "$R" "clock = 22, data = 23"
check "the report: the header" "$R" "GPIO 5 29 \| 30 ground"
check "it ends when told" "$L" "pinsafe-check running false"
check "the shorted pin: C++ does not drive it" "$L" "pinsafe-check driven 0"
check "the shorted pin: nor after a Lua reset" "$L" "pinsafe-check after reset nil shorted"
no "no error" "$L" "lua: fault:|panic|assert"

# The walkthrough: keeps what it found in minidexed.lua, and turns itself off; the next
# start is a normal one
card debug.walkthrough=true 'display.type="hd44780"' 'hd44780.i2c_address=0x27' midi_led.pin=7 'sound.also_hdmi=false' \
	lua.watchdog_stop=0 "$Knobs"	# (sound.device null: a real one hangs QEMU, so the sound is not asked of)
mtype -i "$IMG" ::/minidexed.lua > "$OUT/pinsafe-before.lua"
simulated 'circuit:device(2, 3, 0x3F):ky040(5, 6, 13, "3.3V", "ground"):ky040(12, 16, 26, "3.3V", "ground")'
boot walk 120 "$TESTS/cmd/pinsafe-walk.cmd"
L=$OUT/pinsafe-walk.log
mtype -i "$IMG" ::/minidexed.lua > "$OUT/pinsafe-after.lua"
check "walk: the small display, with no welcome over it" "$L" "walk-check lcd true"
check "walk: the display, answered by the knob" "$L" "walkthrough: Display: works"
check "walk: how it ended, on the small display" "$L" "walk-check end true"
check "walk: the knob" "$L" "walkthrough: Menu knob: works: it turns, and its switch works"
check "walk: the swapped knob" "$L" "walkthrough: Volume knob: works: it turned the wrong way"
check "walk: USB MIDI" "$L" "walkthrough: USB MIDI: works"
check "walk: the LED, answered by a note" "$L" "walkthrough: MIDI LED: works: it works, the other way round"
check "walk: the end" "$L" "walkthrough: ended: all tried"
check "walk: used at once" "$L" "walk-check now 16 true"
check "walk: the report" "$R" "^TRIED WITH YOU"
check "walk: kept: the display" "$OUT/pinsafe-after.lua" "^hd44780.i2c_address = 63"
check "walk: kept: the LED" "$OUT/pinsafe-after.lua" "^midi_led.active_low = true"
check "walk: kept: not again" "$OUT/pinsafe-after.lua" "^debug.walkthrough = false"
no "walk: no error" "$L" "lua: fault:|panic|assert"
mtype -i "$IMG" ::/minidexed.before.lua | cmp -s - "$OUT/pinsafe-before.lua" && echo "pinsafe: walk: the file as it was: as expected" ||
	{ echo "pinsafe: walk: the file as it was: FAILED"; STATUS=1; }
boot off 60 "$TESTS/cmd/pinsafe-off.cmd"
check "after the walk: a normal start" "$OUT/pinsafe-off.log" "pinsafe-check loaded nil"
no "after the walk: no problem with the settings" "$OUT/pinsafe-off.log" "minidexed.lua: .*(not|cannot)"

card debug.demo=true
boot plain 90 "$TESTS/cmd/pinsafe-plain.cmd"
L=$OUT/pinsafe-plain.log
check "no pins: said so" "$L" "Wiring: not looked at"
check "no pins: a report all the same" "$R" "^WRONG[|]^ALSO"
no "no pins: nothing on a knob" "$R" "[kK]nob"
no "no pins: no error" "$L" "lua: fault:|panic|assert"

card
boot off 60 "$TESTS/cmd/pinsafe-off.cmd"
check "the demo off: not loaded" "$OUT/pinsafe-off.log" "pinsafe-check loaded nil"
no "the demo off: no report" "$R" "."

card	# back to the default settings
exit $STATUS
