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
echo -- a recording's save: lit until it is done, longer than a flash
lua require'native'.md_midi_led(13, 1, 0)
lua R = require'record'; local c = require'util'.copy(require'config'.current.record); c.mode, c.seconds, c.target, c.naming = 'loop', 3, 'SD:', 'basic'; R.configure({ record = c })
wait 1500
lua SAVES, DARK = 0, 0; require'sched'.every(1, function() if R.status().state == 'saving' then SAVES = SAVES + 1; if require'gpio'.read(13) == 0 then DARK = DARK + 1 end end end); print('save', (R.save()))
wait until 20000 R.status().state ~= 'saving'
wait 100
lua print('saved: LED seen', SAVES > 0, 'dark', DARK, 'now', require'gpio'.read(13))
lua R.configure(require'config'.current); R = nil
trace gpio off
quit 0
