# tests/run-pinsafe.sh: the walk
wait until 9000 require("main").settled
lua require("menu").welcome("LuaMiniDexed")
wait until 9000 require("pinsafe.guide").running()
lua C = require("pinguard").circuit function low(p, on) if on then C:wire(p, "ground", 0) else for i = #C.resistors, 1, -1 do if C.resistors[i][1] == p and C.resistors[i][2] == "ground" then table.remove(C.resistors, i) end end end C:solve(1000) end
lua feed = require("native").test.md_test_control_encoder function turn(slot, n, right) for _ = 1, n do for _, l in ipairs(right and { 1, 0, 2, 3 } or { 2, 0, 1, 3 }) do feed(slot, math.floor(l / 2), l % 2) end end end feed(1, 1, 1) feed(2, 1, 1)
lua function at(text) local a, b, c = require("menu").message_text() return not require("display").welcome_lines() and (a == text or b == text or c == text) end
lua C.pulls[13], C.pulls[26] = 1, 1 C:solve(1000)
wait until 5000 at("Turn right >>")
lua print("walk-check lcd " .. tostring(at("Menu knob")))
wait 500
lua turn(1, 5, true)
wait 300
lua low(13, true)
wait 200
lua low(13, false)
wait until 5000 at("Volume knob")
wait 300
lua turn(2, 5)
wait 1700
lua turn(2, 5)
wait 300
lua low(26, true)
wait 200
lua low(26, false)
wait until 5000 at("Is this clear?")
wait 1000
lua turn(1, 1, true)
wait until 1000 at("Try again")
lua turn(1, 1)
wait until 1000 at("It works")
lua low(13, true)
wait 200
lua low(13, false)
wait until 5000 at("USB MIDI")
wait 200
midi 90 3C 64
midi 80 3C 40
wait until 5000 at("MIDI LED:")
wait 1000
n
wait 200
midi 90 30 64
midi 80 30 40
midi 90 30 64
midi 80 30 40
midi 90 30 64
midi 80 30 40
wait until 5000 at("Keep all this?")
wait 1000
y
wait until 3000 at("All done: play!")
lua print("walk-check end " .. tostring(at("Kept")))
wait until 8000 not require('pinsafe.guide').running()
wait 7000
lua local c = require("config").current print("walk-check now " .. c.controls.encoders[2].clock .. " " .. tostring(c.midi_led.active_low) .. " " .. tostring(c.debug.walkthrough))
pinsafe off
wait 500
quit
