# Example scripts

Add chords, an arpeggio, a looper or a set list to your instrument. The
scripts below are on the release card already, in `lua/library/`. You turn them on
in the menus: no programming, and no computer. The top of each file says what
each of its menu items does.

[Try one](#loading-a-script) · [The scripts](#the-scripts) · [Other ways to load one](#other-ways-to-load-a-script) · [Write your own](#writing-a-script)

## Loading a script

1. Open **Performance → Scripts**, find the script and set it to **On**.
2. Go back to the main menu. The script's own menu is near its end, by the name in the list below.
3. Try it. For example, with `arpeggio` on, hold a chord: it runs up through the notes. Its menu, **Arpeggio**,
   changes the pattern.
4. Save the performance (**Performance → Save**), and the script comes back with it, set as you left it.

Some act as soon as they are on: `arpeggio`, `chiptune`, `roundrobin`, `scale`, `mpe` and `soundcue`. The others wait until you
change a setting or press *Play* in their menu.

**On** is for that performance: the next one that was not saved with the script turns it off. For one that is
to be there whatever plays, such as `setlist`, choose **Always**: the box remembers it, over a restart too.
**Off** turns it off. One that says *At start* was loaded from `lua/scripts/`, and stays until its file is taken away from there.

**If nothing happens,** look in **Problems** in the main menu: a script that failed says why there.

Most save their settings with the performance. Those of `metronome`, `midimap`, `soundcue`, `showcase` and the fonts of
`hdmistage` are the box's, in `SD:/scripts/`, and the set list's place has a file of its own, `SD:/setlist-place.lua`.
`transpose` keeps nothing: it is at 0 each time it loads.

**For a foot switch, a button or a knob:** many have actions, such as `loop` or `song_next`. The top of the file names them, with the line
for `minidexed.lua`. Most numbers and choices in the scripts' menus can be learnt by a knob, as any other item ([MIDI learn](../../docs/quickstart.md#6-use-your-knobs-midi-learn)).

## The scripts

**Chords, notes and patterns from what you play**

| Script | Does |
|---|---|
| [`arpeggio.lua`](arpeggio.lua) | A basic arpeggiator, on as it is loaded: up, down, up/down, random, played; the keys of all channels or one; tempo, steps, octaves, gate, hold; the chord itself on a channel of its own, for a bass or a pad under it; a sequencer's Stop stops it (menu: Arpeggio) |
| [`autochord.lua`](autochord.lua) | Each key plays a chord: major, minor, 7th...; Chord Hold keeps it after the key is let go (menu: Auto Chord, Chord Hold) |
| [`chords.lua`](chords.lua) | A chord player: thirty chords, or each key's chord in a key and scale (Diatonic); inversions, or Smooth (the inversion nearest the chord before); close, drop 2, drop 3 or open voicing; a bass note; strum up, down or alternating; Hold (menu: Chords) |
| [`scale.lua`](scale.lua) | No wrong notes: a key that is not in the scale plays the nearest note that is, or none (menu: Keys in Scale) |
| [`transpose.lua`](transpose.lua) | Transposes every note (menu: Transpose). Short, and a good one to copy from |
| [`looper.lua`](looper.lua) | A phrase looper in time with the tempo, with four tracks: record, play, overdub, stop, clear, from one button; each track with a length of its own in beats, to drift apart; each note back to the TGs that heard it (their Device); saved with the performance (menu: Looper) |
| [`phasing.lua`](phasing.lua) | One phrase played twice, by two TGs, that move apart and come together again, in steps or slowly; you play the phrase in (menu: Phasing) |

**Music that plays by itself**

| Script | Does |
|---|---|
| [`chance.lua`](chance.lua) | Notes of a range at random, in time with the tempo; each piece has a number, and the number has it again; Keep saves the one that plays (menu: Chance) |
| [`euclid.lua`](euclid.lua) | Euclidean rhythms: four lines of so many hits spread over so many steps, of unequal lengths if you like, turned by knobs as they play (menu: Euclid) |
| [`cues.lua`](cues.lua) | Phrases and MIDI files launched from a tablet over OSC, each on the next bar of the stage clock; it tells the tablet what plays, what waits and whose clock it follows. To set up first: [A set from a tablet](../../docs/tablet_stage.md) |
| [`showcase.lua`](showcase.lua) | Plays a phrase in each performance of bank 126, [Showcase](../performances/README.md), until you strike a key, and says on the display what to try; `showcase_next`, `showcase_prev` (menu: Showcase). Those performances turn it on themselves |

**The sound**

| Script | Does |
|---|---|
| [`spread.lua`](spread.lua) | Copies a reference TG to the TGs after it, detuned and panned either side (menu: Spread) |
| [`roundrobin.lua`](roundrobin.lua) | The keys go to some TGs in turn, or at random; and each note is a little late, louder or softer, or off its pitch, by chance. With one TG, a humaniser (menu: Round Robin) |
| [`chiptune.lua`](chiptune.lua) | What old home computers' tunes did to a note: a chord on one voice, its pitch jumping through the keys held (or a chord for each key) 50 times a second, over up to three octaves; ornaments as a note begins, one for hard notes ("kabloop"); slides up to, down to or off the notes held, by the actions `slide_up`, `slide_down`, `slide_fall`; vibrato that begins late; stutter; echoes (menu: Chiptune) |
| [`morph.lua`](morph.lua) | Blends a TG's voice from voice A to voice B while it plays, by menu, CC or encoder; Vary makes repeatable variations (menu: Morph) |
| [`lfos.lua`](lfos.lua) | Several LFOs at once on one TG: two operators' gains swelling against each other, a random drift of detune and pan, a key-synced vibrato as deep as the mod wheel (a source of the script's own), a filter LFO in time with the tempo (menu: LFOs) |
| [`dx7eg.lua`](dx7eg.lua) | The DX7's envelopes worked out in Lua: each operator's EG opened up, and its gain (`opN.gain`) moved along the curve the voice's EG would give, with the engine's own arithmetic; each note on a TG of its own, for polyphony. An example for who writes scripts (menu: DX7 EG) |

