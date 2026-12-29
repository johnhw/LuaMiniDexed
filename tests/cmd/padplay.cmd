# A game pad with no set-up plays (tests/run-panel.sh; tests/hostkernel/usbpad.cpp): the chord, the stick, the triggers,
# and nothing is left of them once it is pulled out, at a panic, at another performance, or after a reset
wait until 9000 require('main').settled
lua s, m = require("synth"), require("modmatrix")
lua function voices() local n = 0 for tg = 1, s.tg_count() do n = n + select(2, s.voice_count(tg)) end return n end
lua function now(what) print("padplay-check " .. what, voices(), m.value("mod_wheel"), m.value("cc64"), m.value("pitch_bend") > 0, m.value("aftertouch")) end
lua s.set(1, "channel", 1)
lua require("display").dismiss()
pad on
wait 300
lua print("padplay-check told " .. table.concat({ require("menu").shown_text() }, "|"))
pad +x left_x=1 left_y=1 lt=1 rt=1
wait 300
lua now "held"
pad off
wait 2500
lua now "pulled"
pad on
wait 100
pad +x left_x=1 left_y=1 lt=1 rt=1
wait 300
pad start
wait 300
lua now "panic"
pad -x left_x=0 left_y=0 lt=0 rt=0
wait 100
pad +x left_x=1 left_y=1 lt=1 rt=1
wait 300
lua was = require("performance").current()
pad rb
wait until 9000 require('performance').current() ~= was
wait until 9000 not require('performance').busy()
wait 2500
lua now "performance"
pad -x left_x=0 left_y=0 lt=0 rt=0
pad +x lt=1
wait 200
pad x
pad lt=0
wait 2500
lua now "let-go"
pad +x lt=1
wait 200
pad back +back start
wait 3000
wait until 9000 require('main').settled
lua s, m = require("synth"), require("modmatrix")
lua n = 0 for tg = 1, s.tg_count() do n = n + select(2, s.voice_count(tg)) end
lua print("padplay-check reset", n, m.value("cc64"))
quit 0
