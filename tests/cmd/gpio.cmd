wait 1500
trace gpio on
lua local g = require'gpio'; print('write', g.write(26, 1), g.read(26), g.write(26, 0), g.read(26), g.read(60))
lua require'native'.md_midi_led(13, 30, 0)
midi f8
midi fe
echo -- a clock and active sensing: no flash
wait 100
midi 90 3c 64
midi 80 3c 00
wait 100
echo -- low: lit when low
lua require'native'.md_midi_led(13, 30, 1)
midi b0 07 64
wait 100
lua require'native'.md_midi_led(0, 30, 0)
midi 90 3c 64
midi 80 3c 00
wait 100
trace gpio off
quit 0
