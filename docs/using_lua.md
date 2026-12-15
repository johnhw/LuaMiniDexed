# Using Lua

Everything in MiniDexed except the sound runs in Lua (LuaJIT). This covers the MIDI
handling, the menus, the controls, the performances and the settings. You can hook your
own code into any of these, while the instrument is playing.

This guide shows how. For the settings files, see [configuring.md](configuring.md).

## Three ways to run code

| Where | When it runs | Use it for |
|---|---|---|
| **Scripts:** `SD:/lua/scripts/NAME.lua` | At boot, or sent over MIDI or FTP at any time | Most things: note filters, menu items, new actions |
| **Console:** `lua CODE` on the serial port | Straight away | Trying things out |
| **`SD:/lua/startup.lua`** | Once, before anything else starts | Changing how MiniDexed boots: the boot steps (`main.boot`), what each main-loop pass runs (`main.tasks`), what System Reset puts back (`midi.ResetSteps`) |

Scripts are the normal way. Each one is a separate unit that can be loaded, replaced and
unloaded without a reboot.

## A first script

Save this as `SD:/lua/scripts/quiet.lua`:

```lua
local hooks = require "hooks"

-- Ignore very soft notes (ghost notes from a noisy keyboard)
hooks.on("midi.note_on", function(channel, note, velocity, msg)
  if velocity < 10 then return true end   -- true: used up, nothing plays it
end)
```

It loads at the next boot. To load it straight away, send it over MIDI from a computer:

```
python3 tools/lua-sysex.py load quiet.lua --port "MiniDexed" --store
```

`--store` also saves it to the card. `tools/lua-sysex.py unload quiet --delete` removes
it again. Without `--port`, `-o quiet.syx` writes a SysEx file to send with any MIDI
tool.

### Live coding over the network

With the network on (`network.ftp = true`, and `network.telnet = true` to see the
outcome), a script copied to `SD:/lua/scripts/` over FTP runs at once, replacing the one
of its name. Deleting the file unloads it. Any FTP client will do; `tools/live.py` sends a
file and shows how the reload went, and with `--watch` sends it again each time you save:

```
python3 tools/live.py --ip 192.168.1.50 --watch quiet.lua
```

```
lua/scripts/quiet.lua (243 bytes)
00:41:07.12 lua: scripts: unloaded quiet
00:41:07.13 lua: scripts: loaded quiet from SD:/lua/scripts/quiet.lua
script quiet: loaded
```

A mistake leaves the version that was running in place:

- **It doesn't compile:** it is refused, and the old version doesn't stop.
- **It fails while loading:** the old version is loaded again, from its start.
- **A handler or task of it fails in its first 5 seconds** (`scripts.Probation`): the
  old version is loaded again.

The error goes to the log (the console, over telnet too), and the display shows
`ERROR: kept` for a moment and the fault LED lights. `script status NAME` on the
console shows the last error until the script loads. `lua.live_reload = false` turns
the reloading off.

The last version that loaded is kept beside each script, as `NAME.lua.bak`. If
`NAME.lua` is broken when nothing of that name is running (at the next boot, say), the
`.bak` loads instead, and the error is still reported.

**In time with the music.** `live.sync(4, 120)` (or `tools/live.py --sync 4 --bpm 120`)
sets a master timer: 120 bpm on the internal clock, transport started. From then on each
new version waits for the next bar line, every 4 beats, and takes over on the downbeat.
It is compiled when it arrives, so a mistake shows at once and nothing waits. It loads a
moment before the bar line, so the tasks it times in beats (`tempo.every`) start on the
downbeat, and the old version's stop there. With the MIDI clock driving, it follows
the incoming beat, and loads at once while the clock is stopped. `live.sync(0)`, or
`lua.live_sync = 0`, goes back to loading at once. Other files written over FTP run the hook point
`file.changed (path, op)`, so a script can react to an upload of its own data.

### How it works

`hooks.on(point, function)` adds a handler to a hook point. When the event happens,
MiniDexed calls the handlers in order:

- **A handler returns `true`:** the event is *used up*. No later handler runs, and nor
  does the built-in handling.
- **It returns nothing:** the event goes on as normal.

Every hook a script adds belongs to that script. Unloading the script removes them all.

## Hook points

