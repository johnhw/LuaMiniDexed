wait 1500
trace synth on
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
trace synth off
quit 0
