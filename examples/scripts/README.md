# Example scripts

Add chords, an arpeggio, a looper or a set list to your instrument. The
scripts below ship in `lua/library/` on the release card and include
instructions at the top of each Lua file.

## Loading a script

To try a bundled script with a sound, open **Performance → Scripts**,
find the script and set it to **On**. Its controls usually appear near
the end of the top menu. Try the script before you save. For example,
open **Arpeggio**, pick **Mode → Up** and hold a chord. Save the performance
to recall the same script with it.

**On** is for that performance: the next one that was not saved with the script turns it off. For one that is
to be there whatever plays, such as `setlist`, choose **Always**: the box remembers it, over a restart too. (A script of your own that is not for the
menu goes into `lua/scripts/`: all of those load at the start.)

You can also load scripts in these ways:

- **From the SD card:** put `NAME.lua` in `SD:/lua/scripts/`. Every script there loads at
  boot, in name order (use `10-first.lua`, `20-second.lua` to set the order). Set
  `lua.scripts = false` in `minidexed.lua` to stop this.
- **Over MIDI, at run time:** [`tools/lua-sysex.py`](../../tools/lua-sysex.py) turns a file into SysEx messages.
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

The hook points, their arguments and what a true result means are listed in
[Hook points](../../docs/using_lua.md#hook-points).

When adapting the examples, check which kinds of MIDI events they handle.

- **Changing a message:** a MIDI handler may change the message's bytes in place
  (`msg.data[1] = note + 12`).
- **Making notes:** `require("midi").note_on(ch, note, vel)`, `note_off(ch, note)` and
  `control(ch, cc, value)` play a message as if it were received, without the hooks
  (channels 1-16; `midi.play(status, d1, d2)` takes the message's bytes).
- **Order:** `hooks.on(point, fn, { order = -10 })` runs a handler before the others
  (default 0).

The rest of MiniDexed is open to scripts too, through its modules: `synth`, `performance`,
`menu`, `midi`, `config.current`, and others.

[`transpose.lua`](transpose.lua) here is a complete example: it transposes the notes, keeps note offs
matched to their note ons, adds a menu item and releases its notes when it is unloaded.

The other examples:

| Script | Does |
|---|---|
| [`transpose.lua`](transpose.lua) | Transposes every note (menu: Transpose) |
| [`spread.lua`](spread.lua) | Copies a reference TG to the TGs after it, detuned and panned either side (menu: Spread) |
| [`autochord.lua`](autochord.lua) | Each key plays a chord: major, minor, 7th...; Chord Hold keeps it after the key is let go (menu: Chord, Chord Hold) |
| [`chords.lua`](chords.lua) | A chord player: thirty chords, or each key's chord in a key and scale (Diatonic); inversions, or Smooth (the inversion nearest the chord before); close, drop 2, drop 3 or open voicing; a bass note; strum up, down or alternating; Hold (menu: Chords) |
| [`arpeggio.lua`](arpeggio.lua) | A basic arpeggiator, on as it is loaded: up, down, up/down, random, played; the keys of all channels or one; tempo, steps, octaves, gate, hold; the chord itself on a channel of its own, for a bass or a pad under it; a sequencer's Stop stops it (menu: Arpeggio) |
| [`chiptune.lua`](chiptune.lua) | What old home computers' tunes did to a note: a chord on one voice, its pitch jumping through the keys held (or a chord for each key) 50 times a second, over up to three octaves; ornaments as a note begins, one for hard notes ("kabloop"); slides up to, down to or off the notes held, by the actions `slide_up`, `slide_down`, `slide_fall`; vibrato that begins late; stutter; echoes (menu: Chiptune) |
| [`morph.lua`](morph.lua) | Blends a TG's voice from voice A to voice B while it plays, by menu, CC or encoder; Vary makes repeatable variations (menu: Morph) |
| [`scenes.lua`](scenes.lua) | Four scenes of the mix (TG levels, pans, filters, sends, the effects); going to one glides there; a CC crossfades scenes 1 and 2 (menu: Scenes) |
| [`setlist.lua`](setlist.lua) | A gig's performances in order (`SD:/setlist.lua`), stepped with a footswitch: `song_next`, `song_prev`; it keeps its place over a restart, and follows a program change (menu: Set List). Performance > Add to Set List puts what plays at the list's end (`song_add`) |
| [`showcase.lua`](showcase.lua) | Plays a phrase in each performance of bank 126, [Showcase](../performances/README.md), until you strike a key, and says on the display what to try; `showcase_next`, `showcase_prev` (menu: Showcase) |
| [`looper.lua`](looper.lua) | A phrase looper in time with the tempo, with four tracks: record, play, overdub, stop, clear, from one button; each track with a length of its own in beats, to drift apart; each note back to the TGs that heard it (their Device); saved with the performance (menu: Looper) |
| [`chance.lua`](chance.lua) | Notes of a range at random, in time with the tempo; each piece has a number, and the number has it again; Keep saves the one that plays (menu: Chance) |
| [`metronome.lua`](metronome.lua) | A click on the beat, the first of each bar higher, or a count-in of some bars. It is a beep of the output: no TG plays it, no recording has it (menu: Metronome) |
| [`euclid.lua`](euclid.lua) | Euclidean rhythms: four lines of so many hits spread over so many steps, of unequal lengths if you like, turned by knobs as they play (menu: Euclid) |
| [`scale.lua`](scale.lua) | No wrong notes: a key that is not in the scale plays the nearest note that is, or none (menu: Keys in Scale) |
| [`roundrobin.lua`](roundrobin.lua) | The keys go to some TGs in turn, or at random; and each note is a little late, louder or softer, or off its pitch, by chance. With one TG, a humaniser (menu: Round Robin) |
| [`phasing.lua`](phasing.lua) | One phrase played twice, by two TGs, that move apart and come together again, in steps or slowly; you play the phrase in (menu: Phasing) |
| [`midimap.lua`](midimap.lua) | What comes in, changed by input and channel: another channel, transposed, softer or louder, a controller as another, or left out. For the box, not a performance (menu: MIDI Map) |
| [`soundcue.lua`](soundcue.lua) | You hear which performance has loaded: its number in beeps, 23 as two low and three high (menu: Sound Cue) |
| [`cues.lua`](cues.lua) | Phrases and MIDI files launched from a tablet over OSC, each on the next bar of the stage clock; it tells the tablet what plays, what waits and whose clock it follows ([A set from a tablet](../../docs/tablet_stage.md)) |
| [`sensor.lua`](sensor.lua) | A sensor, a knob or a control voltage on an I2C converter (ADS1115) as a modulation source, smoothed: a start for your own |
| [`feedback.lua`](feedback.lua) | Values sent back to a controller's LED rings and motor faders: when the menus, a performance or a script move what one of its knobs has |
| [`twoknobs.lua`](twoknobs.lua) | Two encoders: one moves through the menu items, the other changes the value shown |
| [`dx7eg.lua`](dx7eg.lua) | The DX7's envelopes worked out in Lua: each operator's EG opened up, and its gain (`opN.gain`) moved along the curve the voice's EG would give, with the engine's own arithmetic; each note on a TG of its own, for polyphony (menu: DX7 EG) |
| [`lfos.lua`](lfos.lua) | Several LFOs at once on one TG: two operators' gains swelling against each other, a random drift of detune and pan, a key-synced vibrato as deep as the mod wheel (a source of the script's own), a filter LFO in time with the tempo (menu: LFOs) |
| [`mpe.lua`](mpe.lua) | MPE-style expression: each channel's pitch bend and pressure bend and swell only its own notes (TGs on Omni) |
| [`hdmistage.lua`](hdmistage.lua) | A dashboard for small HDMI monitors. Large performance and tempo readouts with transport and clock badges. [Customise it](../../docs/hdmi_stage.md) |
| [`hdmistatus.lua`](hdmistatus.lua) | The HDMI screen in framed panes: the log, Lua's lines, and a status pane of the performance, the volume and each TG's voice and notes; laid out again when the margins change (on a screen too small for it, it says why and stops) |
| [`hdmilayout.lua`](hdmilayout.lua) | The default dashboard (`screen.dashboard`): the HDMI screen as panels ([`panels.lua`](../../src/lua/panels.lua)): audio (MIDI channels, inputs, meters, volume, outputs, effects), the OSC and MIDI messages, the synth (the performance, the tempo, the TGs in use of all, a table of the TGs paged with Ctrl+Page Up/Down), the menu, stats (with a heart that beats with the tempo), network, configuration, the Lua console (F12), the 88 keys (every TG's notes) and the log, coloured by each panel's role in a theme ([`lua/themes.lua`](../../src/lua/themes.lua)); sized by weights, so it fits any screen; copy and rearrange it to make your own |

Most save their settings with the performance. Those of `metronome`, `midimap` and `soundcue` are the box's, in `SD:/scripts/`, and the set list's place has a file of its own, `SD:/setlist-place.lua`.