| Point | Arguments | `true` means |
|---|---|---|
| `midi.in` | `device, data, n, cable`: every message, raw | Used up |
| `midi.note_on`, `midi.note_off` | `channel, note, velocity, msg` | Used up |
| `midi.cc` | `channel, controller, value, msg` | Used up |
| `midi.program` | `channel, program, msg` | Used up |
| `midi.pitch_bend` | `channel, value (-8192..8191), msg` | Used up |
| `midi.aftertouch`, `midi.poly_aftertouch` | `channel, [note,] value, msg` | Used up |
| `midi.sysex`, `midi.system` | `msg` | Used up |
| `midi.after` | `device, data, n, cable`, after the built-in handling | |
| `midi.out` | `device, data, n, cable`: a message about to be sent | Not sent |
| `midi.panic` | `channel, cc, device`: after All Notes Off or System Reset | |
| `ui.event` | `name`: a menu event such as `"select"` or `"up"` | Used up |
| `menu.build` | `menus`: add items to the menus | |
| `display.draw` | `rows, columns`: the screen about to be shown; change any row | |
| `keys` | `report, n, device`: a USB PC keyboard's key report | Used up |
| `performance.load` | `perf, data`: before a performance is applied | |
| `performance.applied` | `perf` | |
| `performance.save` | `perf, extra`: put your own data in `extra` | |
| `tick` | `now_us`: every pass of the main loop. Keep it short. | |
| `tempo.start`, `tempo.stop`, `tempo.continue` | none: the transport (MIDI or `tempo.start()`) | |
| `osc.message` | `address, args, msg`: an OSC message, before `osc.map` and the built-in addresses | Used up |
| `file.changed` | `path, op`: a file written (`"write"`) or deleted (`"delete"`) over FTP | |

A script may run hook points of its own (`hooks.run("myscript.step", n)`), for other
scripts to hook. `hooks.on` warns of a point that nothing has run or declared, as a
misspelt name would otherwise do nothing: declare yours with `hooks.point("myscript.step")`.

Some details:

- **Numbers count from 1** everywhere in Lua, as on the display: TGs, MIDI channels
  (1-16), voices (1-32), banks, performances, operators (OP1-OP6) and curve slots. Only
  MIDI's own data stays as sent: notes, controller numbers and values, velocities, and
  the program number of a program change (0-127). Only in a message's raw bytes
  (`msg.data`, `midi.play`) does the status byte hold the channel from 0, as MIDI has
  it: channel 1's note on is `0x90`. To make notes, `midi.note_on(ch, note, vel)`,
  `midi.note_off(ch, note)` and `midi.control(ch, cc, value)` take the channel 1-16.
- **A note on with velocity 0** arrives as a note off.
- **`msg`** is `{ device, data, n, cable }`. Its `data` holds the message's bytes:
  `data[0]` is the status, `data[1]` and `data[2]` the data bytes. Change them to change
  the message. A change that leaves no MIDI message (a data byte over 127, a status
  without its data bytes, or an undefined status such as `0xF5`) is undone: the message
  plays as it came, and the fault is reported (`faults`). To drop a message, return
  `true`.
- **Order:** `hooks.on(point, fn, { order = -10 })` runs a handler before the others. The
  default order is 0.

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
`examples/scripts/transpose.lua` shows how.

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

hooks.on("midi.panic", function() sent = {} end)
```

The settings `note_low`, `note_high`, `note_shift`, `note_filter`, `velocity_low` and
`velocity_high` already split, transpose, layer and thin out notes per TG without a
script. In the TG menu's Note Limits,
Select on Low, High or Split and then play a key to set it. Split makes the TG play
from that key up, and the other TGs on its channel play up to the key below it.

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
inputs. A panic CC on any channel also reaches the TGs whose channel is off, which only
scripts play. The performance keeps this as `device`, and the TG menu has a Device item.

MIDI waits in a queue of 512 messages until the main loop takes it. If it comes in faster
than that, newer messages are dropped (`md_ev_dropped()` counts them), but the last 64
places are kept for note offs, pedal releases and panics, so a burst cannot leave notes
stuck.

### Delays and echoes

`sched` runs code later. `midi.note_on`, `midi.note_off` and `midi.control` play a
message as if it had come in, but without the hooks, so a script's own notes don't loop
back into it (`midi.play(status, d1, d2)` does the same from the message's bytes). `midi.input(device, status,
d1, d2)` (or `midi.input(device, bytes)` for SysEx) is the other way: the message goes
through the hooks and the device routing as if it had come in from `device`
(`"virtual"` if nil), for bridges from other protocols and for tests.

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
hooks.on("midi.note_on", function(ch, note, vel)
  for i, n in ipairs(chord(note)) do
    local late = 15 * (i - 1) + math.random() * 3
    midi.note_on(ch, n, math.max(1, vel - 10 * (i - 1)), late)
  end
  return true    -- the key's own note is not played
end)
hooks.on("midi.note_off", function(ch, note)
  for _, n in ipairs(chord(note)) do midi.note_off(ch, n) end
  return true
end)
```