**On stage and at practice**

| Script | Does |
|---|---|
| [`setlist.lua`](setlist.lua) | A gig's performances in order (`SD:/setlist.lua`), stepped with a footswitch: `song_next`, `song_prev`; it keeps its place over a restart, and follows a program change (menu: Set List). **Performance → Add to Setlist** puts what plays at the list's end (`song_add`) |
| [`scenes.lua`](scenes.lua) | Four scenes of the mix (TG levels, pans, filters, sends, the effects); going to one glides there; a CC crossfades scenes 1 and 2 (menu: Scenes) |
| [`metronome.lua`](metronome.lua) | A click on the beat, the first of each bar higher, or a count-in of some bars. It is a beep of the output: no TG plays it, no recording has it (menu: Metronome) |
| [`soundcue.lua`](soundcue.lua) | You hear which performance has loaded: its number in beeps, 23 as two low and three high (menu: Sound Cue) |

**Keyboards, controllers and hardware.** These need setting up first. What is in the file is changed in a copy of your own ([below](#writing-a-script)).

| Script | Does | To set up |
|---|---|---|
| [`midimap.lua`](midimap.lua) | What comes in, changed by input and channel: another channel, transposed, softer or louder, a controller as another, or left out (menu: MIDI Map) | For the box, not a performance: set it to *Always* |
| [`mpe.lua`](mpe.lua) | MPE-style expression: each channel's pitch bend and pressure bend and swell only its own notes | The TGs on Omni. The bend's range and the pressure's depth are in the file |
| [`feedback.lua`](feedback.lua) | Values sent back to a controller's LED rings and motor faders: when the menus, a performance or a script move what one of its knobs has | `Device` in the file: the controller's input, `umidi1` if it is the only USB MIDI device |
| [`twoknobs.lua`](twoknobs.lua) | Two encoders: one moves through the menu items, the other changes the value shown | `controls.encoders` in `minidexed.lua`: the lines are in the file |
| [`sensor.lua`](sensor.lua) | A sensor, a knob or a control voltage on an I2C converter (ADS1115) as a modulation source, smoothed: a start for your own | The wiring, and what it moves: both in the file |

**The HDMI screen.** These are not in *Scripts*: choose one under **Screen → Dashboard**.

| Script | Does |
|---|---|
| [`hdmilayout.lua`](hdmilayout.lua) | The default dashboard, called *Standard*: panels for the sound, the MIDI and OSC messages, the synth, the menu, the system, the Lua console (F12), the 88 keys and the log. They fit any screen, in the colours of a theme ([`lua/themes.lua`](../../src/lua/themes.lua)). Copy and rearrange it to make your own ([`panels.lua`](../../src/lua/panels.lua)) |
| [`hdmistage.lua`](hdmistage.lua) | *Stage*, for small HDMI monitors: large performance and tempo readouts with transport and clock badges (menu: Stage Fonts). [Customise it](../../docs/hdmi_stage.md) |
| [`hdmistatus.lua`](hdmistatus.lua) | *Status*, three framed panes: the log, Lua's lines, and a status pane of the performance, the volume and each TG's voice and notes; laid out again when the margins change (on a screen too small for it, it says why and stops) |

## Other ways to load a script

- **At every start, with no menu:** put `NAME.lua` in `SD:/lua/scripts/`. Every script there loads at
  boot, in name order (use `10-first.lua`, `20-second.lua` to set the order). A name has letters, digits, `_` and `-` only. Set
  `lua.scripts = false` in `minidexed.lua` to stop this.
- **Over the network, as you edit:** [Live coding](../../docs/live_coding.md).
- **Over MIDI, at run time:** [`tools/lua-sysex.py`](../../tools/lua-sysex.py) `load NAME.lua` turns a file into SysEx messages.
  - `--port NAME` sends them through python-mido and checks the answer to each one.
  - `-o FILE.syx` writes a file for any SysEx tool, e.g. `amidi -p hw:1 -s FILE.syx -i 20`.

  `--store` also writes the script to `SD:/lua/scripts/`, so it loads at every boot, and `--library` to `SD:/lua/library/`.
  `tools/lua-sysex.py unload NAME [--delete]` removes it again. Set `lua.script_sysex = false`
  to refuse scripts over MIDI. Network MIDI (RTP-MIDI, UDP) is refused unless
  `lua.script_sysex_network = true`.
- **From the [console](../../docs/using_lua.md#the-serial-console):** `script` lists the scripts. `script load NAME`,
  `script unload NAME`, `script delete NAME` and `script reload` manage them. `hooks`
  lists the handlers in use.

Loading a script with the name of a loaded one replaces it. A script that fails while
loading is logged and skipped, and nothing it hooked in stays.

## Writing a script

**To change one of these,** copy it in `lua/library/` under another name, `myarp.lua` say, and edit the copy. An update of the card
writes over the originals and not over your copy, and it is in **Performance → Scripts** beside the original. If it has settings, give them its name too, in
`performance.script_settings("myarp", ...)`, and do not turn both on at once.

**To write your own,** begin with [A first script](../../docs/using_lua.md#a-first-script), five lines that leave out soft notes.
Then read [`transpose.lua`](transpose.lua), a complete example: it transposes the notes, keeps note offs
matched to their note ons, and adds a menu item.
What a script can act on is in [Hook points](../../docs/using_lua.md#hook-points), and what it can call in the
[Lua API](../../docs/lua_api.md).
