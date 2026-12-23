wait 1500
trace synth on
lua n = require "native"
echo -- CC 20 click: mute
midi bf 14 7f
wait 100
midi bf 14 00
wait 300
echo -- System Reset: unmuted
midi ff
wait 100
echo -- CC 21 held: tune_up:7
midi bf 15 7f
wait 900
midi bf 15 00
wait 300
echo -- CC 21 clicked: no action bound
midi bf 15 7f
wait 100
midi bf 15 00
wait 300
echo -- CC 22 double click: tune_reset; click: an unknown action
midi bf 16 7f
wait 60
midi bf 16 00
wait 60
midi bf 16 7f
wait 60
midi bf 16 00
wait 600
midi bf 16 7f
wait 60
midi bf 16 00
wait 600
echo -- encoder 1 (volume:4): one detent clockwise, one back, a bounce
lua n.md_master_volume(64 / 127)
lua n.test.md_test_control_encoder(1, 1, 1); n.test.md_test_control_encoder(2, 1, 1)	-- at rest (QEMU pins read low)
lua for _, l in ipairs { 1, 0, 2, 3 } do n.test.md_test_control_encoder(1, math.floor(l / 2), l % 2) end
wait 300
lua for _, l in ipairs { 2, 0, 1, 3 } do n.test.md_test_control_encoder(1, math.floor(l / 2), l % 2) end
wait 300
lua for _, l in ipairs { 1, 3, 1, 3 } do n.test.md_test_control_encoder(1, math.floor(l / 2), l % 2) end
wait 300
echo -- a transition missed (a late interrupt): still a detent, and so are the next one and the one back
lua for _, l in ipairs { 1, 2, 3 } do n.test.md_test_control_encoder(1, math.floor(l / 2), l % 2) end
wait 300
lua for _, l in ipairs { 1, 0, 2, 3 } do n.test.md_test_control_encoder(1, math.floor(l / 2), l % 2) end
wait 300
lua for _, l in ipairs { 2, 0, 1, 3 } do n.test.md_test_control_encoder(1, math.floor(l / 2), l % 2) end
wait 300
echo -- encoder 2 (tune, half steps): two detents counterclockwise
lua for _, l in ipairs { 2, 0, 1, 3 } do n.test.md_test_control_encoder(2, math.floor(l / 2), l % 2) end
wait 300
echo -- no encoder in slot 8: nothing
lua n.test.md_test_control_encoder(8, 0, 0)
wait 300
trace synth off
quit 0