A panic, or All Notes Off, drops the note ons still waiting.

### In time with the music

`tempo` keeps the beat: the internal tempo, or the MIDI clock that comes in (24 clocks
a beat, with Start, Stop, Continue and Song Position). Its tasks are timed in beats
(quarter notes) rather than ms, so they follow the tempo as it changes:

```lua
local tempo = require "tempo"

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
| `tempo.beat()` | the position in beats since Start (with a fraction) |
| `tempo.bpm()`, `tempo.set_bpm(bpm)` | the tempo now; the internal tempo |
| `tempo.ms(beats)` | how long that is now, in ms (for gates) |
| `tempo.source()` | `"internal"` or `"midi"`: what drives the beat now |
| `tempo.start()`, `stop()`, `continue()`, `running()` | the transport (sent out of `tempo.clock_out`) |

The hooks `tempo.start`, `tempo.stop` and `tempo.continue` run on the transport, from MIDI
or from the functions. `tempo.swing` (50-75) delays every second step of a task that
runs on eighths, sixteenths or thirty-seconds. A performance can keep its own tempo.
Tasks run from the main loop, like `sched`'s; unloading the script, or a MIDI System
Reset, cancels them. `examples/scripts/arpeggio.lua` steps on the beat.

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
synth.set(1, "compressor", false)

synth.voice_set(1, "algorithm", 4)       -- TG 1's voice: its bytes (voices.lua): algorithm 5
synth.voice_set(1, "op3.level", 90)      -- operator 3's output level
print(synth.voice_get(1, "lfo.speed"))
```

Everything that can be moved has one name, as `targets.find` resolves it, for a CC
(`midi.cc`), MIDI learn and the `set:` action: a TG setting (`"cutoff"`), a control
(`"sustain"`), a voice field (`"voice.algorithm"`, `"op3.level"`), each of these for
one TG or all (`"tg3.cutoff"`, `"all.cutoff"`), an effect parameter (`"reverb.size"`),
or a setting (`"performance.select_channel"`). `t.get(tg)` and `t.set(tg, v)` read and
change it; `targets.cc(t)` gives the function a CC's 0-127 moves it with. A voice field
has the numbers of a voice table (`patch.lua`): `"voice.algorithm"` is 1-32 and
`"op1.detune"` -7 to 7. A switch is 0 or 1 and a choice its place in the list from 0;
`set:` also takes their names (`"set:op1.mode=fixed"`). `synth.voice_get` and
`voice_set` are the layer below: the bytes as the voice keeps them (algorithm 0-31).

A script can also see what each TG's voices are doing:

```lua
local sounding, down = synth.voice_count(1)   -- TG 1: voices sounding, keys down
local v = synth.voice_info(1, 4)              -- its voice 4
-- v.note (the key; -1: not in use), v.down, v.sustained, v.sounding,
-- v.level (log2 of the loudest carrier: 0 is silent, each 1 is 6 dB)
```

The console's `stats` command shows the voices sounding per TG, with the CPU's
temperature and clock. `native.md_tg_peak(tg)` is the peak of the TG's last audio
chunk, for a meter.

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
out of range is an error that names it:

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
at the top of `lua/patch.lua` list every field.

### Operator waves

Each operator can play a wave other than the DX7's sine, and can use some of the
TX81Z's operator features. These settings are kept beside the DX7 voice, not in it, so
a voice without them is still a plain DX7 voice. The waves:

| Waves | What they are | Parameters |
|---|---|---|
| `W1`-`W8` | The TX81Z's eight waves: W1 is the sine, the others are shaped from it (squared, half-silent, at twice the rate) | none |
| `even`, `odd`, `rich` | The sine plus some 2nd harmonic, 3rd harmonic, or both | `amount` 0-99 (0: the sine) |
| `noise` | The sine turned into a band of noise around the operator's frequency: a breathy whistle when narrow, a hiss when wide. Each note's noise is its own | `amount` 0-99 (0: the sine, 99: the noise band alone), `width` 0-99 (a band about 4% of the frequency wide at 0, doubling every 9) |
| `all`, `odds`, `evens` | A series of harmonics, each `slope` less than the last, up to harmonic `count` | `slope` 0-99, `count` 1-16 |
| `res` | Harmonics in a bell around `centre`, `width` tenths of a harmonic wide | `centre` 1-16, `width` 1-99 |

