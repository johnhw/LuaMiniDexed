# A knob turned on pins that nothing uses, on the made-up circuit (tests/run-pinsafe.sh)
wait until 20000 require('main').settled
wait 3000
lua print("pinsafe-check display " .. require("config").current.hd44780.i2c_address)
lua print("pinsafe-check lcd " .. tostring((require("menu").message_text())))
lua P = require("pinguard") function low(p, on) local c = P.circuit if on then c:wire(p, "ground", 0) else for i = #c.resistors, 1, -1 do if c.resistors[i][1] == p then table.remove(c.resistors, i) end end end c:solve(1000) end
lua step = 0 T = require("sched").every(15, function() local s = step % 4 if s == 0 then low(22, true) elseif s == 1 then low(23, true) elseif s == 2 then low(22, false) else low(23, false) end step = step + 1 if step == 32 then T:cancel() end end)
wait until 15000 require('ui').encoder_seen(1) ~= nil and require('config').current.controls.encoders[1].clock == 22
wait 1500
lua f = require("native").test.md_test_control_encoder for _, l in ipairs { 3, 1, 0, 2, 3 } do f(1, math.floor(l / 2), l % 2) end
wait 700
lua e = require("config").current.controls.encoders[1] print("pinsafe-check knob " .. e.clock .. " " .. e.data .. " turned " .. tostring(require("ui").encoder_seen(1)))
pinsafe
wait 7000
pinsafe off
lua print("pinsafe-check running " .. tostring(require("pinsafe").running()))
lua print("pinsafe-check driven " .. require("native").md_gpio_write(7, 1))
reset
wait until 30000 require('main').settled
lua print("pinsafe-check after reset " .. tostring(require("config").current.midi_led.pin) .. " " .. tostring(require("config").pins_bad[7]))
wait 500
quit
