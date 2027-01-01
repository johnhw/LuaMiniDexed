# Using Lua

Use Lua to add musical behaviour to the instrument: filter notes, make an
arpeggio, assign a new control or put useful information on a display.
You can start with a working script that is on the card already.

- **Try a script that ships with the release.** Pick an arpeggiator,
  looper or set list from the [list of example scripts](../examples/scripts/README.md)
  and turn it on in the menus. You need no programming, and no computer.
- **Write a small script.** Follow [A first script](#a-first-script).
  Once it runs, find the events you can listen for in [Hook points](#hook-points)
  and look up functions in the [Lua API](lua_api.md).
- **Change it while you play.** Use [Live coding](live_coding.md) to
  send edits from a computer and see errors as they happen.

**In this page**

| To | See |
|---|---|
| run your first script | [A first script](#a-first-script), [how it works](#how-it-works), [when things go wrong](#when-things-go-wrong) |
| find an event to act on | [Hook points](#hook-points) |
| change or make notes | [Note filters](#note-filters), [delays and echoes](#delays-and-echoes), [in time with the music](#in-time-with-the-music), [layers](#layers-of-your-own) |
| change the sound | [Settings and voices](#changing-the-sound), [waves](#operator-waves), [algorithms](#algorithms-of-your-own), [response curves](#response-curves), [effects](#effects), [curves](#curves), [modulation](#modulation) |
| work with performances | [Performances](#performances), [checkpoints](#performances-as-tables-and-checkpoints), [a script's settings in them](#saving-a-scripts-settings-in-the-performance), [unloading cleanly](#unloading-cleanly) |
| load a script for one sound, or for all | [Scripts a performance needs](#scripts-a-performance-needs) |
| record, and play MIDI files | [Recording](#recording), [phrases and MIDI files on the beat](#phrases-and-midi-files-on-the-beat), [playing a MIDI file](#playing-a-midi-file) |
| add to the menus, the controls, the screen | [Extending the UI](#extending-the-ui) |
| use hardware of your own | [GPIO, I2C and SPI](#hardware-of-your-own-gpio-i2c-and-spi) |
| type commands | [The serial console](#the-serial-console), [commands at boot](#commands-at-boot-testbootcmd) |
| change MiniDexed itself | [Going further](#going-further) |
| talk to it from a computer | [Asking the synth over MIDI](#asking-the-synth-over-midi) |

## Three ways to run code

| Where | When it runs | Use it for |
|---|---|---|
| **Scripts:** `SD:/lua/scripts/NAME.lua` | At boot, or sent over MIDI or FTP at any time | Most things: note filters, menu items, new actions |
| **Scripts to choose from:** `SD:/lua/library/NAME.lua` | When a performance needs it, or always: you choose in **Performance → Scripts** ([how](#scripts-a-performance-needs)) | The same, where not every sound is to have it. The examples are here |
| **Console:** `lua CODE` on the [serial port or telnet](#the-serial-console); on an HDMI screen F12, and the code alone | Straight away | Trying things out |
| **`SD:/lua/startup.lua`** | Once, before anything else starts | Changing how MiniDexed boots: the boot steps (`main.boot`), what each main-loop pass runs (`main.tasks`), what System Reset puts back (`midi.ResetSteps`) |

Scripts are the normal way. Each one is a separate unit that can be loaded, replaced and
unloaded without a reboot. Its name has letters, digits, `_` and `-` only, 32 at the most.

## A first script

This first script ignores notes with velocity below 10. With the SD
card in your computer, create `lua/scripts/` if needed and save the
following as `quiet.lua` in that folder. In these docs `SD:/` means the
root of the Pi's card.

```lua
local hooks = require "hooks"

-- Ignore very soft notes (ghost notes from a noisy keyboard)
hooks.on("midi.note_on", function(channel, note, velocity, msg)
  if velocity < 10 then return true end   -- true: used up, nothing plays it
end)
```

Eject the card, return it to the Pi and power on. Play a soft note and
then a firm note on a velocity-sensitive keyboard to check the difference.
**Performance → Scripts** lists the script as *At start*. If it does not work,
open **Problems** in the main menu: a mistake in a script is there, with its line.
To remove the filter, delete or move the file and restart.

**Without taking the card out:** over the network, use [live coding](#live-coding-over-the-network).
Over MIDI, with a connection that goes both ways, run this in the release's folder on the computer
(it needs Python 3, and `pip install mido python-rtmidi` once):

```
python3 tools/lua-sysex.py load quiet.lua --port "MiniDexed" --store
```

Replace `MiniDexed` with your MIDI port name if it differs. Without
`--store`, the script runs until it is unloaded or the Pi restarts.
With `--store`, it is saved in `lua/scripts/` and starts again on boot.
With `--library` it is saved in `lua/library/` instead, for the
[performances that need it](#scripts-a-performance-needs).

To stop the script and keep the card copy, run
`python3 tools/lua-sysex.py unload quiet --port "MiniDexed"`.
To remove the saved copy as well, add `--delete`. This can remove
`quiet.lua` from both `lua/scripts/` and `lua/library/`. To make a SysEx file for
another MIDI tool, use `python3 tools/lua-sysex.py load quiet.lua -o quiet.syx`.
The patch editor's **Pi over MIDI…** dialog sends scripts too.

### How it works

`hooks.on(point, function)` adds a handler to a hook point. When the event happens,
MiniDexed calls the handlers in order:

- **A handler returns `true`:** the event is *used up*. No later handler runs, and nor
  does the built-in handling. Only some points can be used up (the table's last column);
  at the others, which only tell of something, what a handler returns means nothing and
  every handler runs.
- **It returns nothing:** the event goes on as normal.

Every hook a script adds belongs to that script. Unloading the script removes them all.

**The modules are asked for by name.** A script gets each one it uses with a line such as
`local synth = require "synth"` at its top. The shorter examples below leave those lines out: add one for each name before a dot
(`hooks`, `midi`, `synth`, `sched`, `fx`...), or the script stops with *attempt to index global 'hooks' (a nil value)*.

### Live coding over the network

With `network.ftp = true`, a script copied to `SD:/lua/scripts/` over FTP runs at once, in the
place of the one of its name, and deleting the file unloads it. `tools/live.py --watch quiet.lua` sends the
file each time you save it and, with `network.telnet = true`, shows how the reload went. A version
with a mistake in it is refused, or the one before comes back. [Live coding](live_coding.md) has the
steps, and what happens when something fails.

Other files written over FTP run the hook point `file.changed (path, op)`, so a script can react to an
upload of its own data.

## Hook points

<!-- hook points: made by tools/generate.lua from src/lua/hooks.lua -->
| Point | Arguments | `true` means |
|---|---|---|
| `midi.in` | `device, data, n, cable`: every message but the panic ones, before anything else. `data` is a `uint8_t` pointer, valid only during the call; its bytes may be changed in place | Used up |
| `midi.note_on`, `midi.note_off` | `channel, note, velocity, msg`: a note, struck or let go | Used up |
| `midi.cc` | `channel, controller, value, msg`: a control change | Used up |
| `midi.program` | `channel, program, msg`: a program change, 0-127 as sent | Used up |
| `midi.pitch_bend` | `channel, value (-8192..8191), msg`: the pitch bend | Used up |
| `midi.aftertouch`, `midi.poly_aftertouch` | `channel, [note,] value, msg`: a channel's pressure, or a key's | Used up |
| `midi.sysex`, `midi.system` | `msg`: a SysEx message, or a system one (clock, start, stop, ...) | Used up |
| `midi.after` | `device, data, n, cable`: after the built-in handling of a message that was not used up | |
| `midi.out` | `device, data, n, cable`: a message about to be sent | Not sent |
| `midi.panic` | `channel, cc, device`: All Sound Off or All Notes Off ended the notes of a channel, or System Reset, the action `panic`, `midi.panic()` or a flood that lost note offs (`channel` nil), every note; or this script's MIDI handlers went, as one failed (`channel` nil too). Not run when no note was ended (Reset All Controllers, an All Notes Off that `midi.ignore_all_notes_off` ignores) | |
| `ui.event` | `name`: a menu event such as `"select"` or `"up"` | Used up |
| `ui.input` | `source, action`: `"control"` (a button, encoder or MIDI button, before its action; not the release of a press whose action ran), `"keyboard"` (a PC keyboard report with a key down) or `"gamepad"` (a game controller's button pressed); `action`: what it is bound to (nil: nothing; of a keyboard only an action that comes before all else, `"panic"`) | Used up |
| `menu.build` | `menus`: the menus were built: add or change items. Adding a handler rebuilds them | |
| `menu.shown` | `line1, line2, value`: the menus wrote the display (a view of them redraws) | |
| `display.draw` | `rows, columns`: a screen is about to be shown: set any of `rows[1]` to `rows[#rows]` to a string (1 and 2 are the menu's two lines). `display.redraw()` draws again | |
| `keys` | `report, n, device`: a USB PC keyboard's key report, the whole state: `report[0]` the modifier keys' bits, `report[1]` to `report[6]` the USB codes of the keys down (0: none); valid only during the call | Used up |
| `gamepad` | `n, name, down, state`: a game controller's button pressed (`down` true) or let go: pad `n` (1-4), the button's name (`"a"`, `"start"`), `state` as `gamepad.state(n)` gives it | Used up |
| `performance.load` | `perf, data`: a performance file was read, before it is applied: `perf` may be changed; `data` is the file's table, with what scripts saved in `data.scripts` | |
| `performance.applied` | `perf`: a performance was applied | |
| `performance.save` | `perf, extra`: before a performance is written: put your own data in `extra` (`extra.myscript = { rate = 4 }`: numbers, strings, booleans, tables of them) | |
| `tick` | `now_us`: every pass of the main loop. Keep it short. `now_us` is for differences alone: `sched.now()` is another clock | |
| `tempo.start`, `tempo.stop`, `tempo.continue` | none: the transport (MIDI or `tempo.start()`) | |
| `tempo.clock` | `state, device, before`: the MIDI clock: `"coming"` as a device's is followed (`before`: the device that was until then, if another), `"lost"` when none has come from it for half a second | |
| `osc.message` | `address, args, msg`: an OSC message, before `osc.map` and the built-in addresses | Used up |
| `file.changed` | `path, op`: a file written (`"write"`) or deleted (`"delete"`) over FTP | |
| `net.up` | `ip, name`: the network came up, came back, or its name or address changed; or Lua was reset with it up (`ip` as text; `name` as `net.name()`) | |
| `net.down` | none: the network went down | |
| `system.stable` | none: the boot has run 60 s without a halt or Lua failing (power cuts before it are forgotten; crashes only after ten minutes) | |
| `screen.layout` | `panes`: the HDMI screen was laid out and its frames drawn; draw what you keep on its background | |
| `screen.reset` | none: `screen.reset()` forgot the colours scripts defined; the layout is not back yet. Define yours again (`screen.define`) | |
| `print` | `text`: a line printed, also when the log is off (the screen's Lua console shows them). Keep it short; what a handler prints runs no handler | |
| `learn.learnt` | `channel, cc, target, previous, mode, usb`: MIDI learn bound a CC (`previous`: what it did before; `usb`: the name of the USB device that sent it, or nil) | |
| `learn.several` | none: several controls moved while learning, and it was not plain which was meant; nothing was learnt | |
| `learn.refused` | `why, channel, cc`: a control moved while learning that is not learnt: `why` is `"nrpn"` (it sends NRPNs or RPNs), `"menu"` (learn mode: its CC works the menus) or `"note"` (a note or a pitch bend: only CCs are learnt) | |
| `learn.ended` | none: learn mode turned itself off: nothing was learnt for two minutes | |
| `learn.waits` | `target, tg, value`: a learnt knob, at `value` (0-127), waits to reach the value of its target (`midi.learn_pickup`), on TG `tg` (nil: not a TG's) | |
| `storage.changed` | `volume, mounted`: a USB drive plugged in or taken out (`"USB:"`, `"USB2:"`, `"USB3:"`); `mounted` true, false (not mountable) or nil (taken out) | |
| `record.changed` | `state, status`: recording's state changed (`"off"`, `"idle"`, `"recording"`, `"full"`, `"held"`, `"saving"`, `"saved"`); `status` as `record.status()` gives it | |
| `voice.edited` | `tg, offset, value`: a voice parameter changed by SysEx (the byte at `offset`, 0-155, as kept) | |
| `target.moved` | `target, tg`: a CC (the CC map, MIDI learn) moved a target, on TG `tg` (nil: not a TG's) | |
<!-- end -->

This table is the list of hook points: the other docs link here. It is made from the code's own,
`hooks.Builtin` in [`src/lua/hooks.lua`](../src/lua/hooks.lua).

A script may run hook points of its own (`hooks.run("myscript.step", n)`), for other
scripts to hook. `hooks.on` warns of a point that nothing has run or declared, as a
misspelt name would otherwise do nothing: declare yours with `hooks.point("myscript.step")`,
or `hooks.point("myscript.step", "tell")` if a handler's `true` should not stop the others.

Some details:

- **Numbers count from 1** everywhere in Lua, as on the display: TGs, MIDI channels
  (1-16), voices (1-32), banks, performances, operators (OP1-OP6) and curve slots. Only
  MIDI's own data stays as sent: notes, controller numbers and values, velocities, and
  the program number of a program change (0-127). Only in a message's raw bytes
  (`msg.data`, `midi.play`) does the status byte hold the channel from 0, as MIDI has
  it: channel 1's note on is `0x90`. To make notes, `midi.note_on(ch, note, vel)`,
  `midi.note_off(ch, note)` and `midi.control(ch, cc, value)` take the channel 1-16.
- **A note on with velocity 0** arrives as a note off.
- **`msg`** is `{ device, data, n, cable }`: the input's name, the bytes and how many, and the USB cable. Its `data` holds the message's bytes:
  `data[0]` is the status, `data[1]` and `data[2]` the data bytes. Change them to change
  the message. A change that leaves no MIDI message (a data byte over 127, a status
  without its data bytes, or an undefined status such as `0xF5`) is undone: the message
  plays as it came, and the fault is reported (`faults`). To drop a message, return
  `true`.
- **Which TGs, and when:** a `midi.note_on` or `midi.note_off` handler may set `msg.skip = { [2] = true }` (TG 2 does not
  get this note) and `msg.delay = 12` (it sounds 12 ms later). Give a key's note off the same as its note on had.
  [`roundrobin.lua`](../examples/scripts/roundrobin.lua) has both.
- **Two keyboards on one channel** may play different TGs (a TG's `device`), so a script that counts the keys of a note counts
  them for each TG: `midi.hearing(ch, msg)` lists those that the note at hand reaches
  ([`scale.lua`](../examples/scripts/scale.lua)).
- **Order:** `hooks.on(point, fn, { order = -10 })` runs a handler before the others. The
  default order is 0.
- **After a script that changed the note,** `note` is still as it came: read `msg.data[1]`
  for what the others made of it (`{ order = 10 }` puts your handler after theirs).

## Note filters

### Change a note

Moving every note up an octave just means changing the message:

```lua
local hooks = require "hooks"

hooks.on("midi.note_on", function(ch, note, vel, msg)
  msg.data[1] = math.min(note + 12, 127)
end)
hooks.on("midi.note_off", function(ch, note, vel, msg)
  msg.data[1] = math.min(note + 12, 127)
end)
```

If the amount can change while notes are held, remember which note each note on played.
Otherwise the note off goes to the wrong note and the first one hangs.
[`examples/scripts/transpose.lua`](../examples/scripts/transpose.lua) shows how.

### Velocity split

Velocity layers on one channel need no script: each TG's `velocity_low` and
`velocity_high` settings choose the notes it plays. This one sends hard notes to a
different channel instead, for a TG on channel 2, or another synth, to play them:

```lua
local hooks = require "hooks"

local Threshold = 100
local sent = {}           -- [note] = the channel its note on went to

hooks.on("midi.note_on", function(ch, note, vel, msg)
  if ch ~= 1 then return end
  local to = vel >= Threshold and 2 or 1       -- channel 2 or channel 1
  sent[note] = to
  msg.data[0] = 0x90 + to - 1                  -- (the status byte has channels from 0)
end)

hooks.on("midi.note_off", function(ch, note, vel, msg)
  if ch ~= 1 then return end
  msg.data[0] = 0x80 + (sent[note] or 1) - 1
  sent[note] = nil
end)

hooks.on("midi.panic", function(ch)      -- notes were ended: channel ch's, or all (nil)
  for note, to in pairs(sent) do
    if ch == nil or to == ch then sent[note] = nil end
  end
end)
```

The settings `note_low`, `note_high`, `note_shift`, `note_filter`, `velocity_low` and
`velocity_high` already split, transpose, layer and thin out notes per TG without a
script. In the TG menu's Note Limits,
Select on Low, High or Split and then play a key to set it (on the HDMI screen a PC keyboard's Enter on Low or High types
a number instead: use the knob or a game pad's A). Split makes the TG play
from that key up, and the other TGs on its channel play up to the key below it.
`note_fade` and `velocity_fade` make the edges soft ([Soft layers](configuring.md#soft-layers)).

### Layers of your own

`synth.layer_gain(tg, what, fn)` says how loud a TG has each note (`"note"`) or each velocity
(`"velocity"`). `fn` is asked once for each of 0 to 127 and answers 0 (not played) to 1, so it costs the
notes nothing. It multiplies the TG's own range and fades, `nil` takes it away, and it goes with
its script:

```lua
local synth = require "synth"
local layers = require "layers"

-- TG 3 only round middle C, softer the further from it
synth.layer_gain(3, "note", function(note)
  return layers.fade(1 - math.abs(note - 60) / 18, "s-curve")
end)

-- TG 4 in the middle velocities, fading over 30 below and 60 above
synth.layer_gain(4, "velocity", function(v)
  return layers.range(v, 50, 127, 30) * layers.range(v, 0, 90, 60)
end)
```

`layers.fade(x, curve)` and `layers.range(v, low, high, width, curve)` are what the settings use. The curve is
a name of `layers.Curves` or a function of your own.

### Two keyboards

Each TG can take its notes from certain MIDI inputs only, as well as from its
channel. This lets two keyboards on the same channel play different TGs, and with
more than 16 TGs it gives more layers than MIDI's 16 channels allow:

```lua
local midi = require "midi"
midi.tg_device(1, "umidi1")          -- TG1: the first USB keyboard only
midi.tg_device(2, "umidi2,ttyS1")    -- TG2: the second, or the serial port
midi.tg_device(3, "")                -- TG3: any input (the default)
```

`events.devices()` lists the input names. Notes played by scripts (`midi.play`) and
the panic messages (CC 120, 121 and 123, System Reset) reach every TG whatever its
inputs. (With the setting `midi.notes_off_by_device`, CC 123 reaches only those that hear the input it came from.)
A panic CC on any channel also reaches the TGs whose channel is off, which only
scripts play. The performance keeps this as `device`, and the TG menu has a Device item.

### Delays and echoes

`sched` runs code later. `midi.note_on`, `midi.note_off` and `midi.control` play a
message as if it had come in, but without the hooks, so a script's own notes don't loop
back into it (`midi.play(status, d1, d2)` does the same from the message's bytes). `midi.input(device, status,
d1, d2)` (or `midi.input(device, bytes)` for SysEx) is the other way: the message goes
through the hooks and the device routing as if it had come in from `device`
(`"virtual"` if nil), for bridges from other protocols and for tests. `midi.note_on` and the others return true, or nil
and why; a velocity past 127 plays as 127.

MiniDexed keeps a list of the notes each script has on (and its pedals down), by all of these ways, and lets
them go when the script is unloaded or fails. `midi.release_own()` lets them go now: a looper's Stop, an
arpeggio turned off, a `midi.panic` handler. A script needs no list of its own for that.

```lua
local hooks = require "hooks"
local sched = require "sched"
local midi = require "midi"

-- Each note repeats three times, softer each time, 200 ms apart
hooks.on("midi.note_on", function(ch, note, vel)
  for i = 1, 3 do
    local v = math.floor(vel * 0.6 ^ i)
    sched.after(200 * i, midi.note_on, ch, note, v)
    sched.after(200 * i + 150, midi.note_off, ch, note)
  end
end)
```

`sched.every(ms, fn)` repeats until `fn` returns `false`. That is enough for arpeggios
and slow LFOs. Unloading the script cancels its tasks, and so does a MIDI System Reset
(which also puts the scripts back as at boot: see below).

`sched` runs code from the main loop, so its timing is a few ms. For finer delays,
`midi.note_on` and `midi.note_off` take a last argument, a delay in ms (as does
`midi.play`, a fourth): the note is queued for its tone
generator and starts that much later, to the nearest 1.3 ms (64 samples at 48 kHz).
That suits strums, flams and humanising:

```lua
-- Each key strums a major chord: its notes 15 ms apart, plus up to 3 ms
-- at random, each softer than the last
local function chord(note) return { note, note + 4, note + 7 } end
local keys = {}    -- [ch * 128 + n] = how many keys play n: chords share notes
hooks.on("midi.note_on", function(ch, note, vel)
  for i, n in ipairs(chord(note)) do
    keys[ch * 128 + n] = (keys[ch * 128 + n] or 0) + 1
    local late = 15 * (i - 1) + math.random() * 3
    midi.note_on(ch, n, math.max(1, vel - 10 * (i - 1)), late)
  end
  return true    -- the key's own note is not played
end)
hooks.on("midi.note_off", function(ch, note)
  for _, n in ipairs(chord(note)) do
    keys[ch * 128 + n] = (keys[ch * 128 + n] or 1) - 1
    if keys[ch * 128 + n] < 1 then    -- the last key that plays it
      keys[ch * 128 + n] = nil
      midi.note_off(ch, n)
    end
  end
  return true
end)
hooks.on("midi.panic", function() keys = {} end)
```

A panic, or All Notes Off, drops the notes still waiting.

### In time with the music

`tempo` keeps the beat: the internal tempo, or the MIDI clock that comes in (24 clocks
a beat, with Start, Stop, Continue and Song Position). Its tasks are timed in beats
(quarter notes) rather than ms, so they follow the tempo as it changes:

```lua
local tempo = require "tempo"
local midi = require "midi"
local sched = require "sched"

-- A hi-hat on every sixteenth, accented on the beat
tempo.every(1/4, function(beat)
  local accent = beat % 1 == 0
  midi.note_on(10, 42, accent and 110 or 60)
  sched.after(tempo.ms(1/8), midi.note_off, 10, 42)
end)
```

| Function | What it does |
|---|---|
| `tempo.every(beats, fn, ...)` | `fn(beat, ...)` on every multiple of `beats`; `false` stops it |
| `tempo.at(beat, fn, ...)`, `tempo.after(beats, fn, ...)` | once |
| `task:early(ms)` | what one of these gave, called so long before its time: `fn(beat, delay, ...)`, with how long that still is |
| `tempo.beat()` | the position in beats since Start (with a fraction) |
| `tempo.bpm()`, `tempo.set_bpm(bpm)` | the tempo now; the internal tempo |
| `tempo.bar()`, `tempo.time_signature()`, `tempo.set_time_signature("3/4")` | the beats in a bar (4; 6/8 has 3); its text; another |
| `tempo.next([beats])` | the next bar line, or line of a grid of so many beats: `tempo.at(tempo.next(), fn)` |
| `tempo.ms(beats)` | how long that is now, in ms (for gates) |
| `tempo.source()` | `"internal"` or `"midi"`: what drives the beat now |
| `tempo.start()`, `stop()`, `continue()`, `running()` | the transport (sent out of `tempo.clock_out`) |
| `tempo.follows()` | the device whose MIDI clock is followed (`nil`: none), whether its clocks still arrive, and the ms since the last: `local device, coming = tempo.follows()` |
| `tempo.moving()` | whether the beat moves on by itself: not while a MIDI Stop holds it, nor when `"midi"` is the source and no clock comes |

The hooks `tempo.start`, `tempo.stop` and `tempo.continue` run on the transport, from MIDI
or from the functions; `tempo.clock` when a MIDI clock comes, is lost, or is another device's.
A task made with `tempo.at` waits for its beat through a Stop, and a Start puts the beat back to 0: what a
script has queued from before then plays when that beat comes round, unless it cancels it on `tempo.start`. `tempo.swing` (50-75) delays every second step of a task that
runs on eighths, sixteenths or thirty-seconds. A performance can keep its own tempo.
Tasks run from the main loop, like `sched`'s; unloading the script, or a MIDI System
Reset, cancels them. A note that must be exactly on the beat is handed over a little early, with its delay:

```lua
local tempo = require "tempo"
local midi = require "midi"

tempo.every(1/4, function(beat, delay)
  midi.note_on(10, 42, 100, delay)
  midi.note_off(10, 42, delay + tempo.ms(1/8))
end):early(30)
```

For phrases there is [`sequence`](#phrases-and-midi-files-on-the-beat). [`examples/scripts/arpeggio.lua`](../examples/scripts/arpeggio.lua) steps on the beat.

## Changing the sound

The `synth` module sets each TG's settings, by the names and in the form a performance
file gives them (see [Change the TGs while they play](#change-the-tgs-while-they-play)).
TGs are numbered from 1 to `synth.tg_count()`. Each setter returns `true`, or `nil` and
the reason (not a setting, not a value of it), as do `fx.set`, `tuning.set` and the rest.

```lua
local synth = require "synth"

synth.set(1, "volume", 80)         -- TG 1 volume
synth.set(2, "pan", 20)            -- TG 2 pan
synth.set(1, "cutoff", 60)
synth.set(1, "voice", 6)           -- TG 1: voice 6 of its bank
print(synth.get(1, "volume"))

synth.set(1, "delay_send", 70)     -- TG 1 into the delay
synth.set(1, "compressor.enabled", false)
synth.set(2, "compressor.threshold", -30)   -- dBFS

synth.voice_set(1, "algorithm", 4)       -- TG 1's voice: its bytes (voices.lua): algorithm 5
synth.voice_set(1, "op3.level", 90)      -- operator 3's output level
print(synth.voice_get(1, "lfo.speed"))
```

Everything that can be moved has one name, as `targets.find` resolves it, for a CC
(`midi.cc`), MIDI learn and the `set:` action: a TG setting (`"cutoff"`), a control
(`"sustain"`), a voice field (`"voice.algorithm"`, `"op3.level"`), each of these for
one TG or all (`"tg3.cutoff"`, `"all.cutoff"`), an effect parameter (`"reverb.size"`),
or a setting (`"performance.select_channel"`). Some work on any synth:
`"brighter"` and `"longer"`, `"macro1"` to `"macro8"`, and `"tempo"`, the tempo that plays. `t.get(tg)` and `t.set(tg, v)` read and
change it; `targets.cc(t)` gives the function a CC's 0-127 moves it with. A voice field
has the numbers of a voice table ([`patch.lua`](../src/cores/dexed/lua/patch.lua)): `"voice.algorithm"` is 1-32 and
`"op1.detune"` -7 to 7. A switch is 0 or 1 and a choice its place in the list from 0;
`set:` also takes their names (`"set:op1.mode=fixed"`). `synth.voice_get` and
`voice_set` are the layer below: on a TG that plays the DX7, the bytes as its voice keeps them
(algorithm 0-31, detune 0-14); on one that plays another synth, the same numbers as everywhere else. A
script for any synth uses the names above (`targets.find("tg1.voice.algorithm")`, `get` and `set`).

A script can also see what each TG's voices are doing:

```lua
local sounding, down = synth.voice_count(1)   -- TG 1: voices sounding, keys down
local v = synth.voice_info(1, 4)              -- its voice 4
-- v.note (the key as it went down, whatever the transpose since; -1: not in use),
-- v.down, v.sustained, v.sounding,
-- v.level (log2 of the loudest carrier: 0 is silent, each 1 is 6 dB)
```

The keys down count the notes sent and not yet played too, as they will leave them (a
key up sent after its key down cancels it). The console's `stats` command shows the
voices sounding per TG, with the CPU's
temperature and clock. `native.md_tg_peak(tg)` is the peak of the TG's last audio
chunk, for a meter.

For meters and status lights:

- `native.md_audio_peak(channel, reset)`: the output's loudest sample in a channel
  (1 left, 2 right; 1 to 8 with `quad_dac_8chan`) since the last read with `reset` 1,
  after the effects and the master volume (over 1: clipped); -1 for a channel the
  output does not have. A meter reads it with reset once a frame.
- `native.md_audio_underruns()`: the chunks the output had to fill with silence since
  the sound started (missed buffers: the audio was late).
- `midi.counts`: what came in from the devices, as counters that only go up (a light
  is lit when the count moved since it last looked): `channel[1-16]` the channel
  messages by channel, `device[name]` the messages by device (`umidi1`, `ttyS1`, ...),
  `sysex` the SysEx messages. The clock and active sensing are not counted.
  `midi.device_count(prefix)` adds up the devices whose names start with prefix
  (`"umidi"`: every USB device; `""`: all).

### Per-note expression

Each note playing can have its own level and pitch, on top of the TG's. The
`expression` module sets them by key, for as long as the note plays:

```lua
local expression = require "expression"

expression.note_gain(1, 60, 0.5)     -- TG 1's middle C at half level (ramped over 1.3 ms)
expression.note_pitch(1, 60, 0.25)   -- and a quarter tone sharp
expression.poly_pressure(6)          -- poly aftertouch: each key up to +6 dB
expression.poly_pressure(nil)        -- off again
```

A note starts with neither, so set them after its note on.

### Voices as tables

`patch` turns a DX7 voice into a readable table and back, and into the DX7's own SysEx:

```lua
local patch = require "patch"
local t = patch.get(1)                 -- TG1's voice
t.ops[1].level = 90                    -- OP1 (ops[1] to ops[6])
t.lfo.wave = "sine"
patch.set(1, t)

local syx = patch.to_sysex(t, 1)       -- a single voice dump (163 bytes), channel 1
midi.send("umidi1", syx, #syx)
local v = patch.from_sysex(syx)        -- the 156 bytes back (or nil, error)
local bank = patch.bank(io.open("SD:/sysex/voice/000001_rom1a.syx", "rb"):read("*a"))
print(bank[1].name, bank[1].algorithm) -- 32 tables
local dump = patch.to_bank(bank)       -- a 32-voice dump again
```

A voice can be written from scratch. Anything left out is INIT VOICE's, and a value
out of range is an error that names it (a field it does not know, a misspelt `levl`,
is not: it is left out, so check the names):

```lua
patch.set(2, {
  name = "BELL", algorithm = 5, feedback = 6,
  ops = { { level = 99, coarse = 1, rates = { 95, 29, 20, 50 }, levels = { 99, 95, 0, 0 } },
          { level = 80, coarse = 3, fine = 50, detune = -3 } },
})
```

The same table can be a performance's `voice_data`, and saving a performance writes
each TG's voice that way: only what differs from INIT VOICE, the operators' waves
included, one line per operator. `patch.text(voice, ext)` gives that text. The comments
at the top of [`lua/patch.lua`](../src/cores/dexed/lua/patch.lua) list every field.

### Operator waves

Each operator can play a wave other than the DX7's sine, and can use some of the
TX81Z's operator features. The waves, their parameters and the other fields, as a voice
table or a performance has them, are in [Operator waves](configuring.md#operator-waves)
in configuring.md. A script sets them like this:

```lua
local synth = require "synth"

synth.set_wave(1, 2, "odd", { amount = 40 })   -- TG 1, OP2; a parameter left out: its default
synth.set_wave(1, 3, "res", { centre = 5 })
local name, params = synth.wave(1, 2)          -- "odd", { amount = 40 }
synth.voice_set(1, "op2.amount_velocity", 5)   -- softer notes: less amount (0-7)
synth.voice_set(1, "op4.eg_shift", 2)          -- OP4's envelope within its top 24 dB
                                               -- (0: off; 1, 2, 3: 48, 24, 12 dB)
synth.voice_set(1, "op1.tx81z.mode", 1)        -- 1: the TX81Z's 64 ratios, 2: its fixed
synth.voice_set(1, "op1.tx81z.coarse", 9)      -- frequencies (0: the DX7's own)
print(require("tx81z").frequency(1, 9, 0))     -- the ratio that gives (2.83)
synth.voice_set(1, "random_pitch", 3)          -- the voice's own: up to 3.6 cents at random
synth.voice_set(1, "pitch_eg_range", 1)        -- 0-3: the pitch EG over 8, 2, 1, 1/2 octaves
synth.voice_set(1, "pitch_eg_velocity", 1)     -- its depth by velocity
synth.key_curve(2, function(note) return (60 - note) / 3 end)   -- louder low, quieter high
synth.voice_set(1, "op1.key_curve", 2)         -- OP1 follows key curve 2 (0: the DX7's scaling)
```

`synth.key_curve(n, spec)` sets key curve n (1-16) for every TG: `spec` is a function of
the note (0-127), a list of `{ note, offset }` points, or 128 numbers; each offset is in
the DX7's level-scaling steps (-127 to 127, 8 about 6 dB); `nil` makes it flat. It
returns true, or nil and why. `synth.key_curves[n]` has the 128 values set. See
[Beyond the DX7](configuring.md#beyond-the-dx7).

`synth.voice_get` and `voice_set` reach a wave's parameters as `"op2.p1"` and `"op2.p2"`
(the raw values; `synth.wave` and `synth.set_wave` use their names). `"op2.amount"` is
the modulation target below, not the stored amount.

In a voice table, an operator has the same fields: `ops[2] = { wave = "odd", amount =
40, ... }`. A performance saves them with the TG's voice. A bank keeps them in a file of
its own beside the `.syx`: Edit Voice → Store writes it. See
[Voices](configuring.md#voices) in configuring.md.

**A wave of your own.** `waves.define(name, harmonics, params, label)` adds a wave
made from harmonics. `harmonics(p1, p2)` gets the values of the wave's two parameters
and returns the amplitudes of harmonics 1, 2, ... (at most 16). It may also return their
phases, in radians. The engine scales the wave to the sine's peak. A saw, with the
number of harmonics as its parameter:

```lua
local waves = require "waves"

waves.define("saw", function(count)
  local amps = {}
  for k = 1, count do amps[k] = 1 / k end
  return amps
end, { { name = "count", slot = 1, min = 1, max = 16, default = 16, label = "Harmonics" } }, "Saw")

require("synth").set_wave(1, 1, "saw", { count = 8 })
```

A parameter is `{ name, slot = 1 or 2, min, max (99 at most), default, label }`. Its name
can't be one a voice's operator already has (`level`, `fine`, `wave`...). The
wave appears in the menus, and voices and performances store it by name. Defining it
again (say, after editing the script) changes every operator playing it. When the
script is unloaded, those operators play the sine. A performance or voice that names a
wave nobody has defined also plays the sine.

A wave of your own, like the table waves, takes one of the engine's table slots at
each setting of its parameters.

**A morph of your own.** `waves.define_morph(name, a, b, param2, label)` adds a wave
that plays two tables mixed by its amount: `a` at 0, `b` at 99, and the mix between.
`a` and `b` are each a list of harmonics' amplitudes, or a function of the second
parameter returning amplitudes (and phases), as `harmonics` above. `param2` is that
parameter (`{ name, min, max, default, label }`; left out, there is none). The amount
is the wave's first parameter, labelled Mix; velocity (`amount_velocity`) and the
`opN.amount` targets move it, and it glides across each block. Each setting of
`param2` takes two table slots.

```lua
-- from a hollow organ to a bright one, by the mod wheel
local waves, modmatrix = require "waves", require "modmatrix"
waves.define_morph("organ", { 1, 0, 0.5, 0, 0.25 }, { 1, 0.7, 0.5, 0.6, 0.4, 0.5, 0.3, 0.4 },
                   nil, "Organ")
require("synth").set_wave(1, 1, "organ", { amount = 0 })
modmatrix.route { source = "mod_wheel", target = "op1.amount", depth = 99, tg = 1 }
```

**More than two tables.** `waves.define_morph(name, tables, param2, label)` takes a list of 2
to 8 tables, each as `a` and `b` are, and the amount goes through them in order. Two functions make
such lists, so that the high harmonics come in later than the low ones:

- `waves.pd(bend, knees)`, phase distortion: a table for each of `knees`, a wave read at
  `bend(phase, knee)`, with the phase from 0 to 1. A bend that returns the phase as it is gives the sine.
- `waves.shape(curve, drives)`, waveshaping: a table for each of `drives`, the sine `x` (-1 to 1) turned
  into `curve(x, drive)`.

```lua
-- a sine folded back on itself, more and more
local waves = require "waves"
waves.define_morph("fold", waves.shape(function(x, drive) return math.sin(drive * x) end,
                                       { 0.5, 1.5, 2, 2.6, 3.4, 4.4, 5.6, 7 }), nil, "Fold")
require("synth").set_wave(1, 1, "fold", { amount = 0 })
```

Each table takes a slot, so eight for this wave, however many operators play it. For another way to make
them, `waves.cycle(y)` returns the harmonics' amplitudes and phases of any cycle `y(t)`, `t` from 0 to 1. The
built-in `pdsaw` and its like, `wsodd`, `wseven` and `wstilt` are made with these.

**Moving a blend's amount.** The modulation targets `op1.amount` to `op6.amount` move a
blend's (or the noise's) amount up or down from the voice's own (-99 to 99), without editing the voice.
The mod wheel, opening up OP2's odd harmonics:

```lua
local synth = require "synth"
local modmatrix = require "modmatrix"

synth.set_wave(1, 2, "odd", { amount = 20 })
modmatrix.route { source = "mod_wheel", target = "op2.amount", depth = 79, tg = 1 }  -- 20 to 99
```

An LFO or a curve can be the source in the same way (see [Modulation](#modulation)).
`synth.amount_offset(tg, op, x)` sets the offset directly. Loading a voice or a System
Reset puts it back to 0.

**A second LFO.** The voice's own LFO moves pitch and amplitude; a matrix LFO on
`opN.gain` moves one operator's level, so a modulator's can sweep the brightness while
the voice's LFO does vibrato. With `key_sync` it starts again at each note:

```lua
modmatrix.lfo(1, { shape = "triangle", rate = 5, key_sync = true })
modmatrix.route { source = "lfo1", target = "op2.gain", depth = 12, tg = 1 }  -- OP2 +-9 dB
```

### Algorithms of your own

Algorithms 33 to 128 are a script's: how the six operators modulate each other, and which
are heard. A voice whose algorithm is one of them plays it (Edit Voice's Algorithm goes
up to 128, with the name; a voice table has `algorithm = 33`):

```lua
local algorithms = require "algorithms"
assert(algorithms.define(33, {
  name = "fan",
  mod = { [1] = { 5, 6 }, [3] = { 5, 6 }, [4] = { 5, 6 } },  -- [op] = what modulates it
  out = { 1, 2, 3, 4 },                                       -- the operators heard
  feedback = 6,                                               -- at the voice's level
  dx7 = 22,                     -- the nearest DX7 algorithm: a packed bank keeps this
}))
```

`define` returns true, or nil and why. Any shape of the six operators plays, as long as no
operators modulate each other in a ring:

- the operators can be numbered in any order;
- an operator can be heard and modulate at once;
- feedback loops can run through several operators, and there can be several of
  them.

```lua
assert(algorithms.define(34, {
  name = "loop 4-6",
  mod = { [1] = { 2 }, [2] = { 3 }, [4] = { 5 }, [5] = { 6 } },
  out = { 1, 4 },
  feedback = { from = 4, to = 6, level = 6, trim = 2 },  -- OP4 back into OP6
  dx7 = 4,
}))
```

`feedback = { from, to }` sends `from`'s output back into `to`. The operator `to` must
lead to `from` through `mod`, each operator on the way modulating only the next. Here
OP6 modulates OP5, which modulates OP4. Only `from` may also be heard or modulate
anything else. The loop's operators are played together, one sample at a time, as the
DX7 plays algorithms 4 and 6. `from = to` is one operator feeding back onto itself, even
one that something modulates.

`level` is the loop's feedback, 0-7. Leave it out to use the voice's feedback setting. A
longer loop feeds back harder, so `trim` turns it down by that many steps, each halving
it. Its default is one step for each operator past the first, the same as the Mark I
engine's loops for algorithms 4 and 6.

`feedback` can also be a list of loops, each one an operator feeding back onto itself or
a `{ from, to, level, trim }` table. No operator can be in two loops. Each loop has its
own level; a loop without one follows the voice's feedback setting:

```lua
assert(algorithms.define(35, {
  name = "two stacks",
  mod = { [1] = { 2 }, [3] = { 4 } },
  out = { 1, 3, 5, 6 },
  feedback = { 2, 4, { from = 6, to = 6, level = 4 } },  -- OP2, OP4 and OP6 on themselves
}))
```

On the msfa engine, one of the DX7's 32 defined again this way sounds the same, sample
for sample. **On the mki and opl engines, an algorithm of your own plays with the msfa
engine's operators**, so the same definition does not have those engines' colour. The
DX7's own 32 are played by the engine chosen, as always.

They cost nothing for voices on other algorithms. Without loops, a voice on one costs
about what it does on a DX7 algorithm. A loop is computed one sample at a time, so it
costs more. On a Pi 4, with every voice on the algorithm:

| Voices on | Cost against a DX7 voice |
|---|---|
| a loop through three operators | about 1.7× |
| two such loops | about 2.1× |
| three operators each feeding back on itself | about 1.45× |

Loops on the plain sine with nothing modulating them from outside are computed for
four notes at once, which is what makes them that cheap. A loop with an operator on
another wave, or modulated from outside, is computed note by note and costs more.

Definitions are not saved with voices: keep them in a script in `SD:/lua/scripts/`, so
they are there at boot. They go when the script is unloaded, and a definition one had
replaced is back. An algorithm no script has defined plays as algorithm 1. A
single voice dump and a performance keep 33-128. A `.syx` bank holds 1-32, so it gets the
`dx7` algorithm, and the number is kept in the file beside it
([configuring.md](configuring.md#operator-waves-in-a-bank)). `algorithms.clear(n)`,
`algorithms.name(n)` and `algorithms.compile(def)` (the engine's program) are there too.

### Response curves

Velocity and each controller can go through a curve per TG before the TG uses it (the
performance's `response` table keeps them, and the TG menu's Response steps through the
named ones; the forms a curve can take are in
[Response curves](configuring.md#response-curves) in configuring.md):

```lua
local response = require "response"
response.set(1, "velocity", "soft")                   -- light touch plays louder
response.set(1, "breath_control", { { 0, 0 }, { 20, 0 }, { 127, 127 } })  -- a dead zone
response.set(1, "mod_wheel", { { 0, 0 }, { 64, 100 }, { 127, 127 }, interp = "cubic" })
response.set(1, "aftertouch", { power = 2.5 })
print(response.get(1, "velocity"))
```

A table's `interp` is `"linear"` (the default), `"cubic"` or `"step"`.
`response.table(value)` gives the 128 values, to check a curve before using it.

The named curves are point tables in `response.Named`, interpolated by the same code as
`curves.play` (`"step"`, `"linear"` or `"cubic"`). A script can change them or add its
own, and the menu then offers them too:

```lua
response.define("gentle", { { 0, 10 }, { 64, 80 }, { 127, 127 } }, "cubic")
response.set(1, "velocity", "gentle")
response.set(1, "breath_control", { { 0, 0 }, { 40, 90 }, { 127, 127 }, interp = "cubic" })
```

A table is kept as a table (a copy: `response.get` gives one), and a performance saves it
as one, `{ { 0, 0 }, { 40, 90 }, { 127, 127 }, interp = "cubic" }`.
A name a script defines is saved as the name, so that script must be loaded too. [`examples/scripts/mpe.lua`](../examples/scripts/mpe.lua)
uses them for MPE controllers: each channel's pitch bend and pressure act on its own
notes.

### Effects

The `fx` module sets every effect parameter by name, in its own units. Values are
clamped to the parameter's range.

```lua
local fx = require "fx"

fx.set("chorus", "level", 0.5)
fx.set("delay", "time_left", 300)  -- ms
fx.set("delay", "sync_right", "1/8d")  -- in time with the tempo ("off": the ms)
fx.set("eq", "high_gain", -3)      -- dB; 0 turns the band off
fx.set("reverb", "type", "dattorro")
fx.set("reverb", "size", 0.8)      -- 0..1
fx.set("dattorro", "predelay", 20) -- Dattorro's own (settings: reverb.dattorro)
fx.set("delay", "enabled", false)  -- out of the path, settings kept
fx.set("compressor", "enabled", true)  -- the master compressor (off by default)
fx.set("compressor", "ratio", 4)
fx.set("stereo", "width", 0.5)     -- the mix narrower (0 mono, 2 twice as wide)
fx.set("stereo", "position", 0.4)  -- and to the right (-1 .. 1)
fx.set("drive", "gain", 20)        -- dB: the whole mix overdriven (0: off)
fx.set("phaser", "type", "flanger")
fx.set("phaser", "mix", 0.5)       -- 0 off, 0.5 the deepest notches
print(fx.get("delay", "level"))

for _, e in ipairs(fx.effects) do  -- every effect and parameter
  for _, p in ipairs(e.params) do
    print(e.name, p.name, p.min, p.max, p.default, p.unit)
  end
end
```

Dattorro's `freeze` holds the reverb's tail, for a pad to play over. This holds it
while the sostenuto pedal (CC 66) is down:

```lua
local fx, hooks = require "fx", require "hooks"

hooks.on("midi.cc", function(channel, controller, value)
  if controller == 66 then
    fx.set("dattorro", "freeze", value >= 64)
    return true                    -- the pedal is used up here
  end
end)
```

The settings file holds every effect's
default. A performance overrides some of them: `fx.apply(perf.effects)` sets the
settings' values plus the performance's, and `fx.overrides()` lists what differs.

The *route* says which effects run, in what order, and what feeds each one. Each step
takes an effect from one bus to another. The buses are `main` (the TG mix), `reverb`
(each TG's reverb send) and `delay` (each TG's delay send). Every effect but the delay and the reverb changes its input in place (its `insert`
in `fx.effects` is true), so its two buses must be the same. The delay and the reverb add
their output to their "to" bus at their level. `fx.DefaultRoute` is the default (in order:
[configuring.md](configuring.md#effects), Effects), in the same form:

```lua
for _, s in ipairs(fx.DefaultRoute) do print(s.effect, s.from, s.to) end
```

`fx.route()` with no argument returns the route now. An effect left out does not run. A
step works on its bus as earlier steps left it. For example, to put the delay before the
chorus (so the echoes are chorused too) and EQ only what goes into the reverb:

```lua
fx.route {
  { "delay", "delay", "main" }, { "chorus", "main", "main" },
  { "eq", "reverb", "reverb" }, { "reverb", "reverb", "main" },
}
```

At boot the route comes from the settings (`sound.effects_route`), or is the default. A
route set from Lua lasts until the next boot or full reset.

### Curves

A curve moves a parameter smoothly at audio rate. Use one for a filter sweep, a swell or
a slow pan.

```lua
local curves = require "curves"

-- Sweep TG 1's filter up and down every two seconds
local slot = curves.play {
  target = "tg1.cutoff",
  points = { { 0, 20 }, { 1000, 90 }, { 2000, 20 } },     -- { ms, value }
  interp = "cubic", loop = true,
}
-- curves.stop(slot) puts the setting back
```

Targets have the same names and units everywhere: in a performance file, a CC map,
MIDI learn, a curve and a modulation route. A curve can move the targets that have an
audio-rate form:

- per TG: every numeric TG setting the engine takes, in the units a performance file
  has: `cutoff`, `resonance`, `reverb_send`, `delay_send` (0-99), `volume`, `pan`
  (0-127), `detune` (cents; steps of 2 on the DX7), `portamento.time`, `pitch_bend.range`,
  `mod_wheel.range` and the rest, but `polyphony`. Whole-number settings move in whole
  steps. Also `pitch_bend` (the wheel, -1 to 1), `op1.amount` to `op6.amount` (a
  wave's amount moved from the voice's own, -99 to 99) and `op1.gain` to `op6.gain`
  (an operator's level, -99 to 99 steps of 0.75 dB; `synth.op_gain(tg, op, x)` sets
  it directly) and `op1.pitch` to `op6.pitch` (an operator's pitch, -48 to 48 semitones added to its own;
  `synth.op_pitch(tg, op, x)`). `tg = 2`, or a name such as
  `"tg2.cutoff"`, picks the TG: a curve moves one, so it must say which. On a TG that plays
  a synth other than the DX7, its voice's parameters too;
- global: `master_volume` (0-127), and any effect parameter by its path, in its own
  units: `"reverb.level"`, `"eq.low_gain"` (dB), `"dattorro.predelay"` (ms); the master
  compressor's as `"master.compressor.threshold"` (`"compressor.threshold"` is a TG's).

### Modulation

`modmatrix` connects sources to targets: a performance keeps its LFOs and routes as
`mod`, so a sound carries its own. The format, the sources and the targets are in
[Modulation](configuring.md#modulation) in configuring.md.

From a script, `modmatrix.route { ... }` adds a route of the script's own, which goes when the
script is unloaded. `modmatrix.lfo(n, { ... })` sets one of the 8 LFOs, and `modmatrix.eg(n, { ... })` one of the 8
envelopes, in the place of the performance's of that number. That is back when the script removes its own
(`modmatrix.lfo(n, nil)`) or is unloaded. `modmatrix.set(m)` sets the performance's whole matrix. Each curve target in use takes a curve slot (256 in all,
shared with `curves`). The console's `mod` command lists the routes and what they move,
and can add, set and clear them.

A script can make a source of its own: a function the matrix calls at every update (every
5 ms) with the time in microseconds, giving the value. A random walk, for a slow drift of
the tuning (one walk for every TG here; a source per TG makes them drift apart):

```lua
local modmatrix = require "modmatrix"
local x = 0
modmatrix.source("walk", function(now)
  x = x + (math.random() - 0.5) * 0.02          -- a small step each update
  if x > 1 then x = 1 elseif x < -1 then x = -1 end
  return x
end)
modmatrix.route { source = "walk", target = "detune", depth = 4 } -- +-8 cents on the DX7
```

A performance's route can name the source too (`source = "walk"`): it is 0 until a script
makes it. A route of a script's own can take the function itself as its `source`. A
source should be quick: a few microseconds (LuaJIT runs a step like the one above in well
under one). One that fails or gives anything but a number is turned off (0 from then on)
and the error logged; the other sources go on. Its script's unloading takes it out. The
console's `mod` command shows each script source and its longest call.

For drift without a script, an LFO of shape `smooth` at a low rate does much the same:
`{ shape = "smooth", rate = 0.2 }`.

[`examples/scripts/lfos.lua`](../examples/scripts/lfos.lua) uses five LFOs on one TG at once. Two operators' gains move
against each other. A random drift moves the detune and pan. A key-synced vibrato is
scaled by the mod wheel (a source of the script's own), and a filter LFO runs in time with
the tempo.

### Envelopes in Lua

A curve of `opN.gain` can be an envelope. [`examples/scripts/dx7eg.lua`](../examples/scripts/dx7eg.lua) works out the
DX7's EG in Lua with the engine's own arithmetic. It gives the same levels as the
engine's, block for block, at every rate, level, rate scaling and sample rate. Each
envelope is a few straight lines: a decay is one line, and an attack is one line for each
6 dB of level. So a whole envelope comes to 2-25 curve points, worked out in well under a
millisecond on a Pi 4.

The script opens each operator's own EG: levels 1-3 at 99, rates 2 and 3 at 99, rate 1
kept. It then moves the gain by the difference. The gain moves in 0.75 dB steps and the
curve is read once per audio buffer. Past the first few milliseconds of an attack, the
sound comes within about 0.5 dB of the engine's own EG (0.2 dB on average).

A curve moves a whole TG, so the script gives each note a TG of its own. The same approach
gives an EG with more stages, loops, or levels set from MIDI, where the voice format has
none.

## Performances

A performance is the settings of every TG, plus any effect settings of its own. Lua can change a performance
at three points: the TGs while it plays, the settings as it loads, and its files.

### Change the TGs while they play

`synth.set(tg, path, value)` and `synth.get(tg, path)` change and read the current TGs.
They take every TG setting of a performance file, by its path and in the file's form:
`volume`, `bank` (1-16384), `voice` (1-32), `channel` (1-16, `"omni"` or `"off"`),
`mono` (true or false), `polyphony` (0-64; 0: `engine.polyphony`), `phase` (`"random"` or `"sync"`), `portamento.mode` (`"fingered"` or `"full_time"`), `note_low`,
`note_filter.every`, `delay_ms`, `device`, `response.velocity`, ... (the `set:` action
uses them too). A number out of range is kept to it; a value of the wrong kind is
refused, and `set` returns nil and the reason. Saving the performance writes what the
TGs have at that moment, so these changes are saved with it:

```lua
local synth = require "synth"

synth.set(1, "detune", -7)                -- TG 1 a little flat (-99 to 99: cents, steps of 2 on the DX7)
synth.set(2, "detune", 7)                 -- TG 2 a little sharp
synth.set(1, "pitch_bend.range", 12)
synth.set(1, "portamento.mode", "full_time")
synth.set(1, "mod_wheel.pitch", true)
synth.set(2, "voice", 12)
synth.set(2, "note_low", 60)              -- TG 2 plays from middle C up
print(synth.set(2, "channel", 17))        -- nil   channel: 17 is not a value of it
```

`synth.Names` lists every path.

### Play one TG

`midi.note_on` plays the TGs on a channel. `synth.note_on` plays one TG, whatever its
channel, for a script that shares the notes out itself (a round robin, a voice allocator). The TG's
note limits, their fade, its note filter and its shift hold for these notes too:

```lua
synth.note_on(3, 60, 100)                 -- TG 3 alone; its channel may be "off"
synth.note_off(3, 60)
synth.silence(3)                          -- every note of TG 3 cut at once
```

`synth.voice_update(tg, voice, ext)` changes a TG's voice under the notes it is playing
(only the bytes that differ are written), where loading a voice ends them.

### Change a performance as it loads

`performance.load` gets each performance after its file is read and before it is
applied. Anything a handler changes is applied as if the file had said it:

```lua
hooks.on("performance.load", function(perf)
  for tg = 1, #perf.tg do
    perf.tg[tg].detune = (tg % 2 == 0) and 5 or -5
    perf.tg[tg].pitch_bend.range = 12
  end
end)
```

`perf` has the file's own form, with every setting present and valid. Each `perf.tg[tg]`
has the fields of a TG in the file (`volume`, `channel` as 1-16, `"omni"` or `"off"`,
`pitch_bend = { range, step }`...), and `perf.effects` and `perf.midi_thru` are as in
the file. The full list is `M.tg_schema` in [`src/lua/perffile.lua`](../src/lua/perffile.lua), also shown in
[configuring.md](configuring.md).

`performance.applied` runs once the performance is in place. Use it to adjust the live
TGs instead.

### Load, save and manage

```lua
local performance = require "performance"

performance.select(4)            -- load performance 4 of the bank
performance.bank_select(2)       -- go to bank 2
performance.save_as()            -- overwrite the current performance's file
performance.save_as(true)        -- save as the default (performance.lua)
performance.save_new("Wide")     -- save as a new performance, "Wide"
performance.delete(5)
print(performance.name())         -- the current one's (performance.name(4): number 4 of the bank)
```

These calls don't wait for the job to finish. A load or save then runs a step at a time
over the next few main-loop passes, so MIDI keeps being handled meanwhile. To act when it
is done, give a function as the last argument: it is called once, with `true`, or with nil
and why (the card is full, say, or a later load took its place before it began):

```lua
performance.save_as(false, function(ok, why) print(ok and "saved" or why) end)
```

They are done in the order they are asked for, so a load after a save cannot lose what is
saved. A file that did not load is not written over: a save to it is refused, with a word,
until it is mended and loaded again, or the performance is saved as a new one.

`performance.wanted()` is the performance asked for last (`performance.current()` until
one is), so a script that steps through them can count on while a load runs.

### Performances as tables, and checkpoints

`performance.capture()` returns the current settings as a performance file's table: the
data a save would write. `performance.apply_table(t)` applies such a table, as loading a
file would. A table can come from `capture`, be written by hand, or be built by code:

```lua
local performance = require "performance"
local t = performance.capture()
t.tg[2].volume = 90
performance.apply_table(t)

performance.apply_table {        -- what is left out takes its default
  tg = { { channel = 1, voice_data = { name = "PAD", algorithm = 1 } },
         { channel = 1, bank = 1, voice = 12, note_low = 60 } },
}
```

`performance.apply_table` leaves the current performance as it is, so a save still writes to
its file. To go back to an earlier performance and its file, keep `performance.where()`
with the table and give both: `performance.apply_table(t, where)`.

A checkpoint is the whole configuration: the performance, the master volume, the tune
offset, any tunings, and the settings changed since boot (`config.set`). It doesn't
include the notes sounding or the scripts loaded.

```lua
local config = require "config"
config.set("midi.program_change", false)   -- "live": applied now
config.set("engine.polyphony", 12)         -- "reboot": read only at boot, so not applied
                                           -- (SD:/minidexed.lua is not written)
config.set("midi.program_change", nil)     -- back to the settings file's
print(config.get("reverb.size"), config.changes())
```

A setting a script changes is the script's, as its hooks are: when the script is unloaded
(a System Reset unloads them all, then loads the boot's again) it goes back to what it was,
unless the menus, the console or a CC set it since. `config.changes()` and the checkpoints
leave out what scripts set.

A module whose settings can change at once registers a handler,
`config.on_change({ "mysection" }, function(cfg, path) ... end)`, next to the code
that reads them: each built-in module does so at its end. A script can follow any
setting the same way (`config.on_change("reverb", ...)`): every handler that matches
runs, the built-in ones too, and a script's handlers go when it is unloaded.

```lua
local checkpoint = require "checkpoint"
checkpoint.save(1)        -- keep it as slot 1, and write SD:/checkpoints/1.lua
checkpoint.load(1)        -- back to it (from the card after a reboot)
local cp = checkpoint.take()     -- a plain table: checkpoint.restore(cp [, done]) applies it
```

Buttons can do the same with the actions `checkpoint_save:N` and `checkpoint_restore:N`.

## The card in RAM

With [`boot.sdram`](configuring.md#the-card-in-ram) files are read and written as ever, in memory. A script that has saved something and wants it on the card asks for a sync:

```lua
local sdram = require "sdram"

local asked, why = sdram.sync(function(ok, why)   -- after the saves asked for before it
  print(ok and "on the card" or why)              -- (another card is in, say)
end)                            -- nil and why in readonly, iron and the lockdowns
local s = sdram.status()        -- s.state ("off", "loading", "on"), and in KB s.unwritten (not on the
                                -- card yet), s.held, s.room (what can still be written)
```

The notes wait while it writes: ask for it between songs. Without `boot.sdram` it does nothing, and says true. `require("card").locked()` says whether a
save will be refused.

## Recording

```lua
local record = require "record"

record.start()                  -- once mode: from empty (record.mode in the settings)
record.stop()                   -- stops; then saves, if record.save_on_stop
record.stop(true)               -- stops and saves, whatever the settings say
local ok, path = record.save()  -- what is held, to the next free NNNN.wav
record.save("take 2")           -- or to take 2.wav (in the same folder: record.naming);
                                -- refused if there is a take 2 already
record.abort()                  -- a save stopped, its file removed, the recording kept
local s = record.status()       -- s.state, s.seconds, s.max_seconds, s.peak, s.clips,
                                -- s.file (the last saved), s.next_file, s.saving.done/.total,
                                -- s.midi (MIDI messages that came in, kept for the .mid),
                                -- s.writing (the file a recording goes to as it is made)
local hardware = require "hardware"
print(hardware.name(), hardware.session, hardware.session_name)  -- tiger 5a0f... acre-ruby
```

`record.status().state` is `"off"`, `"idle"`, `"recording"`, `"full"` (once: the memory
filled), `"held"` (stopped, not saved: a loop too, after a save that was stopped or
failed), `"saving"` or `"saved"`. The hook point `record.changed` runs at each change:

```lua
hooks.on("record.changed", function(state, status)
  if state == "saved" then print("saved " .. status.file) end
end)
```

`record.save` returns at once; the file is written over the next moments with the sound
muted, and the main loop runs about four times a second meanwhile (the display, an
abort).

With `record.save = "background"` in `minidexed.lua` (in a script: `config.set("record.save", "background")`; there `record.save` is the function above) nothing is muted and all goes on. In once mode the file is begun by
`record.start`, which gives `nil` and why if there is nowhere to write; a second `record.start` goes on in another file with
the next sample; `record.stop` ends it, and `record.save` and `record.abort` are refused, as it is in its file already.
`max_seconds` is then 0 (as long as there is room). In loop mode `record.save` works as above, while the loop goes on. The settings are in [Configuring: Recording](configuring.md#recording).

## Phrases and MIDI files on the beat

`sequence` plays notes and other events at beats: from a MIDI file, or made by your script. You say what happens at which
beat, and it takes care of the timing: the notes are given to the sound engine a little early, each with its exact time, so
they are on the beat even while the main loop is busy.

```lua
local sequence = require "sequence"

local seq = assert(sequence.load("SD:/songs/drop.mid"))
seq:play { at = "bar", loop = true }    -- on the next bar, in time with tempo.beat()

seq:mute(3)                             -- track 3 (a file of one track: channel 3)
seq:mute(3, false)
seq:transpose(5)                        -- a note that sounds is still ended properly
for e in seq:between(16, 32) do         -- change what is to come
  if e.kind == "note" then e.velocity = e.velocity * 0.7 end
end
seq:add(24, "note", 1, 60, 100, 0.5)    -- at beat 24, half a beat long
seq:stop()
```

A phrase of your own, and another that takes its place at the next bar:

```lua
local sequence = require "sequence"

local function phrase(notes)
  local seq = sequence.new()
  for i, note in ipairs(notes) do seq:add(i - 1, "note", 1, note, 100, 0.5) end
  return seq
end

local verse, chorus = phrase { 48, 51, 55, 51 }, phrase { 53, 56, 60, 56 }
verse:play { at = "bar", loop = true }
-- later: the verse goes on until the bar, and ends there
chorus:play { at = "bar", loop = true, replace = verse }
```

A function can be an event. Here it writes the next bar as this one plays:

```lua
local sequence = require "sequence"
local seq = sequence.new()

local function bar(at)
  seq:clear(0, at)                      -- (what has been played)
  for i = 0, 7 do seq:add(at + i / 2, "note", 1, 48 + math.random(0, 12), 90, 0.4) end
  seq:add(at + 3, function() bar(at + 4) end)
end
bar(0)
seq:play { at = "bar" }
```

What an event has in it: `beat`, `kind`, `channel`, `part`, and by its kind

| `kind` | Fields, in the order of `seq:add(beat, kind, ...)` |
|---|---|
| `"note"` | `channel`, `note`, `velocity` (100), `length` in beats (1) |
| `"cc"` | `channel`, `cc`, `value` |
| `"program"` | `channel`, `program` (0-127) |
| `"bend"` | `channel`, `value` (-8192 to 8191) |
| `"aftertouch"` | `channel`, `value` |
| `"poly_aftertouch"` | `channel`, `note`, `value` |
| `"sysex"` | `bytes`, from F0 to F7 |
| a function: `seq:add(beat, fn)` | called as `fn(beat, seq)` |

Change any field but `beat`; for that there is `seq:move(e, beat)`. `seq:remove(e)` takes one out.

**What to expect**

- **How soon a change is heard:** at once, but for the last 30 ms before a note (`sequence.LookAhead`), which the engine has already.
  A mute also ends the part's notes that sound.
- **What is exact:** the notes of the synth itself, to about 3 ms however busy the main loop is up to those 30 ms. Bends,
  pedals, the mod wheel and your functions come at the main loop's next pass, usually within a millisecond or two.
- **The transport:** Stop silences it, Continue goes on, Start begins again from the top, and Song Position moves it. A tempo that changes is
  followed. While a lost MIDI clock holds the beat, it waits. The internal tempo's beat has no Stop: call
  `seq:stop()` yourself, in the hook `tempo.stop`.
- **A file's own tempo** does not count: a beat is a beat. `seq.bpm` is the tempo it starts with, and
  `sequence.load(path, { timing = "file" })` keeps its changes of tempo, as beats at the file's first one: how fast these go is
  still `tempo`'s (`tempo.set_bpm(seq.bpm)` for the file's own). `tracks = "all"` or `{ 1, 3 }` chooses its tracks.
- **A loop** is as long as the file, or the last event, in whole bars. A pedal let go or a controller just on a file's last bar line is played right before it. `seq.length = 8` makes it 8 beats, and `sequence.new { bar = 3 }` a bar of 3. With none given a bar is
  the file's own time signature, or else `tempo.bar()`. `at = "bar"` waits for the music's bar line, whatever the file says.
- **A long file** is read in the background, some ms at a time. You can call `play` at once, and it starts when the file is read.
- **Your other scripts do not hear it,** which is what keeps it exact. `seq:play { to = "hooks" }` sends it through them, as if
  it came in: chords, transpose and arpeggio work on it then, and so does a recording's "MIDI in" track. `to = "ttyS1"` plays another instrument.
  Both go out as the main loop gets to them, so not to the same precision.
- **The same key held by a player on the same channel** ends when either lets go. Give a sequence a channel of its own.

It stops with a panic, and as your script is unloaded. The full list is at the top of
[`sequence.lua`](../src/lua/sequence.lua); [`cues.lua`](../examples/scripts/cues.lua) is a whole script around it. To hear a recording
as it was played, with its own times and devices, use `smfplay`:

### Playing a MIDI file

`smfplay` plays a Standard MIDI File (a recording's `.mid`, or one from a DAW) as if it
came in: the hooks, your scripts, the routing and the TGs see it as live MIDI.

```lua
local smfplay = require "smfplay"

smfplay.play("SD:/songs/backing.mid")                  -- once, at the file's tempo
smfplay.play("SD:/songs/backing.mid", { loop = true, tempo = "live" })
                                -- round and round, at tempo.bpm() (a MIDI clock's, if one drives)
smfplay.stop()                  -- the notes it holds let go
local s = smfplay.status()      -- s.state ("stopped", "loading", "playing"), s.file,
                                -- s.position and s.length (ms)

-- A recording again, as it was played, through the sound it had or a new one:
local take = "SD:/recordings/tiger/acre-ruby/0007.mid"
smfplay.play(take, { patch = true, record = true })
                                -- patch: its 0007.lua put in first;
                                -- record: recorded while it plays, saved when it ends
smfplay.play(take, { record = true })  -- the same playing, through the sound as it is now
```

A recording's file plays its "MIDI in" track only (its TG tracks would play every note
twice), from the devices it names, so a script that tells your keyboards apart still
does; `tracks = "all"` or `{ 1, 3 }` and `device = "NAME"` choose otherwise. Format 0
and 1 files are played; a file that is cut short or damaged is refused, never half
played. A panic stops it, but not the All Notes Off messages of the file itself. Stopped
before its end, a recording made with `record = true` stops too, and is saved if
`record.save_on_stop` is on; `record` with `loop` is refused, as it would never end. The console command `play FILE [loop] [live] [patch] [record]`
and the action `play_recording` (the last recording's MIDI file, into the TGs as they
are now) do the same.

## Extending the UI

### A menu item

```lua
local hooks = require "hooks"
local menu = require "menu"

local amount = 0

hooks.on("menu.build", function(menus)
  menu.add(menus.main, menu.value_item {
    name = "Echo Repeats", min = 0, max = 8,
    get = function() return amount end,
    set = function(v) amount = v end,
  })
end)
```

`menus` holds every menu: `main`, `tg`, `effects`, `performance`, `midi`,
`edit_voice` and the rest. Add items to any of them, or change or remove existing ones.
A TG that plays another synth than the DX7 has a TG menu of its own, and the hook runs once more for that
synth's menus: so make the items in the handler, as here, and they are in each.
An item's name has 14 letters at most.
`menu.add(list, item)` puts an item at the end of a list; `menu.add(menus.main, item, "Performance")`
puts it after the item of that name (at the end, if there is none).
Pass `format = function(v) return v .. " ms" end` to change how the value is shown.
For one of a list, give `choices = { 1, 2, 4, 8 }` in place of `min` and `max`: `get` gives, and `set` and `format`
take, one of them.

Whatever has a name as a target (`targets.find`: a TG setting, a
voice parameter, an effect's parameter, a setting) needs no `get` or `set`:

```lua
hooks.on("menu.build", function(menus)
  menu.add(menus.main, menu.target_item("Fade", "performance.fade_ms"))
  menu.add(menus.tg, menu.target_item("Bend", "tg{tg}.pitch_bend.range"))
end)
```

`{tg}` is the TG whose menu the item is in. Its range, its steps and how it shows are the
target's own; MIDI learn and undo work on it as on the menus' own items.

`menu.command_item { name = "Store", run = fn, format = fn }` makes an item that runs
`run()` on Select; `format()` gives the line it shows. With `ask = fn`, a text that `ask()` gives
("Clear loop 1?") is asked first, No or Yes; nil runs it at once.

`menu.submenu_item("Echo", { item, ... })` makes a submenu of items, which goes round at its ends (`wrap = false` in the list: it stops). A list with a function `fill` is given
its items each time it is opened: `{ fill = function(items) ... end }`.

`menu.message("Echo", "Repeats", "4")` shows a short message over the menus, which go on
underneath: a key ends it (`menu.dismiss()` from code), else its time (`menu.MessageTime`
ms, or a fourth argument). The HDMI screen's menu panel has it on its last row.

`menu.welcome("Hello\nthere")` shows a welcome, as at power on (the `display.welcome`
setting): each line centred, held over whatever the menus write until someone turns a
knob, presses a button or a PC key. A PC key, or what the menus would have, only ends it (as do those that follow it
until there has been none for `menu.WelcomeQuiet` ms: 0, so the first one alone); another action is done as well; `menu.welcome("")` ends it from
code.

The menus themselves are a table, `Menus` in [`src/lua/menu/layout.lua`](../src/lua/menu/layout.lua): each menu by its
name, a list of items. To reorder, rename or drop items, change it in `SD:/lua/startup.lua`,
which runs before the menus are built:

```lua
local layout = require "menu.layout"
local tg = layout.Menus.tg

layout.remove(tg, "volume")                             -- no Volume: the item that edits it
layout.remove(layout.Menus.save, "@save overwrite")     -- no Overwrite: a screen and what it is for
table.insert(tg, 1, { "Bend", "pitch_bend.range" })     -- a TG setting (the menu's prefix is "tg{tg}.")
layout.Menus.main[3][1] = "FX"                          -- Effects, renamed
table.insert(layout.Menus.main, { "Mine", menu = {      -- a menu of your own
  { "Fade", "performance.fade_ms" }, { "Size", "reverb.size" }, { "Volumes", "all.volume" },
} })
table.insert(layout.Menus.midi, 3, { "Thru2 In", "@thru", "2.from" })   -- a second thru route
table.insert(layout.Menus.midi, 4, { "Thru2 Out", "@thru", "2.to" })
```

`layout.Menus.tg` and `edit_voice` are those of the kernel's first synth, the DX7. Each other synth has its own, as
`layout.of(core).Menus`. To take Volume out of every TG's menu:

```lua
local layout, cores = require "menu.layout", require "cores"
for _, core in ipairs(cores.list) do layout.remove(layout.of(core).Menus.tg, "volume") end
```

[`examples/startup/classroom.lua`](../examples/startup/classroom.lua) is a whole one, for a box that many use.

The file says what an item may have. `layout.insert(layout.Menus.tg, "detune", item, ...)` puts items
after the one that edits a path, whatever it is called. `layout.Looks` is how a value steps and shows, by its
target's name (`layout.Looks.cutoff = { step = 5 }`). A copy of the file as
`SD:/lua/menu/layout.lua` replaces it altogether; a copy made before `Menus` was a table has
to be made again.

### A new action for buttons

Actions are what buttons and encoders run (see [configuring.md](configuring.md)). A
script can add its own:

```lua
local actions = require "actions"

local transpose = 0             -- semitones: a midi.note_on hook adds it to the note
actions.register("transpose_up", function(amount)
  transpose = math.min(transpose + (amount or 1), 24)
end)
actions.register("transpose_down", function(amount)
  transpose = math.max(transpose - (amount or 1), -24)
end)
```

`fn(amount, steps, arg)` gets the action's number (`transpose_up:12`), an encoder's steps
(nil for a button) and the text after the colon. It may return false when it had
nothing to do: `actions.run` returns false then, and a PC key bound before the menus
(`pckeyboard.BeforeMenus`) does what it would without that binding.

Then bind them in `minidexed.lua`:

```lua
controls.buttons = {
  { pin = 5, click = "transpose_up" },
  { pin = 6, click = "transpose_down" },
}
```

`actions.run("volume_up:4")` runs any action from a script.

### Driving the menus your own way

`menu.event(name)` sends a menu event (`up`, `select`, `back`, ...) and `menu.go(path)`
goes to an item by name (`menu.go("/TG1/Voice")`; the action `goto:PATH` does the same
from a button). `menu.current()` tells what is shown:

```lua
local item, editing = menu.current()
-- editing true:  item's own screen is shown (a value): up and down change it
-- editing false: a list is shown and item is highlighted; item.menu if it opens one
--                (on the Back row that ends a list: item.name is "Back", and menu.list().on_back is true)
```

[`examples/scripts/twoknobs.lua`](../examples/scripts/twoknobs.lua) uses these for two encoders: one moves through the
items, the other changes the value of the item shown.

`menu.path()` gives the screen shown as a path (`"/TG1/Cutoff"`), so
`menu.go(menu.path())` comes back to it later. When a `menu.build` hook is added or goes, the
menus are built again and stay at the same place (at Home if that is gone).

A view of its own (the HDMI screen's menu is one) reads the values behind the items and
sets them through the menus, so the display, the encoder and the view stay in step:

| Call | Does |
|---|---|
| `menu.value_at(i [, r])` | item `i` of the list shown: its record (below), or nil (a submenu, a command). What has a screen of its own (Store, a command, a question) has one while that is open, with `own` true: its text (`"Delete Main? No"`) |
| `menu.value([r])` | while a value's screen is shown: its record, with `item` added; nil in a list, or on a screen that edits no value (Store, the performances) |
| `menu.set_value(v)` | sets the value shown to `v` (held to its range, whole if its step is) through its own setter, as one step to undo, and redraws: `true`, or nil and why (no value shown, or one not set by number: a voice chosen by name) |
| `menukeys.nudge(n [, fine])` | the value shown `n` steps up (down if `n < 0`), as `n` turns; `fine`: by 1 where a step is larger (Volume's 8): `true`, or nil and why |
| `menukeys.set_default()` | the value shown back to its default, if it has one (TG settings, effects, `value_item`'s `default`): `true`, or nil and why |
| `menu.shown_text()` | the three lines last written (line 1, line 2, the value) |
| `menu.undo()`, `menu.redo()` | the last change made through the menus back, or again, its item shown: `true`, or nil and why (nothing to undo, or a performance the menus load is still loading). The actions `undo` and `redo` do the same, and show why not |
| `menu.undo_count()` | the steps that can be undone, and redone |
| `menu.choices()` | the names to choose from: `{ title, names, current, choose }` (`choose(k)` sets name `k`, as one step to undo; in a list it highlights item `k`, as Up and Down would), for a list, a value with named steps, a voice (the bank's), a bank, a performance; nil if none |
| `menu.text()` | while a name is entered (a voice's, a new performance's): `{ text, position, size }`, else nil |
| `menu.set_text(text, position)` | the name entered and its cursor set (characters it may not have become spaces), and redrawn: `true`, or nil and why. A voice name is written at once, and undone as one step |

A record's fields (`r`, if given, is filled and returned instead of a new table, for a
view that reads every item each frame; read it at once):

- `value`: the number the item steps; nil for a value shown but not set by number (a
  voice by name, a name typed);
- `p`: its range, `{ min, max, step, default, next, format, undo, valid }`;
- `text`: as the LCD shows it;
- `kind`: `"number"`, `"names"` (a few steps, each a word: Poly, Mono), `"switch"`
  (Off, On) or `"text"` (no number); `names`: the text of each step (names, switch);
- `steps`: how many steps it has (nil: stepped by `p.next` alone); `default`: its
  default's number (nil: none);
- `picture`: true if its text is a picture of it (Volume's bar); `cursor`: the cursor's
  place in a name typed (from 0); `get`: an operator's other parameters (`p.format`'s
  second argument).

`menukeys.nudge` and `set_default` are in `menukeys` (the PC keyboard on the HDMI
screen's menu), which needs no screen: a view of its own requires it for them.
`menukeys` opens a value's list of names with Enter on any value that has named steps.
Its keys are tables a script may change (`menukeys.Keys`, `TextKeys`, `PickerSteps`,
`SearchKey`: the header of [`lua/menukeys.lua`](../src/lua/menukeys.lua) lists them).

The hook `menu.shown (line1, line2, value)` runs after each write of the display.

Undo keeps the last 200 changes made through the menus (`menu.UndoSteps`), whatever made
them (the encoder, the keys, `menu.set_value`). Steps on one item less than
`menu.UndoRun` ms (700) apart are one (a sweep of the encoder). A program, a bank,
Randomize, or All TGs' value is one step: each TG's voice (or value) is kept and put
back at once. A step that changed nothing is not kept. Those of a script's own items go when the script is
unloaded or loaded again. A performance loaded from the menus is one step too: a checkpoint
([`lua/checkpoint.lua`](../src/lua/checkpoint.lua)) whose performance the load itself takes, so the key does not wait
for it. CCs, OSC and scripts are not recorded, and a performance loaded otherwise (by
MIDI, from the console) clears it all.

### More display rows

On a display with more than two rows (`display.rows = 4` for a 20x4 HD44780 or a
128x64 SSD1306), the menus use rows 1 and 2. A script fills the rest, or changes any of them:

```lua
local hooks = require "hooks"
local display = require "display"
local synth = require "synth"
local sched = require "sched"

hooks.on("display.draw", function(rows, columns)
  rows[3] = synth.voice_name(1)
  rows[4] = ("Voices %d"):format(synth.voice_count(1))
end)
sched.every(200, display.redraw)   -- the voice count changes as notes play
```

Each row is cut or padded to the width. The hook runs whenever the menus draw. Call
`display.redraw()` when the script's own data changes, from a `sched.every` task say;
only the characters that changed are sent.

### A USB keyboard your own way

Every key report from a USB PC keyboard goes to the `keys` hook first:

```lua
hooks.on("keys", function(report, n, device)
  local modifiers, first = report[0], report[1]   -- report[1..6]: the keys down
  if first == 0x3A then require("actions").run("goto:/TG1/Voice") return true end  -- F1
end)
```

Return true to use the report up. A report holds the whole state: a key is pressed when its code first appears.
Without that, [`pckeyboard.lua`](../src/lua/pckeyboard.lua) plays notes on two rows of letters and works the menus with the arrows. Its tables can be changed:

- **`pckeyboard.Enabled = false`** stops all of it.
- **`pckeyboard.Bindings[mods][code] = "action"`** gives a key an action. The codes have names:
  `require("keycodes").F5`, `keycodes.letter "Q"`. `mods` names the modifiers held: `""` (none), `"shift"`, `"alt"`
  (with Shift or not), `"ctrl"` or `"ctrl_shift"`. So `Bindings.alt` has Alt+↑ ↓ (`press_up`, `press_down`),
  `Bindings.shift` the same and Shift+Tab (the TG before), and `Bindings.ctrl` Ctrl+Z `undo`, Ctrl+Y `redo` and
  Ctrl+C `panic`. A key with Shift or Alt and no binding there is looked up in `Bindings[""]`. A key with Ctrl plays no note.
- **`pckeyboard.BeforeMenus`**, keyed the same, comes before the menus' keys: Shift+Page Up, Page Down and End page
  the screen's log, Ctrl+Page Up and Page Down its tables (`table_page_up`, `table_page_down`). It waits while the
  menus' list to choose from, number field or a name being typed has the keys (`menukeys.modal()`). An action there
  with nothing to do (no log or table shown: it returns false) leaves the key to the menus and `Bindings`.
- **`pckeyboard.Anywhere`** lists the actions (`panic` alone at first) whose key works whatever has the keys: a
  page, a console, a name being typed.
- **`pckeyboard.Keys[code] = semitones`** moves the notes, from the C of the octave `pckeyboard.octave`, which the
  keypad's * and / change (`octave_up`, `octave_down`). `pckeyboard.Octave`, 2, is C2 at the start.
- **Repeats:** with the menus on the screen, a held arrow (or Backspace, Delete, Page Up/Down) repeats after
  `pckeyboard.RepeatDelay` ms (400; 0: never), every `pckeyboard.RepeatEvery` ms (50), for at most
  `pckeyboard.RepeatMax` ms (30000: in case a release is lost).

Enter and the keypad's Enter select. F12 runs `console`, the screen's Lua console (it does nothing while none is
shown), and F11 `console_view`, one over the whole screen.

### A game controller your own way

Each button of a USB game controller (`upad1` to `upad4`, [`lua/gamepad.lua`](../src/lua/gamepad.lua)) goes to
the `gamepad` hook first, pressed and let go:

```lua
hooks.on("gamepad", function(n, name, down, state)
  if name == "x" and down then require("actions").run("goto:/Effects") return true end
end)
```

Return true to use it up (a stick has no hook: `false` in the bindings frees it). Without that, the button does what it is bound to: the
settings' `gamepad.bindings` (see [configuring.md](configuring.md#game-controllers)),
over `gamepad.Bindings`, the defaults. A script can put its own over both, taken away
when it unloads:

```lua
local gamepad = require "gamepad"
gamepad.set_bindings { a = "note:60", b = "chord:62+65+69", ["lb+a"] = "note:72", right_y = "cc:74", left_x = false }
```

`gamepad.state(n)` is pad n's state as last read (every `gamepad.Interval` ms, 10):

- `buttons`: those held, `{ a = true, ... }`;
- `axes`: `left_x`, `left_y`, `right_x` and `right_y` from -1 to 1 (right and up positive, 0 within
  `gamepad.DeadZone` of the middle), `lt` and `rt` from 0 to 1;
- `raw`: each axis from 0 to 1, in the pad's order;
- `known`: whether MiniDexed knows the pad (Xbox 360, One and Series, PS3, PS4, Switch Pro);
- `vendor` and `product`.

A pad that is not known has its buttons as `b1`, `b2`, ..., a D-pad as `up`, `down`, `left`, `right`, and its axes
as `axis1`, .... Name them, for a PS5 DualSense say, and it plays as the known ones do:
`gamepad.Maps["vvvv:pppp"] = { buttons = { [1] = "a", ... }, axes = { [1] = "left_x", ... } }`, with its vendor and product numbers.

`gamepad.value(n, name)` reads one control, and `gamepad.pads()` lists the pads there. `gamepad.rumble(n, mode)` (0 off, 1 low, 2 high) and
`gamepad.led(n, mode)` (0 off, 1 to 10: an Xbox 360 pad's quarter lit, 1 to 4) are
true if the pad has them. Each control is also a mod matrix source: `pad1_left_x`,
`pad1_rt`, `pad1_a` (0 or 1), `pad2_axis3`.

### The HDMI screen

The screen, its panes, panels, themes and Lua console are set up in
[configuring.md](configuring.md#hdmi-screen), where there are examples of panels and of a widget that a script draws
(`panels.widget`). For scripts, the headers of the modules list every call:

- [`lua/panels.lua`](../src/lua/panels.lua): framed panels of widgets, the way
  [`examples/scripts/hdmilayout.lua`](../examples/scripts/hdmilayout.lua), the default dashboard, fills the screen. Begin here;
- [`lua/screen.lua`](../src/lua/screen.lua): panes, text in colours, boxes, pictures. `screen.layout(panes)` is a layout
  of the script's own, `screen.layout()` the setting's again;
- [`lua/themes.lua`](../src/lua/themes.lua): the colours by role;
- [`lua/keycodes.lua`](../src/lua/keycodes.lua): a PC keyboard's key codes by name.

Whatever a script lays out or colours goes when it is unloaded, and the layout before its own is back.

For large text, status badges and flashing colours, see [Make a stage display](hdmi_stage.md).

### Hardware of your own: GPIO, I2C and SPI

`gpio.read(pin)` and `gpio.write(pin, level)` work single pins: extra buttons, LEDs, a
button matrix scanned from a `tick` hook. The Pi has no analog inputs, so knobs, faders
and more inputs come through I2C or SPI chips:

```lua
local i2c = require "i2c"
local sched = require "sched"
local actions = require "actions"

-- An ADS1115 ADC at 0x48: channel 0, a knob, read 50 times a second
local last, silent = nil, false
sched.every(20, function()
  i2c.write(0x48, { 0x01, 0xC3, 0x83 })           -- start a conversion of AIN0
  local b, why = i2c.write_read(0x48, { 0x00 }, 2)        -- the last result
  if not b then
    if not silent then print("the ADC at 0x48: " .. tostring(why)) end    -- (once)
    silent = true
    return
  end
  silent = false
  local x = b[1] * 256 + b[2]
  if x >= 32768 then x = 0 end                    -- (a signed number: a little below 0 V)
  local v = math.floor(x / 256)                   -- 0-127
  if v ~= last then last = v; actions.run("set:tg1.cutoff=" .. math.floor(v * 99 / 127)) end
end)
```

**To begin with something that works,** take [`sensor.lua`](../examples/scripts/sensor.lua): this and the route below in one, smoothed, and it
says in Problems when the converter does not answer.

**Not over 3.3 V, nor below 0,** on any pin of the Pi or of a chip that has its supply: a synthesizer rack's voltages are far beyond both.

`set:` changes the setting, in steps, and a save keeps where it was. For a voltage that moves a sound, make it a source of the
[modulation](#modulation) instead: it glides, and the setting stays:

```lua
local modmatrix = require "modmatrix"
local level = 0                                    -- 0 to 1: set it where the ADC is read, x / 32767
modmatrix.source("cv1", function() return level end)
assert(modmatrix.route { source = "cv1", target = "op2.gain", depth = 12, tg = 1 })    -- (assert: a target spelt wrong is a Problem)
```

`i2c.write`, `i2c.read(address, n)` and `i2c.write_read(address, bytes, n)` return nil
and a reason on failure ("no answer" if nothing is at the address); `i2c.scan()`
lists the addresses that answer. The bus (GPIO 2 and 3, 400 kHz) is shared with an
I2C display and the DAC.

`hardware` says whether MiniDexed's own hardware is there (the HDMI dashboard lights
an indicator for each). Each function returns true, false or nil, and a reason:

- `hardware.encoder(slot)`: `controls.encoders[slot]` (1 is the menu's) has sent a
  detent or a switch press. An encoder sends nothing until it is used, so false means
  "not yet".
- `hardware.display()`: the display answers on I2C (an HD44780 on a backpack, an
  SSD1306), asked every 3 s at most. An HD44780 on GPIO pins or an ST7789 on SPI is only
  written to, so it gives nil.
- `hardware.dac()`: with `sound.device = "i2s"`, a DAC answered on I2C when the sound
  started (a PCM512x or WM8960). I2S itself only sends, so a DAC with no I2C (a
  PCM5102A) gives false.

It also identifies the board, read once at start-up and logged:

- `hardware.serial`: the Pi's serial number, 16 hex digits, set at the factory
  (`"10000000cc1c64ca"`); nil if unknown.
- `hardware.serial8`: its last 8 digits, the part that differs between boards.
- `hardware.animal`: the board's animal (`"Rabbit"`), from [`animals.lua`](../src/lua/animals.lua)'s 256. The
  network uses it when another unit has the hostname.

`net.name()` gives the name the unit has on the network (without `.local`).

`spi.transfer(bytes, { cs = 0, clock = 1000000, mode = 0 })` sends bytes and returns
what came back at the same time (an MCP3008 ADC: `spi.transfer({ 1, 0x80, 0 })`). SPI
needs `spi.bus = 0` in `minidexed.lua`.

Each transfer waits in the main loop, as the display does: a few bytes every few ms are
fine, hundreds at once hold up the notes. The sound is made on other cores and never
waits. A faulty I2C device cannot hang the Pi: a transfer gives up after about 20 ms
("timeout (bus stuck)"), and for a second after that every transfer fails at once, so
the menus and MIDI go on.

### Catching menu events

`ui.event` sees each control event before the menus do:

```lua
hooks.on("ui.event", function(name)
  if name == "home" then
    print("home pressed")
  end
end)
```

### MIDI and OSC to the synth, in a line

`send` handles a message as if it had come in from outside, so the hooks, the CC map and
MIDI learn see it:

```lua
local send = require "send"
send.midi{ note_on = 64 }                                   -- channel 1, velocity 100
send.midi{ note_on = 64, velocity = 80, channel = 2, length = 500 }  -- let go after 500 ms
send.midi{ cc = 74, value = 90 }
send.midi{ program = 5 }                                    -- 0-127; bend, aftertouch, note_off too
send.midi{ 0x90, 64, 100 }                                  -- or a message's bytes
send.osc("/tg1/cutoff", 70)                                 -- any address of the OSC table
send.osc("/tg1/op1/wave", "czsaw")
```

Each returns `true`, or nil and why. In the screen's Lua consoles they are there as
`send_midi` and `send_osc`. To play from a script without the hooks, use `midi.note_on`;
to change a setting, `synth.set(1, "cutoff", 70)`.

### A console command

```lua
local console = require "console"
local transpose = 0             -- (what your script keeps)

console.add("transpose", function(args)
  print("transpose is " .. transpose)
end, "", "show the transposition")
```

## Saving a script's settings in the performance

A script can keep its settings in each performance file, so they change with it, and have a menu made of them:

```lua
local performance = require "performance"
local menu = require "menu"
local hooks = require "hooks"

local cfg = performance.script_settings("echo", {
  { "mode", "choice", "Off", choices = { "Off", "Up", "Down" } },      -- name, kind, default
  { "repeats", "number", 3, min = 0, max = 8 },
  { "beats", "real", 0.5, min = 0.125, max = 4, step = 0.125 },
  { "dotted", "bool", false },
}, function(cfg)                -- a performance is loaded
  print("echo: " .. cfg.repeats .. " repeats")
end, function(cfg, key)         -- one is changed in the menu
  print("echo: " .. key .. " is " .. tostring(cfg[key]))
end)

hooks.on("menu.build", function(menus)
  menu.add(menus.main, menu.settings("Echo", cfg))
end)
```

Read `cfg.repeats` like any Lua table field. To change it from your
script and invoke the menu callback, call
`performance.set_setting(cfg, "repeats", 4)`. When you load a performance,
the saved values or defaults are applied and the load callback runs.
Saving writes the values that differ from their defaults, for example
`scripts = { echo = { repeats = 5 } }`. If you distribute the script,
tell the player where to put it: in `lua/library/`, to turn it on in **Performance → Scripts** for each performance that is to have it (before
reloading the sound), or in `lua/scripts/`, where it is always on.

- **The kinds** are the settings file's: `number` (whole), `real`, `bool`, `choice`, `string`, `channel`; and `data`, any
  table (a pattern, a scene). A `string` and `data` have no menu item.
- **For the menu** a row may have a `label` (else it is the name: `gate_time` is Gate time), a `step`, and words for a number:
  `unit = "ms"` (or `"%"`, `"dB"`, `"s"`, `"Hz"`, `"bar"`; `"ct"` for cents, `"st"` for semitones), `least = "Off"` and `most = "All"` (shown for its least
  and its most), `scale = "note"` (a key's name, `C3`). For anything else, `format = function(value)` gives the text shown.
- `menu.setting_item(cfg, "repeats")` is one item, to put among others of your own.
- **Items of your own in the same menu:** `menu.settings("Echo", cfg, { tap_item, "repeats", clear_item })` puts those
  first, in that order (a row's name is its item), and the settings not named after them.
- **A modulation route on a setting** that is a number: your `cfg` has the value as it is moved, and `changed` runs each
  time it is another, every 5 ms at most, so do little there. What was set is what the menu shows and a save keeps.
- **A knob on a setting:** each is a target, `script.NAME.KEY` (the name given to `script_settings`), as a TG's
  setting is: `midi.cc[20] = "script.echo.repeats"` in `minidexed.lua`, MIDI learn, OSC and the action `set:script.echo.repeats=4` move it,
  over its range, as its menu item does, and the second function runs. A CC map read before the script loads works
  once it is loaded. Once the start-up is over (the performance's scripts loaded too), a name in `midi.cc`, `midi.nrpn`
  or a `set:` action that no script has, spelt wrong say, is a problem in the menu's Problems.
- **A knob of your script's own:** `{ "repeats", "number", 3, min = 0, max = 8, cc = 20 }` puts CC 20 on it, with nothing in `minidexed.lua`, while the
  script is loaded. It counts on every channel that a TG listens to. What the settings file or MIDI learn has for that CC goes first,
  and of two scripts the one loaded last.
- **Settings of the box, not of a performance:** `{ box = true, { "repeats", ... }, ... }` keeps them in `SD:/scripts/echo.lua`, written 2 seconds after
  the last change. No performance has them or changes them: for what is about your keyboards or your ears, as `midimap.lua`'s and `metronome.lua`'s.
- **A choice is one of its choices,** never its place in the list: with `choices = { 1, 2, 4, 8 }`, 3 is not a value.
- `performance.set_setting(cfg, "repeats", 4)` sets one as the menu does (held to its range; the second function runs), from the script's own code.
- The older form, `{ repeats = { 0, 0, 8 }, dotted = { false } }` (default, least, most), works as before.
  `performance.setting_range(cfg, "repeats")` gives a setting's range and default.

For anything else (something gathered as the file is saved), use the hooks. Use the script's own name in
`extra`: a performance saved while the script is not loaded then keeps its data, and so does
one whose handler failed. `performance.load` also runs as the script is loaded, for the
performance that is playing.

```lua
local hooks = require "hooks"
local pattern = {}

hooks.on("performance.save", function(perf, extra)
  extra.pattern = { steps = pattern }        -- numbers, strings, booleans, tables of them
end)

hooks.on("performance.load", function(perf, data)
  local mine = data.scripts and data.scripts.pattern
  pattern = mine and mine.steps or {}
end)
```

A module can add a section of its own to the performance file, applied as it loads
and gathered as it saves: `table.insert(performance.Sections, { "name", apply =
fn(value), gather = fn() })`, with the name in `perffile.Tables` so the file keeps it.

## Scripts a performance needs

To have a script load with a sound, put it in `lua/library/`, set
it to **On** under **Performance → Scripts** and save the performance. Try
loading another performance and returning to check that the script comes
back with the sound.

**Always**, in the same place, keeps a script there whatever performance plays, and after a restart
(the setting `lua.always_load`). One that says *At start* was loaded from `lua/scripts/`: it is always there, and
the menu cannot turn it off. Move its file to `lua/library/` to be able to choose.

In a Lua performance file, this example loads two
scripts by their filenames without the `.lua` suffix:

```lua
load_scripts = "arpeggio autochord",
```

When the performance loads, each script named that isn't loaded is loaded, from
`SD:/lua/library/` (or else `SD:/lua/scripts/`). This happens before the
`performance.load` hook runs, so the script sees its own saved settings. When the next
performance doesn't name a script, it is unloaded again.

The boot doesn't load `SD:/lua/library/` (but for the screen's dashboard, the one
`screen.dashboard` names), so keep scripts there that only some performances use. A release's card has the example scripts there. Some scripts stay
loaded whatever the performance says: one loaded at boot, from the console or over
SysEx, and one replaced since. A script that is missing or fails is reported (on the
display and in the Problems menu), and the performance still plays. In safe mode
nothing is loaded.

The console's `perf scripts arpeggio` sets the current performance's list and loads it,
and a save keeps it; `perf scripts -` empties it. In the patch editor it is the
Performance tab's **Scripts**. A script can do the same with
`performance.set_load_scripts("arpeggio")`, and `scripts.need(names)` loads and unloads
by such a list without changing the performance.

## Unloading cleanly

When a script is unloaded or replaced, its hooks, scheduled tasks, curves, modulation
routes, LFOs, actions, console commands, named responses, waves, algorithms, key curves,
performance settings and SysEx handlers (`midi.add_sysex`) go with it, the notes it played
(`midi.note_on`, `midi.play`, `midi.input`, `synth.note_on`) and had not ended are let go, with
the pedals it had down, and the settings it
changed (`config.set`) go back to what they were.

**A script in several files:** a module of your own (`SD:/lua/myarp.lua`, which the script gets by
`require "myarp"`) is the script's as well: what it hooks in goes with the script, and it is
read again when the script is loaded again. Each script that requires it has a copy of its own.
For one copy that scripts share, `require "myarp"` in `SD:/lua/startup.lua` too: that one
belongs to no script, and stays until Lua is reset.

A module that keeps things for scripts
registers its own
clean-up with `hooks.on_release(name, fn(owner), reset)` (`fn` may be nil; `reset`, if given, clears
everything of its kind on a MIDI System Reset). What a thing belongs to is decided when it
is made: the script running then. A module that makes something of MiniDexed's own,
whichever script happens to call it, says so: `hooks.on(point, fn, { owner = false })`,
`actions.register(name, fn, false)`, or `hooks.as(false, fn, ...)` around the code
(`hooks.as(owner, fn, ...)` runs it as a script's). For anything else, such as notes
sent to other gear (`midi.send`), return a table with an `unload`
function:

```lua
return {
  unload = function()
    for note in pairs(held) do midi.send("umidi1", string.char(0x80, note, 0)) end
  end,
}
```

## When things go wrong

A broken script can't take the instrument down:

- **An error in a handler** is logged, and that handler is removed. The other handlers
  and the built-in MIDI handling carry on. If it handled a MIDI message (any `midi.` point
  but `midi.panic`), the script's other MIDI handlers go with it: a transpose left with
  only its note on handler would leave every note held. When a script's MIDI handlers go
  (one failed, or the script was unloaded or reloaded), every TG's notes end, as a handler
  that changed notes on the way in would otherwise leave them held; after a failure the
  script's `midi.panic` handler runs, to drop the notes it holds. Its tasks, menus and
  other hooks go on.
- **A forgotten `local`** harms only the script: what it sets without `local` is its own
  global (`require("scripts").globals.NAME` to others), so `type = "saw"` does not change
  `type` for MiniDexed. It reads the shared ones as usual, and can set one on purpose
  with `_G.name = value`. Lua's own are put back by a System Reset, as are the functions
  in its libraries (`table.remove = ...`).
- **An error while loading** means the script is skipped, and nothing it hooked in stays.
  If it was replacing a script, the old version is loaded again (see *Live coding*).
- **Code that runs too long** (`lua.watchdog_stop`, 1 s by default) is stopped. For this,
  scripts run in LuaJIT's interpreter, not compiled (`scripts.Compile = false`): compiled
  code is faster but the watchdog cannot stop a compiled loop. So do the modules of your
  own that they `require`. A script that needs the
  speed, and is trusted not to hang, can set `scripts.Compile = true` in
  `SD:/lua/startup.lua` (or `modules = { scripts = { Compile = true } }` in the settings).
  Code that catches the error and goes on, or that waits in a loop for a file, is ended
  once the main loop's pass has taken 10 s, and its script is unloaded.
  One thing it cannot stop: a clean-up function (`ffi.gc`, `__gc`) that never ends. The Pi then restarts, after 15 s.
- **Files, input, exit:** close the files you open (`f:close()`): one left open may keep it from
  being saved over. A file over 256 MB (a long recording) is not deleted by `os.remove`, as the
  notes would wait for seconds: `require("jobs").remove_file(path, done)` does it while
  MiniDexed plays, then calls `done(ok, why)`. There is no standard input (`io.read()` gives nil), and `os.exit()`
  is an error: a script ends by returning.
- **Too much MIDI at once:** MIDI waits in a queue of 512 messages until the main loop takes it. If it comes in
  faster than that, newer messages are dropped (`md_ev_dropped()` counts them), but the last 64 places are kept for
  note offs, pedal releases and panics. If even some of those are lost (a flood), every note is let go once the
  queue is empty, with a line in the log, and `midi.panic` runs with no channel: a cut, but no stuck notes.
- **All Notes Off and System Reset** always work, because they are handled before any
  script sees them. System Reset also unmutes, ends a performance load's fade out (one
  that failed part way left the output silent), puts the master volume back to its
  setting (`sound.master_volume`, or as it was left: what the Pi started with) and the tuning to its settings (`tuning.scale`,
  `tuning.keymap`, `tuning.offset`: a tuning sent over MIDI or set by a script goes),
  cancels the scheduled tasks and curves (not
  MiniDexed's own tasks, such as the CPU guard's),
  and puts the scripts back as they were at boot: every script is unloaded, those in
  `SD:/lua/scripts/` are loaded again, then those the performance needs
  (`load_scripts`), which get its data again (`performance.load`). A script that sets a
  tuning as it loads therefore has it back. So a script loaded
  over SysEx or from the console that misbehaves goes. The steps it takes are a list, `midi.ResetSteps`; each runs on
  its own, so one that fails does not stop the others.
- **Safe mode** gives a clean start: a full reset that loads no user scripts. Send
  `tools/lua-sysex.py reset --safe`, or hold the reset button.
- **Problems are shown without a console:** each of these errors is kept, with the
  settings and performance values that were not valid, for the display's message
  after boot and the menu's Problems (see [Safety](configuring.md#safety)). A script
  can report a mistake in its own data the same way:
  `require("fault").warn("chords.lua", "chord 3: no notes")`.

## The serial console

The serial and telnet consoles provide logs, performance commands and
one-line Lua commands. Use either from a terminal, including with a
screen reader. Type `help` to see the commands. The HDMI dashboard has
a separate Lua console for entering Lua code directly: there a command
of the table below begins with a colon, `:perf list`.

- **USB computer keyboard and HDMI:** press **F11** for a full screen Lua
  console, or **F12** to focus the console pane if your layout includes it.
- **Over the network:** set `network.telnet = true`, then connect with
  `telnet MiniDexed.local` or use the Pi's IP address. Use telnet on a
  trusted local network, since it has no password.
- **Serial:** put `logdev=ttyS1` in `cmdline.txt`. Connect a 3.3 V serial
  adapter to GPIO 14 (Pi TX), GPIO 15 (Pi RX) and ground, then use 115200 baud.
  These UART pins may already be used by serial MIDI. [Pinout](wiring.md#pinout)

[Choose a sound and save from the console](performances.md#use-the-console-without-a-display)

| Command | Does |
|---|---|
| `help` | Lists the commands |
| `lua CODE` | Runs Lua and prints the result: `lua require("synth").get(1, "volume")` |
| `script` | Lists the scripts. `script load NAME` loads one of `lua/scripts/`, else of `lua/library/`; `script unload NAME` stops it; `script delete NAME` deletes its file too; `script reload` loads them all again, as at the start |
| `hooks` | Lists the handlers on each hook point |
| `set PATH VALUE` | Changes a setting while running; `set` alone lists those changed. `set script.chance.piece 668`: a script's own, saved with the performance. A text needs no quotes |
| `menu goto /TG1/Note Limits/Low` | Goes to a menu item by name, as the buttons would; `menu up`, `menu select` send one event. The answer is what the display shows: where, the item, its value. `menu` alone says it again |
| `midi umidi1 90 3C 64` | Sends a MIDI message in, as if from a device |
| `tempo [BPM\|3/4\|start\|stop\|continue]` | The tempo, the beat and whose MIDI clock is followed; sets the bpm or the time signature, starts, stops or goes on |
| `mod` | The modulation routes and what they move; `mod add lfo1 cutoff 30 1`, `mod lfo 1 sine 2`, `mod clear`. They last until `mod clear` or a restart: no performance keeps them |
| `reset`, `reboot` | Resets or restarts. `reboot normal`, `reboot readonly`, `reboot iron`, `reboot lockdown`, `reboot headless-lockdown`: in that [mode](configuring.md#read-only-iron-and-lockdown), for that boot only; with a number after it (`reboot lockdown 5`), only for so many minutes |
| `wait MS` | Waits before the next command, while everything else goes on |
| `echo TEXT` | Writes text to the log |
| `perf`, `perf list` | Which performance plays, by number and name; those of the bank |
| `perf load N`, `perf bank N`, `perf save` | Selects a performance of the bank, or a bank; saves over the current one, without a question. Each says how it ended, and a save which file it wrote |
| `perf start`, `perf scripts [NAME...\|-]` | Has the Pi start with what plays now; [the scripts](#scripts-a-performance-needs) that the performance needs (`-`: none) |
| `synths [TG NAME]` | The synths in this kernel and the TGs that play each; `synths 2 pad`: TG 2 plays the pad |
| `perf export PATH [TG]`, `perf import PATH [TG]`, `perf take N TG>TG` | The patch editor's JSON written and read; TGs of [another performance](configuring.md#where-they-live) taken |
| `library [read\|find TEXT\|play TG N\|keep TG]` | [The library](configuring.md#the-library) of voices: searches it, plays a voice by the number that `find` gives, keeps a TG's |
| `ins` | The banks', voices' and performances' names, [for a DAW](configuring.md#where-they-live) |
| `sync`, `sync state` | With [the card in RAM](configuring.md#the-card-in-ram): writes what has changed to the card; says how much that is |
| `demo [on\|off]` | A slow scale, to hear that it sounds |
| `run FILE` | Runs the commands in a file (in `SD:/test/`, unless it has a path) |
| `play FILE [loop] [live] [patch] [record]` | Plays a MIDI file ([Playing a MIDI file](#playing-a-midi-file)); `play stop` stops it |
| `script status NAME` | Whether a script is loaded, whether a part of it failed and is stopped, and its last error |
| `stats` | Counts of events, memory, the CPU and its guard, the voices by TG, the longest times |
| `usbaudio` | The [USB audio interface](configuring.md#a-usb-audio-interface): what it does, or why it is not used, and its descriptors for a report |
| `faults` | The errors caught, and how often each |
| `blackbox [last]` | What went wrong lately (late sound, slow passes, loads, errors), with times; `last`: before the last boot ended, with the end of its log ([After a crash](configuring.md#after-a-crash)) |
| `log save [PATH]` | Writes the recent log (the last 16 KB, kept across a reset) to a file, `SD:/minidexed.log` by default: read it over FTP when there is no serial console. `log warning` and the like set how much is logged. A script can call `require("logging").save()` |

These are the most useful; `help` has the rest.

### Commands at boot: `test/boot.cmd`

If `SD:/test/boot.cmd` exists, its commands run at every boot, one per line (at the
boot only: not after a full reset, nor in safe mode. So a `reset` in it cannot loop, and
a `reboot` within 10 s of the boot stops at the fifth: a [safe one](configuring.md#safety)). Lines that
start with `#` are comments. This works without a serial port, and the commands and
their results appear in the log, including on an HDMI screen. Use it to try things out
or to run a test on a Pi with no serial adapter:

```
# Effects tour over the demo scale (debug.demo = true)
wait 3000
lua require("fx").set("reverb", "type", "dattorro")
wait 10000
lua require("fx").set("reverb", "type", "plate")
lua require("fx").set("delay", "level", 0.5)
wait 10000
lua require("fx").set("delay", "level", 0)
lua require("fx").set("chorus", "level", 1)
wait 10000
lua require("fx").set("chorus", "level", 0)
echo effects tour done
```

The file must be `test\boot.cmd` on the card. Windows may hide a `.txt` that Notepad
added to the name, so turn on file name extensions in Explorer to check. If the file is
found, the log shows `Running SD:/test/boot.cmd`. Rename or delete it to stop it running.

## Asking the synth over MIDI

A program on a computer (an editor, a DAW's script, a controller's) can ask MiniDexed what
parameters it has, read them, set them, and be told of each change, whatever makes it: the
menus, a CC, MIDI learn or a script. The names and values are those of performance files and
[`targets`](#changing-the-sound), so `tg1.cutoff`, `tg1.op3.level` and `reverb.size` mean here what they
mean in a script. MIDI must go both ways. From the command line:

```
python3 tools/lua-sysex.py list --port "MiniDexed"                   # available parameters
python3 tools/lua-sysex.py value tg1.volume reverb.size --port "MiniDexed"
python3 tools/lua-sysex.py set tg1.volume 90 tg1.voice.lfo.wave sine --port "MiniDexed"
python3 tools/lua-sysex.py watch tg1. --port "MiniDexed"             # each change, until Ctrl-C
python3 tools/lua-sysex.py bank 1 --port "MiniDexed"                 # a bank's voices
```

A set does what the menus do: the value is kept to its range, and `undo` on the Pi takes it
back. The answer is the value it then has. It works the same with every synth core. To write a program of your
own, the messages are at the top of [`src/lua/remote.lua`](../src/lua/remote.lua) (what is asked, in JSON) and
[`src/lua/upload.lua`](../src/lua/upload.lua) (the SysEx: `GET`, `READ` and `ASK`); [`tools/lua-sysex.py`](../tools/lua-sysex.py) is an example. The
settings that let scripts in over MIDI hold for this too (`lua.script_sysex`,
`lua.script_sysex_network`).

**Whole performances** go the same way, in the patch editor's JSON format:

```sh
python3 tools/lua-sysex.py get --port "MiniDexed" -o current.json    # what plays now
python3 tools/lua-sysex.py perf FILE.json --port "MiniDexed"         # play this one
```

With `--store`, `perf` also saves it on the card as a new performance. The editor's **Pi over MIDI…**
dialog does the same.

## Going further

- **Built-in modules:** [Lua API at a glance](lua_api.md) lists their main functions.
  Every module is a file in [`src/lua/`](../src/lua/), and each file begins with a summary of what it
  offers. The useful ones for scripts are:
  - `hooks`, `sched`, `curves` and `actions`;
  - `synth`, `midi`, `menu`, `performance` and `display`;
  - `config.current`: the settings (`config.set` changes one while running).
- **Module constants:** a module's constants (an upper-case name, such as
  `pckeyboard.Velocity` or `cpuguard.Slow`) can be set without changing the module, from
  the `modules` setting in `minidexed.lua`:
  `modules = { pckeyboard = { Velocity = 90 }, menu = { MessageTime = 2000 } }`.
  A value must have the type of the one it replaces. Times are in milliseconds.
  One taken out of the setting (`config.set`) goes back to the module's own value.
  A module's `Fixed` constants (C++ limits, or sizes of buffers made as it loads,
  such as `fx.MaxRouteSteps`) cannot be set: a warning says so.
- **Replacing a module:** the modules are built into the kernel (as source, and as
  LuaJIT bytecode, which loads faster: build with `LUA_BYTECODE=0` for the source only),
  and the card has no
  copies of them. To change one without rebuilding, copy its source file from [`src/lua/`](../src/lua/)
  into `SD:/lua/`, keeping its folder ([`src/lua/menu.lua`](../src/lua/menu.lua) goes to `SD:/lua/menu.lua`),
  then edit it. A file there replaces the built-in module of the same name. The card's
  `SD:/lua/` folder is listed when Lua starts, so a module copied there while running
  is used after the next reset. Files on the card (modules, scripts, `startup.lua`) must
  be Lua source: compiled bytecode is refused, as LuaJIT does not check it and a damaged
  file could crash the Pi.
  - **Boot time:** a module read from the card takes longer than a built-in one. All of
    them together add about 150 ms to the boot (on a Pi 4), so copy only the ones you change.
  - **All of them:** set `lua.restore_modules = true` once to write every built-in module
    there as a starting point.
  - **Safe mode** ignores these files.
  - **Kernel updates:** a copy that you never edited is not used: the kernel's own module is. It is told
    by the copy's last line (`--@ as built:` and a number; leave it there). Modules you edited are still used, with
    a warning in the log. (Copies that `lua.restore_modules` of lua-1.6 or before wrote have no such line, and are used as they are: delete
    those you did not edit.)
- **Examples:** [`examples/scripts/`](../examples/scripts/) has complete scripts;
  [its list](../examples/scripts/README.md) says what each does.