The msfa engine (the default) plays them all. The mki and opl engines play W1-W8; on
those engines the other waves play as a sine.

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
```

`synth.voice_get` and `voice_set` reach a wave's parameters as `"op2.p1"` and `"op2.p2"`
(the raw values; `synth.wave` and `synth.set_wave` use their names). `"op2.amount"` is
the modulation target below, not the stored amount.

In a voice table, an operator has the same fields: `ops[2] = { wave = "odd", amount =
40, ... }`. The comments at the top of `lua/patch.lua` list them. The Edit Voice menu has
them on each operator's page: Wave, then the wave's parameters, then the TX81Z items and
EG Shift.

A performance saves them with the TG (its `ops` field). A bank keeps them in a file of
its own beside the `.syx`: Edit Voice → Store writes it. See `docs/configuring.md`,
Voices.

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

A parameter is `{ name, slot = 1 or 2, min, max (99 at most), default, label }`. The
wave appears in the menus, and voices and performances store it by name. Defining it
again (say, after editing the script) changes every operator playing it. When the
script is unloaded, those operators play the sine. A performance or voice that names a
wave nobody has defined also plays the sine.

Each table wave (`all`, `odds`, `evens`, `res` and your own) at each setting of its
parameters takes one of the engine's 32 table slots; operators with the same wave and
settings share one. When every slot is playing, a new one plays the sine, and the log
says so.

**Noise.** On a carrier, `noise` gives a pitched noise band (breath, wind, a bowed or
blown edge) or, wide, a plain hiss. At a smaller amount the sine stays under it, as
breath under a flute. On a modulator it roughens what it modulates. With a TX81Z fixed
frequency (`tx81z.mode` 2) the band stays where it is whatever the key, for cymbals,
hats and surf. Its amount follows velocity and modulation as a blend's does (below).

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
`synth.amount_offset(tg, op, x)` sets the offset directly. Loading a voice puts it back
to 0.

### Response curves

Velocity and each controller can go through a curve per TG before the TG uses it (the
performance's `response` table keeps them, and the TG menu's Response steps through the
named ones):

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

A table is kept as its text (`"cubic 0 0 40 90 127 127"`), so a performance saves it.
A name a script defines is saved as the name, so that script must be loaded too. `examples/scripts/mpe.lua`
uses them for MPE controllers: each channel's pitch bend and pressure act on its own
notes.

### Effects

The `fx` module sets every effect parameter by name, in its own units. Values are
clamped to the parameter's range.

```lua
local fx = require "fx"

fx.set("chorus", "level", 0.5)
fx.set("delay", "time_left", 300)  -- ms
fx.set("eq", "high_gain", -3)      -- dB; 0 turns the band off
fx.set("reverb", "type", "dattorro")
fx.set("reverb", "size", 0.8)      -- 0..1
fx.set("dattorro", "predelay", 20) -- Dattorro's own (settings: reverb.dattorro)
fx.set("delay", "enabled", false)  -- out of the path, settings kept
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
(each TG's reverb send) and `delay` (each TG's delay send). The chorus and the EQ change
their input in place, so their two buses must be the same. The delay and the reverb add
their output to their "to" bus at their level. The default:

