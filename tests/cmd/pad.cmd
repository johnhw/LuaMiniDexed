# The simulated Pi's game pad (tests/run-panel.sh; tests/hostkernel/usbpad.cpp): Circle's Xbox 360 driver, the menus,
# a note, a stick on a mod route; pulled out with a button down; put back after a reset. X is note 60 (run-panel.sh)
wait until 9000 require('main').settled
pad on
wait 100
pad down down a
wait 400
lua print("pad-check menu " .. table.concat({ require("menu").shown_text() }, "|"))
lua m, g = require("modmatrix"), require("gamepad")
lua m.set { routes = { { source = "pad1_right_y", target = "cutoff", depth = -40, tg = 1 } } }
lua function moved() for _, x in ipairs(m.targets()) do if x[1] == "cutoff" then return x[3] - x[4] end end end
pad right_y=1 +x
wait 200
lua print("pad-check held", g.value(1, "x"), g.value(1, "right_y"), moved(), select(2, require("synth").voice_count(1)))
pad off
wait 3000
lua print("pad-check pulled", #g.pads(), moved(), select(2, require("synth").voice_count(1)))
pad a
pad on
wait 100
lua print("pad-check back", #g.pads(), g.value(1, "x"), g.rumble(1, 1))
reset
wait until 9000 require('main').settled
pad +lt
wait 100
lua print("pad-check reset", require("gamepad").value(1, "lt"))
pad lt=2
wait 100
quit 0
