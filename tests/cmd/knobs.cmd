wait until 10000 require("main").settled
wait 50
trace synth on
lua menu = require "menu"; cut = require("targets").find("tg1.cutoff")
lua function show(what) local it, e = menu.current(); print(("-- %s: %s %s, cutoff %d"):format(what, it and it.name or "-", e and "(editing)" or "(highlighted)", cut.get(1))) end
lua show("at boot")
echo -- goto:/TG1/Detune (MIDI button CC 23)
midi bf 17 7f
wait 100
midi bf 17 00
wait 300
lua show("goto")
echo -- the move knob: two items on, Cutoff, shown at once
encoder 1 cw 2
lua show("move cw")
echo -- the value knob: Cutoff down 3
encoder 2 ccw 3
lua show("value ccw 3")
echo -- the move knob: back three items
encoder 1 ccw 3
lua show("move ccw 3")
echo -- back to the list, then the move knob: the item before highlighted, not opened
menu back
encoder 1 ccw
lua show("list, move ccw")
echo -- the value knob on Filter (a submenu): nothing
lua menu.go("/TG1")
lua for _ = 1, 99 do if menu.current().name == "Filter" then break end menu.event("up") end
lua show("Filter highlighted")
encoder 2 cw
lua show("value cw")
echo -- the value knob on Resonance highlighted: opened and changed
encoder 1 ccw
encoder 2 cw 2
lua show("value cw 2")
echo -- goto with spaces (CC 24): /TG1/Note Limits
midi bf 18 7f
wait 100
midi bf 18 00
wait 300
lua show("goto Note Limits")
echo -- goto a path that is not there (CC 25)
midi bf 19 7f
wait 100
midi bf 19 00
wait 300
lua show("goto missing")
trace synth off
quit 0