```lua
fx.route {
  { "chorus", "main", "main" },
  { "delay", "delay", "main" },
  { "reverb", "reverb", "main" },
  { "eq", "main", "main" },
}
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
  (0-127), `detune` (cents), `portamento.time`, `pitch_bend.range`,
  `mod_wheel.range`, `polyphony` and the rest. Whole-number settings move in whole
  steps. Also `pitch_bend` (the wheel, -1 to 1) and `op1.amount` to `op6.amount` (a
  wave's amount moved from the voice's own, -99 to 99). `tg = 2`, or a name such as
  `"tg2.cutoff"`, picks the TG: a curve moves one, so it must say which;
- global: `master_volume` (0-127), and any effect parameter by its path, in its own
  units: `"reverb.level"`, `"eq.low_gain"` (dB), `"dattorro.predelay"` (ms).

### Modulation

`modmatrix` connects sources to targets. Each target's value is its setting plus what
every route to it adds, worked out every 5 ms. The curve targets above glide there in
the audio loop. A route can also move any other numeric target, such as a voice parameter
(`"op3.level"`, `"voice.feedback"`) or `delay_ms`. These are set every 5 ms in their own
steps, so use them for slow movement. A performance keeps its
matrix as `mod`, so a sound can carry its own LFOs and wheel routings:

```lua
mod = {
  lfos = {
    { shape = "triangle", beats = 2 },          -- lfo1: a cycle every 2 beats (tempo)
    { shape = "sine", rate = 5 },               -- lfo2: 5 Hz
  },
  routes = {
    { source = "lfo1", target = "cutoff", depth = 30, tg = 1 },     -- +-30 of 0-99
    { source = "mod_wheel", target = "detune", depth = 20 },        -- cents, every TG
    { source = "aftertouch", target = "volume", depth = -50, tg = { 2, 3 } },
    { source = "poly_aftertouch", target = "cutoff", depth = 40, tg = 1 },  -- the hardest-pressed key
    { source = "cc74", target = "delay.level", depth = 0.5, channel = 2 },
    { source = "lfo2", target = "tg1.op2.level", depth = 10 },      -- a voice parameter
  },
},
```

| Field | Meaning |
|---|---|
| `source` | `mod_wheel`, `breath_control`, `foot_control`, `expression`, `cc0`-`cc119`, `aftertouch`, `poly_aftertouch`, `velocity`, `note` (0-1); `pitch_bend`, `lfo1`-`lfo8` (-1 to 1); a script's source by name (below) |
| `target` | any numeric target: a curve target (above), a voice parameter, a TG setting; `"tg2.cutoff"` names the TG |
| `depth` | how far the source at 1 moves the target, in the target's own units (negative: the other way) |
| `tg` | a TG, a list of TGs, or left out: every TG (unless the target's name gives one) |
| `channel` | only the controller or notes on this channel (1-16) |
| LFO | `shape`: `sine`, `triangle`, `saw`, `square`, `random` (a new value each cycle) or `smooth` (a new value each cycle, glided to on a curve: a slow drift); `rate` in Hz, or `beats` a cycle; `phase` 0-1 |

`poly_aftertouch` is the pressure of the hardest-pressed key held: one value for the
channel, or for every channel without `channel`. A key's pressure counts until its note
off; All Notes Off clears them all. For each note to follow its own key instead, use
`expression.poly_pressure` (Per-note expression, above).

From a script, `modmatrix.route { ... }` adds a route of the script's own (it goes when the
script is unloaded) and `modmatrix.lfo(n, { ... })` sets an LFO. `modmatrix.set(m)` sets
the performance's matrix. Saving a performance saves the settings, not the modulated
values. A change made while a route moves a target (from the menu or a CC) becomes its
new setting. A MIDI System Reset clears the matrix until a performance sets it again.
Each curve target in use takes a curve slot (64 in all, shared with `curves`). The
console's `mod` command lists the routes and what they move, and can add, set and clear
them.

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
modmatrix.route { source = "walk", target = "detune", depth = 4 } -- +-4 cents
```

A performance's route can name the source too (`source = "walk"`): it is 0 until a script
makes it. A route of a script's own can take the function itself as its `source`. A
source should be quick: a few microseconds (LuaJIT runs a step like the one above in well
under one). One that fails or gives anything but a number is turned off (0 from then on)
and the error logged; the other sources go on. Its script's unloading takes it out. The
console's `mod` command shows each script source and its longest call.

For drift without a script, an LFO of shape `smooth` at a low rate does much the same:
`{ shape = "smooth", rate = 0.2 }`.

## Performances

A performance is the settings of every TG, plus any effect settings of its own. Lua can change a performance
at three points: the TGs while it plays, the settings as it loads, and its files.

### Change the TGs while they play

`synth.set(tg, path, value)` and `synth.get(tg, path)` change and read the current TGs.
They take every TG setting of a performance file, by its path and in the file's form:
`volume`, `bank` (1-16384), `voice` (1-32), `channel` (1-16, `"omni"` or `"off"`),
`mono` (true or false), `polyphony` (0-64; 0: `engine.polyphony`), `portamento.mode` (`"fingered"` or `"full_time"`), `note_low`,
`note_filter.every`, `delay_ms`, `device`, `response.velocity`, ... (the `set:` action
uses them too). A number out of range is kept to it; a value of the wrong kind is
refused, and `set` returns nil and the reason. Saving the performance writes what the
TGs have at that moment, so these changes are saved with it:

