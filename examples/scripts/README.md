# MiniDexed user scripts

A user script is a Lua file that hooks into MiniDexed while it runs: it can change or
consume incoming MIDI, add menu items, add keys to performance files, react to button
events, or run code on every main-loop pass.

## Loading a script

- **From the SD card:** put `NAME.lua` in `SD:/lua/scripts/`. Every script there loads at
  boot, in name order (use `10-first.lua`, `20-second.lua` to set the order). Set
  `lua.scripts = false` in `minidexed.lua` to stop this.
- **Over MIDI, at run time:** `tools/lua-sysex.py` turns a file into SysEx messages.
  - `--port NAME` sends them through python-mido and checks the answer to each one.
  - `-o FILE.syx` writes a file for any SysEx tool, e.g. `amidi -p hw:1 -s FILE.syx -i 20`.

  `--store` also writes the script to `SD:/lua/scripts/`, so it loads at every boot.
  `tools/lua-sysex.py unload NAME [--delete]` removes it again. Set `lua.script_sysex = false`
  to refuse scripts over MIDI. Network MIDI (RTP-MIDI, UDP) is refused unless
  `lua.script_sysex_network = true`.
- **From the serial console:** `script` lists the scripts. `script load NAME`,
  `script unload NAME`, `script delete NAME` and `script reload` manage them. `hooks`
  lists the handlers in use.

Loading a script with the name of a loaded one replaces it. A script that fails while
loading is logged and skipped, and nothing it hooked in stays.

## Writing a script

A script runs once when it loads, and hooks itself in with `hooks.on`. Every hook added
while it loads belongs to it and is removed when it is unloaded. It may return a table with
an `unload` function, which is called first.

```lua
local hooks = require "hooks"

-- Drop every note below middle C
hooks.on("midi.note_on", function(channel, note, velocity, msg)
  if note < 60 then return true end  -- true: used up, nothing plays it
end)
```

A handler that raises an error is logged and removed. The other handlers and the built-in
MIDI handling go on.

The hook points and their arguments are listed at the top of `src/lua/hooks.lua`. In
short:

| Point | Called with | A true result |
|---|---|---|
| `midi.in` | every message: device, data, length, cable | uses it up |
| `midi.note_on`, `midi.note_off`, `midi.cc`, `midi.program`, `midi.pitch_bend`, `midi.aftertouch`, `midi.poly_aftertouch`, `midi.sysex`, `midi.system` | by message type | uses it up |
| `midi.after` | a message after the built-in handling | – |
| `midi.out` | a message Lua sends | drops it |
| `ui.event` | a menu event name (`select`, `up`, `press_up`, ...) from the controls | uses it up |
| `menu.build` | the menus, to add items (`menu.value_item`) | – |
| `display.draw` | the rows about to be shown and the width: change any, fill rows 3 on | – |
| `keys` | a USB PC keyboard's key report: modifiers, then the keys down | uses it up |
| `performance.load`, `performance.applied`, `performance.save` | the performance's settings; scripts save their own data in `extra` (`performance.save`) and read it back from `perf.scripts` | – |
| `tick` | every main-loop pass | – |
| `tempo.start`, `tempo.stop`, `tempo.continue` | the transport | – |
| `screen.layout` | the HDMI screen laid out: draw what the script keeps on its background | – |
| `print` | a line printed (the screen's Lua console shows them) | – |

Some tips:
- **Changing a message:** a MIDI handler may change the message's bytes in place
  (`msg.data[1] = note + 12`).
- **Making notes:** `require("midi").note_on(ch, note, vel)`, `note_off(ch, note)` and
  `control(ch, cc, value)` play a message as if it were received, without the hooks
  (channels 1-16; `midi.play(status, d1, d2)` takes the message's bytes).
- **Order:** `hooks.on(point, fn, { order = -10 })` runs a handler before the others
  (default 0).

The rest of MiniDexed is open to scripts too, through its modules: `synth`, `performance`,
`menu`, `midi`, `config.current`, and others.

`transpose.lua` here is a complete example: it transposes the notes, keeps note offs
matched to their note ons, adds a menu item and releases its notes when it is unloaded.

The other examples:

| Script | Does |
|---|---|
| `transpose.lua` | Transposes every note (menu: Transpose) |
| `spread.lua` | Copies a reference TG to the TGs after it, detuned and panned either side (menu: Spread) |
| `autochord.lua` | Each key plays a chord: major, minor, 7th...; Chord Hold keeps it after the key is let go (menu: Chord, Chord Hold) |
| `arpeggio.lua` | A basic arpeggiator: up, down, up/down, random, played; tempo, steps, octaves, gate, hold (menu: Arpeggio) |
| `morph.lua` | Blends a TG's voice from voice A to voice B while it plays, by menu, CC or encoder; Vary makes repeatable variations (menu: Morph) |
| `scenes.lua` | Four scenes of the mix (TG levels, pans, filters, sends, the effects); going to one glides there; a CC crossfades scenes 1 and 2 (menu: Scenes) |
| `setlist.lua` | A gig's performances in order (`SD:/setlist.lua`), stepped with a footswitch: `song_next`, `song_prev` (menu: Set List) |
| `looper.lua` | A phrase looper in time with the tempo: record, play, overdub, stop, clear, from one button (menu: Looper) |
| `twoknobs.lua` | Two encoders: one moves through the menu items, the other changes the value shown |
| `mpe.lua` | MPE-style expression: each channel's pitch bend and pressure bend and swell only its own notes (TGs on Omni) |
| `hdmistatus.lua` | The HDMI screen in framed panes: the log, Lua's lines, and a status pane of the performance, the volume and each TG's voice and notes; laid out again when the margins change (on a screen too small for it, it says why and stops) |
| `hdmilayout.lua` | The default dashboard (`screen.dashboard`): the HDMI screen as panels (`panels.lua`): audio (MIDI channels, inputs, meters, volume, outputs, effects), the OSC and MIDI messages, the synth (the performance, the tempo, the TGs in use of all, a table of the TGs paged by itself or with Alt+Page Up/Down), the menu, stats (with a heart that beats with the tempo), network, configuration, the Lua console (F12), the 88 keys (every TG's notes) and the log, coloured by each panel's role in a theme (`lua/themes.lua`); sized by weights, so it fits any screen; copy and rearrange it to make your own |

Most save their settings with the performance (the looper's loop and the set list's place are not saved).
