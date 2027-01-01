# Lua API at a glance

Look up a function by what you want it to do, from playing notes to
changing a performance or driving a display. For a working first script,
start with [Using Lua](using_lua.md#a-first-script).

Load a module with a line such as `local synth = require "synth"`. For
full signatures and return values, read the header of its file in
[`src/lua/`](../src/lua/), or in the release ZIP's `lua-modules/` folder.
[Module index](../src/lua/README.md)

**In this page:** [ways in](#ways-in), [the rules](#the-rules), [hooks](#hooks-hooks), [time](#time-sched-and-tempo), [phrases](#phrases-on-the-beat-sequence),
[MIDI](#midi-midi), [the TGs](#the-tgs-synth-expression-response-tuning), [voices and waves](#voices-patch-waves-and-algorithms),
[effects, curves, modulation](#effects-and-moving-things-fx-curves-modmatrix-targets),
[performances and settings](#performances-and-settings-performance-checkpoint-config),
[the interface](#the-interface-actions-menu-display-console), [recording](#recording-record-smfplay),
[hardware](#hardware-gpio-i2c-spi-hardware-gamepad),
[the system](#the-system-scripts-live-fault-logging-card-osc-buildinfo).

## Ways in

| Where | What runs | See |
|---|---|---|
| `SD:/lua/scripts/NAME.lua` | A script, loaded at boot in name order. The usual place for your code. | [Using Lua](using_lua.md#a-first-script) |
| FTP to `lua/scripts/` | The script, loaded at once, replacing its old version ([`tools/live.py`](../tools/live.py)) | [Live coding](live_coding.md) |
| MIDI SysEx | A script, loaded at once, and stored with `--store` (`tools/lua-sysex.py load`) | [Using Lua](using_lua.md#a-first-script) |
| MIDI SysEx, from a program | Any parameter by name: listed, read, set, watched ([`tools/lua-sysex.py`](../tools/lua-sysex.py)) | [Using Lua](using_lua.md#asking-the-synth-over-midi) |
| Console: `lua CODE` | One line, straight away, on the serial port or telnet (on the HDMI screen: F12, and the code alone) | [The serial console](using_lua.md#the-serial-console) |
| `SD:/test/boot.cmd` | Console commands, at every boot | [Commands at boot](using_lua.md#commands-at-boot-testbootcmd) |
| `SD:/lua/startup.lua` | Once, before anything else: the boot steps, the main loop's tasks | [Using Lua](using_lua.md#three-ways-to-run-code) |
| `modules = { ... }` in `minidexed.lua` | A module's constants (upper-case names) changed | [Going further](using_lua.md#going-further) |
| `SD:/lua/NAME.lua` | A built-in module replaced by your copy (`menu/layout.lua` rearranges the menus) | [Going further](using_lua.md#going-further) |
| OSC | Notes, any parameter by name, actions; `osc.map` gives a surface's addresses a meaning | [OSC](configuring.md#osc) |

## The rules

- Use 1-based numbers for TGs, Lua MIDI channels, voices, banks,
  performances and operators. MIDI data fields such as note, program and
  controller numbers retain their 0–127 values.
- **A handler that returns `true`** consumes the event on hooks that
  allow it. Notification hooks run all their handlers.
  [Which hooks allow this](using_lua.md#hook-points)
- Check each setter's documented return values. Many return `true` or
  `nil, reason`. For a queued load or save, check the completion callback
  for the result.
- **Everything a script makes belongs to it:** hooks, tasks, curves,
  modulation routes and sources, actions, console commands, named curves,
  waves and SysEx handlers all go when the script is unloaded or replaced.
- **Names are shared:** a parameter has one name everywhere: in a
  performance file, a CC map, MIDI learn, `set:` actions, curves,
  modulation and OSC (`"cutoff"`, `"tg2.volume"`, `"op3.level"`,
  `"reverb.size"`).

## Hooks: `hooks`

| Function | Does |
|---|---|
| `hooks.on(point, fn [, { order, name }])` | Adds a handler; lower `order` runs first (default 0) |
| `hooks.off(point, fn_or_name)` | Removes one (by name: from a script, only its own) |
| `hooks.run(point, ...)`, `hooks.point(name [, kind])` | Runs, or declares, a point of your own |

The points (MIDI by message type, the controls and menus, the display and
screen, performances, the transport, OSC, files, the network, MIDI learn)
and their arguments are listed in [Hook points](using_lua.md#hook-points).

## Time: `sched` and `tempo`

| Function | Does |
|---|---|
| `sched.after(ms, fn, ...)` | Runs `fn(...)` once, later |
| `sched.every(ms, fn, ...)` | Runs it every `ms` until it returns `false` |
| `sched.at(us, fn, ...)`, `sched.now()` | At a time; the time in µs since Lua started (a full reset starts it again) |
| `sched.work(fn, done)` | Long work in the background: `fn(step)` calls `step()` every so often, `done(ok, result)` comes at its end. `work:cancel()` drops it |
| `sched.cancel(task)` | Cancels one (or `task:cancel()`) |
| `tempo.every(beats, fn, ...)` | `fn(beat, ...)` on every multiple of `beats` (1/4: sixteenths) |
| `task:early(ms)` | That task, or one of `tempo.at` or `after`, called so long before its time: `fn(beat, delay, ...)`, the delay for `midi.note_on` |
| `tempo.at(beat, fn, ...)`, `tempo.after(beats, fn, ...)` | Once |
| `tempo.beat()`, `tempo.bpm()`, `tempo.set_bpm(bpm)` | Where the beat is; the tempo (`set_bpm` gives the tempo set, held to the range) |
| `tempo.tap()` | A tap in time: from the second on the tempo is that of the last ones. Gives the tempo and how many taps it is from, or `nil` and why (a MIDI clock drives) |
| `tempo.bar()`, `tempo.time_signature()`, `tempo.set_time_signature(text)` | The beats in a bar, by the time signature ("4/4") |
| `tempo.next([beats])` | The beat of the next bar line, or of the next multiple of `beats` |
| `tempo.ms(beats)` | How long that is now, in ms |
| `tempo.start()`, `stop()`, `continue()`, `running()`, `source()` | The transport; `"internal"` or `"midi"` |
| `tempo.moving()`, `tempo.follows()` | Whether the beat moves; the device whose MIDI clock is followed, whether its clocks still arrive, and the ms since the last |
| `click.play(hz [, db [, ms [, delay_ms]]])` | A beep in the output, of no TG, which no recording has: -18 dB and 40 ms if not said |

## Phrases on the beat: `sequence`

Notes and other events at beats, from a MIDI file or a script's own, changed as they play
([Phrases and MIDI files on the beat](using_lua.md#phrases-and-midi-files-on-the-beat): the events' fields, and what is exact).

| Function | Does |
|---|---|
| `sequence.load(path [, opts] [, fn])` | A MIDI file as a sequence, or `nil` and why. `opts`: `tracks`, `timing = "file"`, `bar`. `fn(seq)` once it is read |
| `sequence.new([opts])` | An empty one. `opts`: `bar`, `length` (beats) |
| `seq:play([opts])`, `seq:stop()` | `opts`: `at` (`"bar"`, `"beat"`, `"now"` or a beat), `loop`, `from`, `replace` (another, which plays until this one starts), `to` (`"hooks"` or a device) |
| `seq:state()`, `seq:beat()` | `"stopped"`, `"loading"`, `"waiting"` or `"playing"`; where it is |
| `seq:mute(part [, on])`, `seq:transpose(semitones [, part])`, `seq:parts()` | By track, or by channel in a file of one track; what parts there are |
| `seq:between(from, to [, part])` | The events there, to read and change: `for e in seq:between(16, 32) do` |
| `seq:add(beat, kind, ...)`, `seq:add(beat, fn)`, `seq:remove(e)`, `seq:move(e, beat)`, `seq:clear([from, to])` | Changes what there is, also as it plays |
| `seq:twin()` | Another player of the same events |
| `seq.length`, `seq.bar`, `seq.bpm`, `seq.name` | The loop's beats, a bar's beats; a file's first tempo and name |
| `sequence.LookAhead`, `sequence.Late` | How many ms ahead notes are handed over (30), and how late one may still be struck (100) |

## MIDI: `midi`

| Function | Does |
|---|---|
| `midi.note_on(ch, note, vel [, delay_ms])`, `midi.note_off(ch, note [, delay_ms])` | Plays a note as if it came in, without the hooks; the delay is sample-accurate |
| `midi.control(ch, cc, value)` | A control change, the same way |
| `midi.play(status, d1, d2 [, delay_ms])` | Any message, from its bytes |
| `midi.input(device, status, d1, d2 [, from])`, `midi.input(device, bytes)` | A message through the hooks, as if from `device`. `from`: the input it was first played on, for what plays again: a TG that hears only that input hears it too (the hooks: `m.from`) |
| `midi.hearing(ch, msg)` | The TGs that a note on channel `ch` reaches, as a list, from where a hook's `msg` came: by their channels and their inputs |
| `midi.release(device)` | What came in by `midi.input(device, ...)` and is still held, let go |
| `midi.release_own()` | Every note and pedal the calling script holds, let go (a stop); as at its unload |
| `send.midi{ note_on = 64, length = 500 }`, `send.osc("/tg1/cutoff", 70)` | A MIDI message by name, or an OSC one, as if it came in; `send_midi` and `send_osc` in the screen's Lua consoles ([in a line](using_lua.md#midi-and-osc-to-the-synth-in-a-line)) |
| `midi.send(device, data, n)` | Sends a message out (`"umidi1"`, `"ttyS1"`, ...) |
| `midi.panic()` | Every TG silent, the effects' tails gone, and the `midi.panic` hooks run: what makes notes stops |
| `midi.tg_device(tg, "umidi1,ttyS1")` | The inputs a TG listens to (`""`: any) |
| `scales.Keys`, `scales.Names`, `scales.of[name]`, `scales.nearest(note, steps, key)` | Keys and scales by name, and the nearest note of one |
| `rng.new(seed)` | Random numbers of the script's own, the same from the same seed: `r()`, `r(n)`, `r(m, n)`. `math.random` is new at each start (`lua.random_seed`) |
| `midi.add_sysex(entry)` | A SysEx handler of your own |
| `require("events").devices()` | The input devices' names |

## The TGs: `synth`, `expression`, `response`, `tuning`

| Function | Does |
|---|---|
| `synth.set(tg, path, value)`, `synth.get(tg, path)` | Any TG setting, as a performance file has it: `"volume"`, `"pan"`, `"voice"`, `"channel"`, `"pitch_bend.range"`, ... (`synth.Names` lists them) |
| `synth.voice_set(tg, field, v)`, `synth.voice_get(tg, field)` | A voice parameter, as the voice keeps it (the DX7's: its bytes, algorithm 0-31): `"algorithm"`, `"op3.level"`, `"lfo.speed"` |
| `synth.set_wave(tg, op, name, params)`, `synth.wave(tg, op)` | An operator's wave |
| `synth.op_gain(tg, op, x)`, `synth.amount_offset(tg, op, x)` | An operator's level, moved from the voice's (-99 to 99, steps of 0.75 dB); its wave's amount, moved from the voice's (-99 to 99): as the `opN.gain` and `opN.amount` targets |
| `synth.op_pitch(tg, op, x)` | An operator's pitch, moved from the voice's (-48 to 48 semitones): as the `opN.pitch` targets |
| `synth.key_curve(n, spec)` | Key curve n (1-16), for every TG: a function of the note, `{ note, offset }` points or 128 offsets; `nil`: flat |
| `synth.note_on(tg, note, vel)`, `synth.note_off(tg, note)`, `synth.silence(tg)` | Plays one TG, whatever its channel |
| `synth.layer_gain(tg, what, fn)` | How loud the TG has each `"note"` or `"velocity"`: `fn(0-127)` gives 0 to 1; `nil`: none ([Layers of your own](using_lua.md#layers-of-your-own)) |
| `require("layers")`: `fade(x, curve)`, `range(v, low, high, width, curve)` | The gains of a fade and of a range with soft edges |
| `synth.voice_update(tg, voice, ext)` | Changes the voice's bytes that differ, the notes playing on |
| `synth.voice_name(tg)`, `synth.tg_count()` | The voice's name; how many TGs |
| `synth.sound(tg)`, `synth.set_sound(tg, x)` | What a TG plays, as a value (its synth, bank, voice and every edit), and played again, by it or another TG: for an undo, or a copy |
| `synth.synths()`, `synth.synth(tg)`, `synth.play_synth(tg, name)` | The synths in this kernel (`{ { name = "pad", label = "Pad" }, ... }`); the one a TG plays, by name; another for it ([Other synths](configuring.md#other-synths)). The functions here for voices are then of the synth that the TG plays |
| `synth.keep_voice(tg [, done])`, `synth.store_voice(tg, bank, n [, done])` | The TG's voice into the first free place of the favourites: its bank and number; and into the place you say (of a synth other than the DX7 only bank 128 can be written). With a function as the last argument the card is written in the background, without holding up the notes, and the function is called with the answer |
| `synth.library()` | The library of voices: `L.open()` reads it (in the background; `L.ready()`), `L.find(text)` gives voices, `L.name(id)`, `L.play(tg, id)` ([`library.lua`](../src/lua/library.lua) has the rest) |
| `synth.voice_count(tg)`, `synth.voice_info(tg, n)` | Voices sounding and keys down; one voice's note and level |
| `synth.set_master_volume(v)`, `synth.master_volume()`, `synth.mute(on)` | The output |
| `require("mutesolo")`: `mute(tg, on)`, `solo(tg, on)`, `solo_off()`, `clear()`, `silent(tg)` | A TG muted or soloed till a performance is loaded (`on` left out: the other way round); whether it is not heard |
| `synth.grain(tg, { at, size, pitch, level, pan, delay })` | One grain of the sound of a TG that plays the granular synth, exact to the sample ([grains from a script](../src/cores/grain/README.md)) |
| `expression.note_gain(tg, note, gain)`, `expression.note_pitch(tg, note, semitones)` | One playing note's level and pitch |
| `expression.poly_pressure(db)` | Poly aftertouch swells each note (`nil`: off) |
| `response.set(tg, source, curve)`, `response.get(tg, source)` | Velocity and controller curves: `"soft"`, a point table, `{ power = 2 }` |
| `response.define(name, points, interp)` | A named curve of your own |
| `tuning.load(scl [, kbm])`, `tuning.set(tg, hz)`, `tuning.clear(tg)` | A Scala file's scale, `tuning.load("SD:/tuning/harry7.scl")`; play it on a TG (`"all"`), until the script goes; back to the performance's |
| `tuning.retune(tg)` | The notes that sound take it too |
| `tuning.set_offset(cents)` | Master tune |

## Voices: `patch`, `waves` and `algorithms`

| Function | Does |
|---|---|
| `patch.get(tg)`, `patch.set(tg, t)` | A TG's voice as a readable table, and back |
| `patch.to_sysex(t, ch)`, `patch.from_sysex(data)` | A DX7 single voice dump |
| `patch.bank(data)`, `patch.to_bank(list)` | A 32-voice bank, as 32 tables |
| `patch.text(voice)` | A voice as Lua text, as a performance saves it |
| `waves.define(name, harmonics, params, label)` | An operator wave of your own, from harmonics |
| `waves.define_morph(name, tables, param2, label)` | A wave of your own that goes through 2 to 8 tables by its amount; `(name, a, b, param2, label)` for two |
| `waves.pd(bend, knees)`, `waves.shape(curve, drives)` | Tables for it, by phase distortion and by waveshaping |
| `waves.cycle(y)` | The harmonics (amplitudes, phases) of the cycle `y(t)`, `t` from 0 to 1 |
| `algorithms.define(n, def)` | Algorithm n (33-128) of your own: `{ name, mod, out, feedback, dx7 }` ([Algorithms of your own](using_lua.md#algorithms-of-your-own)) |
| `algorithms.clear(n)`, `algorithms.name(n)` | Forgets one (it plays as algorithm 1); its name |
| `algorithms.compile(def)` | A definition as the engine's program, or nil and why |

## Effects and moving things: `fx`, `curves`, `modmatrix`, `targets`

| Function | Does |
|---|---|
| `fx.set(effect, param, v)`, `fx.get(effect, param)` | Any effect parameter, in its units: `fx.set("delay", "time_left", 300)` |
| `fx.effects` | Every effect and parameter, with ranges and units |
| `fx.route { ... }`, `fx.route()` | The effects' order and buses |
| `curves.play { target, points, interp, loop }` | A parameter follows a curve at audio rate; returns a slot |
| `curves.stop(slot)` | Stops it; the setting comes back |
| `modmatrix.route { source, target, depth, tg, by }` | A modulation route of your own (`by`: a second source that scales the depth) |
| `modmatrix.macro(n)`, `modmatrix.set_macro(n, v)` | A macro's value (0-127) and its name; sets the value |
| `modmatrix.lfo(n, { shape, rate })`, `modmatrix.eg(n, { rates, levels })` | Sets LFO n, or envelope n (1-8 each), for as long as the script is there; `nil` removes it |
| `modmatrix.source(name, fn)` | A source of your own: `fn(now_us)` returns its value |
| `modmatrix.set(m)`, `modmatrix.get()` | The performance's whole matrix |
| `targets.find(name)` | Anything by name: `t.get(tg)`, `t.set(tg, v)` |

## Performances and settings: `performance`, `checkpoint`, `config`

| Function | Does |
|---|---|
| `performance.select(n [, done])` | Loads performance n of the bank listed, in the background; `performance.select(n, done, nil, bank)`: of another bank |
| `performance.bank_select(bank [, done])` | Lists another bank, and loads nothing |
| `performance.save_as([default])`, `performance.save_new(name)`, `performance.delete(n)` | Saves (`default` true: as what the Pi starts with), saves as new, deletes. `save_as` and `save_new` take a last argument `done(ok, why)`, called when it has ended, as the loads do; for `delete` it is the third (`performance.delete(n, nil, done)`) |
| `performance.current()`, `performance.wanted()`, `performance.name(n)` | Which one; the one asked for last; a name (`performance.name()`: the current one's) |
| `performance.capture()`, `performance.apply_table(t [, where])` | The current performance as a table; apply one (`where`, from `performance.where()`: go back to its file too) |
| `performance.peek(n, done)`, `performance.take(peek, { { tg = 2, to = 1 } } [, done])` | Looks into a performance without loading it: `done(peek)`; takes some of its TGs into TGs here |
| `performance.script_settings(name, rows, apply, changed)` | A script's settings, saved with the performance; `menu.settings(title, cfg [, items])` is a menu made of them (and of `items` first), `menu.setting_item(cfg, key)` one item; each is the target `script.NAME.KEY` |
| `performance.set_setting(cfg, key, v)`, `performance.setting_range(cfg, key)` | Sets one of them as its menu item does; its range and default |
| `performance.export(path [, tg])` | Writes it, or one TG, as JSON for the patch editor |
| `checkpoint.save(slot)`, `checkpoint.load(slot)` | Keeps and restores the whole configuration |
| `checkpoint.take()`, `checkpoint.restore(cp)` | The same, as a table |
| `config.get(path)`, `config.set(path, v)` | A setting while running: `"midi.program_change"` (a script's goes back when it is unloaded) |
| `config.changes()`, `config.on_change(paths, fn)` | What changed; follow a setting |
| `config.current` | Every setting, as a table |

## The interface: `actions`, `menu`, `display`, `console`

| Function | Does |
|---|---|
| `actions.register(name, fn)` | A new action for buttons, encoders, MIDI buttons and OSC |
| `actions.run("set:tg2.volume=100")` | Runs any action: `"perf:3"`, `"goto:/TG1/Voice"`, `"panic"` |
| `menu.target_item(name, path)` | A menu item that edits a target (`"tg{tg}.cutoff"`, `"reverb.size"`, a setting) |
| `menu.value_item { name, min, max, get, set }` | A menu item that edits a value (add it in `menu.build`); `choices = { ... }` in place of `min` and `max`; `ask = fn(v)` gives a question (`"Lose 9:40?"`), or nil, before a value is set that loses something: No first |
| `menu.add(list, item [, after])` | Puts an item in a menu (`menus.main`), after the item named `after`, else at the end. A name has 14 letters at most; the log says which are longer |
| `menu.command_item { name, run, ask }`, `menu.submenu_item(name, items)` | A command; a submenu |
| `menu.message("Echo", "Repeats", "4")` | A short message on the display, then the screen as it was |
| `menu.welcome("Hello\nthere")` | A welcome on the display (and the HDMI menu) until the first control or PC key, which it uses up if it is the menus'; `""` ends it |
| `menu.event(name)`, `menu.go(path)`, `menu.current()`, `menu.path()` | Drive the menus from code |
| `display.redraw()` | Draw again (the `display.draw` hook fills extra rows) |
| `panels.show(tree)`, `panels.widget { rows, draw, update }` | A layout of panels on the HDMI screen; a widget of your own in one ([HDMI screen](configuring.md#hdmi-screen), [Make a stage display](hdmi_stage.md)) |
| `console.add(name, fn, usage, description)` | A console command |

## Recording: `record`, `smfplay`

| Function | Does |
|---|---|
| `record.start()`, `record.stop()`, `record.toggle()` | Records the output to memory (`record.mode` in the settings); a stop in once mode saves too, with `record.save_on_stop`. `toggle` stops, saves what is held and not saved, or starts |
| `record.save([name])`, `record.abort()` | Saves what is held to a new file (the sound waits meanwhile, but not with `record.save = "background"`); stops a save |
| `record.status()` | `state`, `mode`, `seconds`, `max_seconds`, `peak`, `clips`, `file` (the last saved), `next_file`, `room` (the seconds there is room for, if known), `cut` (why the last one ended by itself)... The hook point `record.changed` runs at each change of state |
| `smfplay.play(path, opts)` | Plays a MIDI file as if it came in; `opts`: `loop`, `tempo`, `tracks`, `device`, `patch`, `record` ([Playing a MIDI file](using_lua.md#playing-a-midi-file)) |
| `smfplay.stop()`, `smfplay.status()` | Stops it; its state, file, position and length |

## Hardware: `gpio`, `i2c`, `spi`, `hardware`, `gamepad`

| Function | Does |
|---|---|
| `gpio.read(pin)`, `gpio.write(pin, level)`, `gpio.pulse(pin, ms)` | Single pins (BCM numbers) |
| `i2c.write(addr, bytes)`, `i2c.read(addr, n)`, `i2c.write_read(addr, bytes, n)`, `i2c.scan()` | I2C devices on GPIO 2 and 3 |
| `spi.transfer(bytes, { cs, clock, mode })` | SPI (with `spi.bus = 0` set) |
| `gamepad.state(n)`, `gamepad.value(n, name)` | Game pad n (1-4) as last read: its buttons held and its axes; one button or axis |
| `gamepad.set_bindings(t)` | Bindings of the script's own over the settings' (`{ a = "note:60", b = "chord:60+64+67", left_y = "cc:74" }`) |
| `gamepad.rumble(n, mode)`, `gamepad.led(n, mode)` | A pad's rumble and LEDs, where it has them |
| `hardware.encoder(slot)`, `hardware.display()`, `hardware.dac()` | Checks for encoder activity or a response from the display or DAC. Returns `true`, `false`, or `nil` and a reason when it cannot check. |
| `segments.take(n)`, `segments.release(n)` | Borrow a configured HT16K33 display and return it to its normal view. [Draw on a segment display](segments.md#from-a-script) |

## The system: `scripts`, `live`, `fault`, `logging`, `card`, `osc`, `buildinfo`

| Function | Does |
|---|---|
| `scripts.load(name, source)`, `scripts.unload(name)`, `scripts.list()` | Scripts from code |
| `scripts.need("arpeggio autochord")` | Loads the scripts a performance names (from `SD:/lua/library/`, else `SD:/lua/scripts/`), and unloads those it loaded before that are not named now; returns what went wrong |
| `scripts.choose(slot, names)` | The same for a setting's slot (`"screen.dashboard"`): `""` empties it; a reset loads it again. `true`, or `nil` and why. A script two slots hold stays until neither names it; one loaded another way (by hand, or at boot from `SD:/lua/scripts/`) is left as it is |
| `performance.set_load_scripts(names)`, `performance.load_scripts` | The scripts the current performance needs (saved with it) |
| `require("live").sync(beats, bpm)` | Live-coding reloads wait for the bar line |
| `fault.warn(where, text)` | Reports a problem: logged, and listed in the Problems menu |
| `logging.save()` | The recent log to `SD:/minidexed.log` |
| `blackbox.add(a, b)` | Two whole numbers into the [black box](configuring.md#after-a-crash), with the time: what a script would want to know after a crash |
| `blackbox.events()`, `blackbox.text()` | What is in it now |
| `blackbox.chunk_times(since)` | How much of their time the audio's chunks took: `p50`, `p99`, `p999` (percent), `late`, `count`; since: an earlier result |
| `card.locked()`, `card.mode()` | Whether the SD card is read-only ([`boot.mode`](configuring.md#read-only-iron-and-lockdown)), and this boot's mode. A script that saves by itself should look first; `io.open` to write returns nil and why, and tells the user |
| `sdram.sync(done)`, `sdram.status()` | With [the card in RAM](using_lua.md#the-card-in-ram): what has changed written to the card; how much that is |
| `require("jobs").remove_file(path, done)` | Deletes a file of any size while MiniDexed plays (`os.remove` refuses one over 256 MB) |
| `card.reboot(mode, minutes)` | Restarts into that mode, for that boot only (nil: as the settings have it); with minutes, that boot ends by itself after so long |
| `config.has(name)` | Whether this boot's mode leaves a part of MiniDexed on: `"network"`, `"display"`, ... (the names in [`bootmodes.lua`](../src/lua/bootmodes.lua)) |
| `osc.map[address] = { target =, norm = }`, `{ cc = }`, `{ note = }`, `{ action = }` or `function(args, msg)` | What an OSC address does. A script's go when it is unloaded, and what they replaced is back. `msg` has `address`, `args`, `types`, and the sender's `ip` and `port` |
| `osc.reply(msg, address, ...)` | Answers who sent `msg` (at `network.osc_reply_port`, if set). Keep `msg` to tell the same tablet something later |
| `osc.send(ip, port, address, ...)` | Sends a message: `osc.send("192.0.2.5", 9000, "/cue", "verse", osc.float(1))`; `ip` as text, or a number as `msg.ip`. A whole number goes as an int, `osc.float(v)` always as a float. `true`, or `nil` and why |
| `osc.run(address, ...)` | Does what that message would do if it came in |
| `osc.release()` | Lets go the notes and pedals that came by OSC and are held, and no others |
| `mdns.publish(net.name(), "_http._tcp", 80, "path=/")`, `mdns.unpublish(name)` | Tells the local network of a service your script has (withdrawn when it is unloaded). Before the network is up, it waits for it |
| `require("buildinfo")` | The build: `tag` (the nearest git tag), `describe` (`git describe --tags --dirty`), `sha` (the commit's full hash), `date` (the commit's date, ISO 8601) and `dirty` (true if built with uncommitted changes). Made at build time, and logged at boot |