```lua
local synth = require "synth"

synth.set(1, "detune", -7)                -- TG 1 a little flat (-99 to 99 cents)
synth.set(2, "detune", 7)                 -- TG 2 a little sharp
synth.set(1, "pitch_bend.range", 12)
synth.set(1, "portamento.mode", "full_time")
synth.set(1, "mod_wheel.pitch", true)
synth.set(2, "voice", 12)
synth.set(2, "note_low", 60)              -- TG 2 plays from middle C up
print(synth.set(2, "channel", 17))        -- nil   channel: 17 is not a value of it
```

`synth.Names` lists every path.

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
the file. The full list is `M.tg_schema` in `src/lua/perffile.lua`, also shown in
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
print(performance.name(performance.current()))
```

These calls don't wait for the job to finish. A load or save then runs a step at a time
over the next few main-loop passes, so MIDI keeps being handled meanwhile. To act once a
load is done, use `performance.applied`.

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

A checkpoint is the whole configuration: the performance, the master volume, the tune
offset, any tunings, and the settings changed since boot (`config.set`). It doesn't
include the notes sounding or the scripts loaded.

```lua
local config = require "config"
config.set("midi.program_change", false)   -- "live": applied now
config.set("engine.polyphony", 12)         -- "reboot": from the next boot
config.set("midi.program_change", nil)     -- back to the settings file's
print(config.get("reverb.size"), config.changes())
```

A module whose settings can change at once registers a handler,
`config.on_change({ "mysection" }, function(cfg, path) ... end)`, next to the code
that reads them: each built-in module does so at its end. A script can follow any
setting the same way (`config.on_change("reverb", ...)`): every handler that matches
runs, the built-in ones too, and a script's handlers go when it is unloaded.

```lua
local checkpoint = require "checkpoint"
checkpoint.save(1)        -- keep it as slot 1, and write SD:/checkpoints/1.lua
checkpoint.load(1)        -- back to it (from the card after a reboot)
local cp = checkpoint.take()     -- a plain table: checkpoint.restore(cp) applies it
```

Buttons can do the same with the actions `checkpoint_save:N` and `checkpoint_restore:N`.

## Extending the UI

### A menu item

```lua
local hooks = require "hooks"
local menu = require "menu"

local amount = 0

hooks.on("menu.build", function(menus)
  table.insert(menus.main, menu.value_item {
    name = "Echo Repeats", min = 0, max = 8,
    get = function() return amount end,
    set = function(v) amount = v end,
  })
end)
```

`menus` holds every menu: `main`, `tg`, `effects`, `performance`, `midi`,
`edit_voice` and the rest. Add items to any of them, or change or remove existing ones.
Pass `format = function(v) return v .. " ms" end` to change how the value is shown.

`menu.submenu_item("Echo", { item, ... })` makes a submenu of items.

`menu.message("Echo", "Repeats", "4")` shows a short message, then puts the screen back.

To rework the menus as a whole (reorder, rename, drop items, change a value's range or
how it shows), copy `src/lua/menu/layout.lua` to `SD:/lua/menu/layout.lua` and edit it there. It
holds only the menus' data: the layout (`build`), the ranges (`TGParameters` and the
rest) and the formats. The handlers and navigation stay in `menu.lua`.

### A new action for buttons

Actions are what buttons and encoders run (see [configuring.md](configuring.md)). A
script can add its own:

```lua
local actions = require "actions"
local synth = require "synth"

local octave = 0
actions.register("octave_up", function(amount)
  octave = math.min(octave + (amount or 1), 3)
end)
actions.register("octave_down", function(amount)
  octave = math.max(octave - (amount or 1), -3)
end)
```

Then bind them in `minidexed.lua`:

```lua
controls.buttons = {
  { pin = 5, click = "octave_up" },
  { pin = 6, click = "octave_down" },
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
```

`examples/scripts/twoknobs.lua` uses these for two encoders: one moves through the
items, the other changes the value of the item shown.

`menu.path()` gives the screen shown as a path (`"/TG1/Cutoff"`), so
`menu.go(menu.path())` comes back to it later.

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

Return true to use the report up. `pckeyboard.Enabled = false` stops the built-in
handling (notes on two letter rows, the menus on the arrows) altogether, and
`pckeyboard.Actions[code] = "action"` changes single keys. A report holds the whole
state: a key is pressed when its code first appears.

### Hardware of your own: GPIO, I2C and SPI

`gpio.read(pin)` and `gpio.write(pin, level)` work single pins: extra buttons, LEDs, a
button matrix scanned from a `tick` hook. The Pi has no analog inputs, so knobs, faders
and more inputs come through I2C or SPI chips:

```lua
local i2c = require "i2c"
local sched = require "sched"
local actions = require "actions"

-- An ADS1115 ADC at 0x48: channel 0, a knob, read 50 times a second
local last = nil
sched.every(20, function()
  i2c.write(0x48, { 0x01, 0xC3, 0x83 })           -- start a conversion of AIN0
  local b = i2c.write_read(0x48, { 0x00 }, 2)     -- the last result
  if not b then return end
  local v = math.floor(((b[1] * 256 + b[2]) % 32768) / 256)   -- 0-127
  if v ~= last then last = v; actions.run("set:tg1.cutoff=" .. math.floor(v * 99 / 127)) end
end)
```

`i2c.write`, `i2c.read(address, n)` and `i2c.write_read(address, bytes, n)` return nil
and a reason on failure ("no answer" if nothing is at the address); `i2c.scan()`
lists the addresses that answer. The bus (GPIO 2 and 3, 400 kHz) is shared with an
I2C display and the DAC.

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

### A console command

```lua
local console = require "console"

console.add("octave", function(args)
  print("octave is " .. octave)
end, "", "show the octave")
```

## Saving a script's settings in the performance

A script can store its own values in each performance file, so they change with it:

```lua
local hooks = require "hooks"
local amount = 0

hooks.on("performance.save", function(perf, extra)
  extra.echo = { repeats = amount }          -- numbers, strings, booleans, tables
end)

hooks.on("performance.load", function(perf, data)
  local mine = data.scripts and data.scripts.echo
  amount = mine and mine.repeats or 0
end)
```

A module can add a section of its own to the performance file, applied as it loads
and gathered as it saves: `table.insert(performance.Sections, { "name", apply =
fn(value), gather = fn() })`, with the name in `perf.Tables` so the file keeps it.

## Unloading cleanly

When a script is unloaded or replaced, its hooks, scheduled tasks, curves, modulation
routes, actions, console commands, named responses and SysEx handlers
(`midi.add_sysex`) go with it. A module that keeps things for scripts registers its own
clean-up with `hooks.on_release(name, fn(owner), reset)` (`reset`, if given, clears
everything of its kind on a MIDI System Reset). For anything else, such as notes it is still holding, return a table with an
`unload` function:

```lua
return {
  unload = function()
    for note in pairs(held) do midi.note_off(1, note) end
  end,
}
```

## When things go wrong

A broken script can't take the instrument down:

- **An error in a handler** is logged, and that handler is removed. The other handlers
  and the built-in MIDI handling carry on.
- **An error while loading** means the script is skipped, and nothing it hooked in stays.
  If it was replacing a script, the old version is loaded again (see *Live coding*).
- **Code that runs too long** (`lua.watchdog_stop`, 1 s by default) is stopped. For this,
  scripts run in LuaJIT's interpreter, not compiled (`scripts.Compile = false`): compiled
  code is faster but the watchdog cannot stop a compiled loop. A script that needs the
  speed, and is trusted not to hang, can set `scripts.Compile = true` in
  `SD:/lua/startup.lua` (or `modules = { scripts = { Compile = true } }` in the settings).
- **All Notes Off and System Reset** always work, because they are handled before any
  script sees them. System Reset also unmutes, puts the master volume back to its
  setting (`sound.master_volume`), cancels all scheduled tasks and curves, and puts
  the scripts back as they were at boot: every script is unloaded, and those in
  `SD:/lua/scripts/` are loaded again. So a script loaded over SysEx or from the console
  that misbehaves goes. The steps it takes are a list, `midi.ResetSteps`; each runs on
  its own, so one that fails does not stop the others.
- **Safe mode** gives a clean start: a full reset that loads no user scripts. Send
  `tools/lua-sysex.py reset --safe`, or hold the reset button.
- **Problems are shown without a console:** each of these errors is kept, with the
  settings and performance values that were not valid, for the display's message
  after boot and the menu's Problems (see [Safety](configuring.md#safety)). A script
  can report a mistake in its own data the same way:
  `require("fault").warn("chords.lua", "chord 3: no notes")`.

## The serial console

With `logdev=ttyS1` in `cmdline.txt`, the serial port (GPIO 14/15, 115200 baud) shows
the log and takes commands. With `network.telnet = true` the same console is on the
network: `telnet MiniDexed.local` (the hostname, or the IP address the screen shows).

| Command | Does |
|---|---|
| `help` | Lists the commands |
| `lua CODE` | Runs Lua and prints the result: `lua require("synth").get(1, "volume")` |
| `script` | Lists the scripts. Also `script load NAME`, `unload`, `delete`, `reload`. |
| `hooks` | Lists the handlers on each hook point |
| `set PATH VALUE` | Changes a setting while running; `set` alone lists those changed |
| `menu goto /TG1/Note Limits/Low` | Goes to a menu item by name, as the buttons would; `menu up`, `menu select` send one event |
| `midi umidi1 90 3C 64` | Sends a MIDI message in, as if from a device |
| `tempo [BPM\|start\|stop]` | The tempo and the beat; sets the bpm, starts or stops |
| `mod` | The modulation routes and what they move; `mod add lfo1 cutoff 0.3 1`, `mod lfo 1 sine 2`, `mod clear` |
| `reset`, `reboot` | Resets or restarts |
| `wait MS` | Waits before the next command, while everything else goes on |
| `echo TEXT` | Writes a line to the log |
| `log save [PATH]` | Writes the recent log (the last 16 KB, kept across a reset) to a file, `SD:/minidexed.log` by default: read it over FTP when there is no serial console. A script can call `require("logging").save()` |

### Commands at boot: `test/boot.cmd`

If `SD:/test/boot.cmd` exists, its commands run at every boot, one per line. Lines that
start with `#` are comments. This works without a serial port, and the commands and
their results appear in the log, including on an HDMI screen. Use it to try things out
or to run a test on a Pi with no serial adapter:

```
# Effects tour over the demo scale (debug.demo = true)
wait 3000
lua require("synth").reverb_type("dattorro")
wait 10000
lua require("synth").reverb_type("plate")
lua require("synth").delay("level", 0.5)
wait 10000
lua require("synth").delay("level", 0)
lua require("synth").chorus("level", 1)
wait 10000
lua require("synth").chorus("level", 0)
echo effects tour done
```

The file must be `test\boot.cmd` on the card. Windows may hide a `.txt` that Notepad
added to the name, so turn on file name extensions in Explorer to check. If the file is
found, the log shows `Running SD:/test/boot.cmd`. Rename or delete it to stop it running.

## Going further

- **Built-in modules:** every module is a file in `src/lua/`, and each file begins with
  a summary of what it offers. The useful ones for scripts are:
  - `hooks`, `sched`, `curves` and `actions`;
  - `synth`, `midi`, `menu`, `performance` and `display`;
  - `config.current`: the settings (`config.set` changes one while running).
- **Module constants:** a module's constants (an upper-case name, such as
  `pckeyboard.Velocity` or `cpuguard.Slow`) can be set without changing the module, from
  the `modules` setting in `minidexed.lua`:
  `modules = { pckeyboard = { Velocity = 90 }, menu = { MessageTime = 2000 } }`.
  A value must have the type of the one it replaces. Times are in milliseconds.
- **Replacing a module:** the modules are built into the kernel, and the card has no
  copies of them. To change one without rebuilding, copy its source file from `src/lua/`
  into `SD:/lua/`, keeping its folder (`src/lua/menu.lua` goes to `SD:/lua/menu.lua`),
  then edit it. A file there replaces the built-in module of the same name. The card's
  `SD:/lua/` folder is listed when Lua starts, so a module copied there while running
  is used after the next reset.
  - **Boot time:** a module read from the card takes longer than a built-in one. All of
    them together add about 150 ms to the boot (on a Pi 4), so copy only the ones you change.
  - **All of them:** set `lua.restore_modules = true` once to write every built-in module
    there as a starting point.
  - **Safe mode** ignores these files.
  - **Kernel updates:** modules written for an older release and never edited are
    skipped, and the new kernel's own are used. Modules you edited are still used, with
    a warning in the log.
- **Examples:** `examples/scripts/` has complete scripts: transpose, spread, autochord
  and arpeggio.
