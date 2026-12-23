# LuaMiniDexed

![minidexed](https://user-images.githubusercontent.com/2480569/161813414-bb156a1c-efec-44c0-802a-8926412a08e0.jpg)

**A DX7-style FM synthesizer for a bare-metal Raspberry Pi, with up to 32 tone generators (64 experimentally on a Pi 4), new operator waves, modern effects and a modulation matrix. Every part of it you would want to change is a Lua script.**

> **AI disclosure:** this Lua fork was primarily authored by Claude Opus 5.5.

LuaMiniDexed is a fork of [MiniDexed](https://github.com/probonopd/MiniDexed). The sound engine (`Synth_Dexed`) and everything that runs at audio rate stay in C++. The configuration, performances, menus, MIDI handling and controls moved to LuaJIT. You can read and change all of these on the SD card, or send new scripts over MIDI while it plays, with no compiler. A plain DX7 voice still sounds exactly as it did.

## What's new since MiniDexed

**Performance**

- **Up to 32 tone generators** (`engine.tone_generators`), with up to 64 notes each, and each TG its own polyphony (a pad 32, a bass 4). More than 16 TGs is for layering, since MIDI has 16 channels. A Pi 4 or 5 starts with 32 TGs of 32 notes, a Pi 2 or 3 with 8 of 16. These are defaults set in Lua, not limits.
- **Up to 64 tone generators, experimentally, on a Pi 4.** By default more than 48 TGs get fewer notes each (64 TGs: 24 notes; all 1536 playing at once, with every effect, took at most 72% of an audio chunk's time on a Pi 4). This is new and less tested than 32.
- **The CPU guard** (`engine.cpu_guard`): it plays fewer notes per TG before the sound can break up. It starts as the Pi nears its heat limit, so the Pi cools before it slows, and when an audio chunk comes near its time. If the Pi slows all the same (too hot, or its supply too low), it halves the notes per TG.

**Sound**

- **Effects:** an alternative Dattorro reverb (with tank modulation, a low cut and freeze, for long ambient tails), a feedback delay, chorus, a five-band EQ, the mix's stereo width and position, and a compressor on the whole mix, alongside the original plate reverb and each TG's compressor (now with its threshold, ratio, attack, release and pre-gain). Every effect parameter is in real units (ms, Hz, dB). The settings hold the defaults, each performance can override them, and the effects can be reordered and rerouted.
- **Delays per TG and per note:** each TG can be delayed by 0-200 ms (to the nearest sample), to layer it just behind another. Scripts can also play single notes late, at sample accuracy (echoes, strums, flams).
- **Poly aftertouch:** each key's pressure can swell its own note (`expression.poly_pressure`), and the hardest-pressed key is a modulation source (`poly_aftertouch`) for any target. `examples/scripts/mpe.lua` gives MPE controllers per-note bend and pressure.
- **Per-note gain and pitch:** scripts can give each note its own level and pitch offset (per-note bends, "analogue" drift).
- **Velocity layers and note filters:** each TG can play only a velocity range (`velocity_low`, `velocity_high`: two TGs on one channel make a soft and a hard layer) and only every Nth note (`note_filter`), besides its key range.
- **Response curves:** velocity and each controller (mod wheel, foot, breath, aftertouch) go through a curve per TG: soft, hard, S-curve, or your own points.
- **Microtuning** from Scala files (`.scl`, `.kbm`), and unison (several TGs detuned and spread from one menu item).
- **Two more filters per TG:** besides the classic lowpass, a state-variable filter (lowpass, bandpass, highpass or notch) and a ladder with a saturator in its resonance loop (1 to 4 poles). Both have a drive, and both self-oscillate at the top of the resonance. Cutoff and resonance work alike in all three, so a TG sounds much the same when its filter changes. The modulation matrix can move the drive. TG menu: Filter; see [Configuring](docs/configuring.md#the-format) (`filter`).
- **From the DX7II and TX802:** key curves (an operator's level across the keyboard follows a curve a script sets, as the DX7II's fractional scaling does), the pitch EG's range (8, 2, 1 or 1/2 octave) and its velocity switch, and random pitch. A voice that doesn't use them plays exactly as before. See [Configuring](docs/configuring.md#beyond-the-dx7).
- **Algorithms of your own:** a script can define algorithms 33 to 128, saying which operators modulate which and which are heard. A definition the DX7's own scheme can play is played that way. Any other plays in an extended mode, which takes any arrangement without a ring: operators numbered in any order, operators heard and modulating at once, up to six sums, and feedback loops through several operators (several loops in one voice, each with its own level). Voices on DX7 algorithms cost nothing more for it. A voice on a loop through three operators costs about 1.7 times as much as a DX7 voice. See [Using Lua](docs/using_lua.md#algorithms-of-your-own).
- **Operator waves:** each operator can play a wave other than the DX7's sine, chosen per operator in Edit Voice. They change the timbre an operator gives as a carrier (heard directly) and as a modulator (a brighter or more complex spectrum in what it modulates):
  - `W1`-`W8`, the TX81Z's eight waves, shaped from the sine: squared off, half-silent, or at twice the rate. Hollower, buzzier and more nasal than the sine, and much brighter as modulators.
  - **Blends** (`even`, `odd`, `rich`): the sine with some 2nd harmonic, 3rd harmonic or both. `amount` (0-99) moves smoothly from the sine, can follow velocity, and can be swept by the mod wheel or any controller, so one operator's colour changes while you play.
  - **Noise** (`noise`): the sine becomes a band of noise around the operator's frequency, from a breathy, pitched whistle (narrow) to a hiss (wide). `amount` mixes it with the sine, and follows velocity and controllers like a blend's; `width` sets the band. With a TX81Z fixed frequency it makes cymbals, hats and wind.
  - **Harmonic waves** (`all`, `odds`, `evens`, `res`): a series of harmonics, saw-like (`all`), square-like (`odds`), or a resonant peak around one harmonic (`res`). Scripts can define their own from a list of harmonics.
  - **Morph waves** (`czsaw`, `czsquare`, `czpulse`, `czdouble`), in the spirit of the CZ-101's: as `amount` rises, the sine turns into a saw, a square, a pulse or a double sine. Route an envelope, an LFO or the mod wheel to the amount for the CZ's sweeps; the mix glides within each block, so a sweep doesn't step. Scripts can define their own, from two tables.
  - **TX81Z features:** its frequency ratios and fixed frequencies, and EG shift (an operator's envelope kept within its top 48, 24 or 12 dB).

  A voice that uses none of these is a plain DX7 voice: it sounds exactly as before, at essentially the same CPU cost. The extras are kept beside the voice: a performance saves them, a bank keeps them in a `.ops.lua` file next to its `.syx` (which stays an ordinary DX7 bank), and they travel over SysEx in MiniDexed's own messages. The default msfa engine plays every wave. The mki and opl engines play W1-W8, and the others as a sine. See [Using Lua](docs/using_lua.md) (Operator waves) and [Configuring](docs/configuring.md).

**Configuration and scripting**

- **Everything is Lua:** settings (`minidexed.lua`) and performances (`performance.lua`) are plain Lua tables, and `tools/ini2lua.py` converts old `.ini` files. Each setting states its range or choices; a value out of range is kept to it, with a warning in the log. Performance files save only what differs from the defaults.
- **The menus, MIDI handling, controls and displays are Lua modules** that you can read and change. A copy on the SD card replaces the built-in one.
- **Your own scripts** load from the SD card at boot, or over MIDI SysEx while it runs. They can filter or make notes, add menus, actions, console commands, SysEx handlers and response curves, and change performances. Unloading a script removes everything it added. A performance can name the scripts it needs (an arpeggiator, say): they load and unload with it. `examples/scripts/` has transposition, chords, arpeggios, TG spread, a voice morph, mix scenes, a set list, a phrase looper, the DX7's envelopes worked out in Lua, and several LFOs at once.
- **A modulation matrix in every performance:** LFOs (sine, triangle, saw, square, random, smooth; in Hz or in beats of the tempo) and controllers (mod wheel, aftertouch, any CC) routed to any TG setting, an operator's level or wave amount, or an effect parameter, at audio rate. An LFO on an operator's level is a second LFO beside the voice's own, and an LFO can start again at each note (`key_sync`). A performance can also set its own tempo and effects, and hold its voices as tables, with no bank needed.
- **A scheduler, event hooks and audio-rate curves** let scripts build arpeggiators, LFOs and sweeps. A table interpolator in the C++ audio path gives smooth audio-rate parameter changes.
- **Tempo and MIDI clock:** one beat for everything timed in music: the internal tempo or the MIDI clock that comes in (with Start, Stop and Song Position), with swing. The internal clock can be sent out, and a performance can keep its own tempo. Script tasks, LFOs and live-coding reloads can follow it.
- **Live coding:** a script copied to the card over FTP runs at once, replacing the old version. If the new one fails to compile or errors in its first seconds, the old one comes back, and the error shows on the display and in the log. `tools/live.py --watch` sends a file every time you save it. Reloads can wait for the next bar line so they land on the beat. See [Live coding](docs/live_coding.md).
- **Checkpoints:** the whole configuration (the performance, the master volume and tuning, the settings changed since boot) can be kept in a slot and gone back to, from a button, a script or the console. Scripts can also read the current performance as a table, change it and apply it.
- **One name for everything that can move:** a TG setting (`"cutoff"`, `"pitch_bend.range"`), a voice parameter (`"voice.algorithm"`, `"op3.level"`), one TG's or every TG's (`"tg3.volume"`, `"all.cutoff"`), an effect parameter (`"reverb.size"`) or a setting (`"performance.select_channel"`). The same names are used by the performance files, the CC map, MIDI learn, the `set:` action and scripts.
- **MIDI mapping as data:** one map says what each CC does (`midi.cc[74] = "cutoff"`): any of the names above, or an action or MIDI button (`"action:program_up"`). Up to 32 MIDI thru routes. MIDI learn from the menu works on any value the menus edit, including voice and operator parameters, and is kept on the SD card: a learn mode maps one knob after another, each mapping can be listed and forgotten, endless encoders are recognised, and knobs can pick up the value instead of jumping.
- **Game controllers:** a USB game pad (wired Xbox 360 and One, PS3, PS4, the Switch Pro, generic HID pads; up to four) works the menus as soon as it is plugged in. Its buttons can be bound to actions, notes or CCs, and its sticks and triggers are modulation sources. See [Configuring](docs/configuring.md#game-controllers).
- **Controls:** several rotary encoders, GPIO buttons and MIDI buttons, each mapped to any action. Actions include menu navigation, `set:cutoff+5` or `set:tg2.volume=100` (any TG or effect setting), `perf:3`, checkpoints and script actions. A USB PC keyboard can play notes and run actions.
- **Board presets:** `board = "pirate_audio"` sets up a known board (sound, display, buttons, encoders) from a short preset file, and anything you set yourself replaces the board's, so a preset can be updated without losing your changes.
- **Displays:** HD44780 (GPIO or I2C), SSD1306 and ST7789, chosen with `display.type`; the size in characters follows from the display.
- **An HDMI screen:** a monitor or TV shows a dashboard of the synth (performance, tempo, the TGs in use, levels, the notes playing, the CPU and the devices found), the menus in full with the PC keyboard (search, undo and redo), a Lua console and the system log, all drawn in the background without holding up the sound. A splash picture at boot, colour themes, margins for a TV's overscan and blanking when idle. The layout is a script (`examples/scripts/hdmilayout.lua`) built from panels and widgets you can rearrange or replace ([Configuring](docs/configuring.md#hdmi-screen)).
- **Robustness:** a failing script falls back to the built-in handling, watchdogs stop runaway Lua code (and restart a hung Pi), and MIDI panic or System Reset restores a known good state. A reset button gives a safe mode without user scripts. Optional LEDs can show faults and MIDI activity.
- **Problems shown without a console:** a setting, performance or script that could not be used is reported on the display at boot. A Problems menu lists each one, and the log is written to `minidexed.log` on the card (also by the `save_log` action), so you don't need a serial cable to find out what went wrong.
- **Your own hardware:** scripts can read and drive GPIO pins, I2C and SPI devices (extra buttons, LEDs, sensors, displays), and add display rows of their own.
- **Network (optional):** Wi-Fi or Ethernet, with RTP-MIDI (AppleMIDI), MIDI over UDP, OSC, mDNS, FTP (for updates with `tools/deploy.py`; user and password are settings), a telnet console and syslog. `network.enabled = false` (the default) turns all of it off, and each service has its own switch.
- **OSC (Open Sound Control):** a control surface (TouchOSC, Open Stage Control) or a live-coding system can play notes, move any TG setting, voice or effect parameter by name (`/tg/1/cutoff`, `/tg/2/op3/level`, `/param/reverb/size`, in its own units or 0-1), run actions, set the tempo and read values back. Notes and controllers arrive as MIDI, so MIDI learn, the CC map and scripts see them too, and a script can give a surface's own addresses a meaning.
- **A patch editor** in the browser, for whole performances, on the same sound engine as the Pi ([below](#the-patch-editor); [try it live](https://johnhw.github.io/patch_editor/index.html)).
- **Changing settings while running**, from the serial or telnet console, a script, MIDI learn or an action. Settings that need a restart say so.
- See [Quick start](docs/quickstart.md), [Configuring](docs/configuring.md), [Using Lua](docs/using_lua.md), [Live coding](docs/live_coding.md) and the [Lua API](docs/lua_api.md).

## The HDMI screen

![The dashboard on the HDMI screen: audio, MIDI and OSC activity, the configuration, the TGs playing, the menus, a Lua console, the notes on an 88-key strip and the system log](docs/images/dashboard.png)

With a monitor or TV on HDMI, the dashboard comes up at boot (above: a Pi 4 playing the Soundplantage performance *Piano + Pad*). The panels show the audio and MIDI coming in and going out, the configuration, the CPU and the devices found, the TGs and what they play, and the menus, worked from a USB PC keyboard (F1 for help). The Lua console runs code typed at it, and the system log can be paged back. The layout is a Lua script, [`examples/scripts/hdmilayout.lua`](examples/scripts/hdmilayout.lua), built from panels and widgets you can rearrange; see [Configuring](docs/configuring.md#hdmi-screen).

## The patch editor

![The patch editor: TG 1 of a performance, with its voice, operators and envelopes](docs/images/patch_editor.png)

A browser-based editor for whole performances, not just single voices. It runs the same sound engine as the Pi, compiled to WebAssembly, so what you hear while editing is what the Pi plays. Every engine and every effect is included.

- Each TG has its own tab: the voice, its six operators (including the new waves and TX81Z features), envelopes you drag, and the TG's settings (output, filter, keys, controllers, response curves). The Performance tab holds the effects.
- Play from the PC keyboard (two octaves, laid out as in a tracker), a MIDI keyboard (Web MIDI), or a MIDI file, by MIDI channel as the Pi plays them.
- Undo and redo of every change.
- Values can be dragged, or typed as numbers or simple sums.
- Unison: fill every TG with copies of one, detuned.
- Themes: DOS (the default), Plain (light or dark), Synth, Soft, DX7 (an 80s synth panel), Console (a 1970s minicomputer front panel), Amber (a monochrome amber text screen) and Bevel (DOS's light and shadow made modern: floating panels, deep keys, milled sliders). Layouts: Standard, Wide, and Phone for a small touch screen.
- It reads and writes performances and single TGs as JSON, which the Pi loads like its own performance files, and DX7 voice and bank SysEx (`.syx`).
- **Pi over MIDI** sends the performance to the Pi over MIDI (USB or a MIDI interface), where it plays at once and can be saved on the card as a new performance. It also gets the Pi's performance back, and sends the Pi scripts.

**Try it now: [the patch editor, live](https://johnhw.github.io/patch_editor/index.html)** (no install; a performance can go to a Pi from it over Web MIDI).

It is a static web page in [`patch_editor/site`](patch_editor/site). A performance goes to the Pi when you send it over MIDI, or as a file over FTP or on the card. Each release has it as `MiniDexed-VERSION-editor.zip` (and in the files zip). To open it, run `python3 patch_editor/serve.py`, which serves it on this computer and opens the browser; any web server serving `patch_editor/site` works too. Its [help](docs/patch_editor.md) is also its Help tab. The file format is in [docs/editor_format.md](docs/editor_format.md).

## What's new in this version

**Since lua-1.5**

- **Sound:**
  - **Two more filters for each TG:** a state-variable filter and a ladder, both with drive.
  - **Morph waves** in the spirit of the CZ-101's: `czsaw`, `czsquare`, `czpulse` and `czdouble`, with `waves.define_morph` for your own.
  - **Algorithms of your own** (33-128): any arrangement, including feedback loops through several operators.
  - **The DX7II's and TX802's voice features:** key curves, the pitch EG's range and velocity switch, and random pitch.
  - **An operator's level as a modulation target** (`op1.gain` to `op6.gain`), and LFOs that start again at each note.

  All of these are described [above](#whats-new-since-minidexed). A voice that uses none of them sounds as it did, bit for bit, and costs the same (`tests/hw/synthbench.lua` on a Pi 4: within about 1%).
- **The plate reverb sounds different:** it is modulated now, as it was always meant to be. Its LFOs never moved, so its tail stood still. Performances that use it (the default reverb) have a livelier tail.
- **Recording:** the output recorded to memory as it plays, and saved as a WAV file (32-bit float, or 16-bit) to the card or a USB drive (FAT32 or exFAT, mounted when plugged in; a light on the HDMI screen). Once (start and stop) or loop (always recording: a save keeps the last minutes). The sound waits while the file is written, about 2 s a minute on a card with large clusters ([Recording](docs/configuring.md#recording)).
  - Beside each WAV: a MIDI file of what came in and what each TG played, timed to fit it, and the performance as it was when the recording started.
  - `record.source = "dry"` records the TGs before the effects.
- **A MIDI file player:** plays a `.mid` file (a recording's, or a DAW's) as if it came in, through the sound as it is now or the recording's own, and can record it again as it plays ([Using Lua](docs/using_lua.md#playing-a-midi-file)).
- **Quicker displays:** an HD44780 is written about 4 times quicker, and an SSD1306 is sent only what changed, so MIDI waits less for the display (checked against simulated displays, not yet on real ones).
- **The release image is 7.5 GB** with 32 KB clusters, for room and speed for recordings; it fits any card sold as 8 GB.
- **Game controllers:** up to four USB game pads work the menus, and can play notes, send CCs and run actions. The HDMI dashboard shows when a USB MIDI device, a PC keyboard or a game pad is plugged in.
- **Examples:** `dx7eg.lua` works out the DX7's envelopes in Lua with the engine's own arithmetic and moves each operator along them, so an envelope can have more stages, loop or follow MIDI. `lfos.lua` runs five LFOs at once on one TG.
- **The dashboard's colours are a setting** (`screen.theme`: plain, midnight, neon or ember).
- **The menus are a table** (`layout.Menus`) that `SD:/lua/startup.lua` can reorder, rename and add to ([Using Lua](docs/using_lua.md#a-menu-item)).
- **The patch editor** has a Phone layout for a small touch screen, and Unison no longer asks first (Undo puts it back). It now keeps the key curves, random pitch and pitch EG settings, and a performance's TGs past its eight, which it used to lose without a word.
- **mDNS:** a unit whose name another host already has takes an animal's name of its own, chosen from its serial number (`MiniDexed-Rabbit.local`), and keeps it.
- **`tools/deploy.py try`** boots a new kernel once on trial (the firmware's tryboot), and installs it only if it comes up; a kernel that hangs is reset and the old one boots.
- **Reliability:** a fifth bug hunt, and a review of the whole code. Among the faults fixed:
  - a USB MIDI keyboard whose endpoint stalled once stayed silent until a reboot (Pi 4), and only the first USB PC keyboard was used;
  - a script that looped in a card module at boot, or in a pattern match, held up the Pi: the Lua watchdog now runs from the start of the boot, and a boot that keeps failing comes up in safe mode;
  - RTP-MIDI ignored its recovery journal, so a lost packet could leave notes hanging; MIDI panic now also stops the demo, and is applied in order after the notes before it;
  - a stream of controller messages could lock the menus;
  - an upload cut short by a reset or a power cut could leave a file half-renamed; open files can no longer be removed or overwritten;
  - any telnet connection took the console over, and some telnet sequences swallowed all input;
  - a network service whose port another had already taken was started anyway;
  - undoing a performance load, then saving, overwrote the other performance; a save dropped the TGs past this Pi's count and the settings of scripts not loaded; and an aborted or failed save of a loop recording lost the take;
  - moving the volume or expression pedal undid a modulation of the other, a voice struck again on the MkI and OPL engines clicked, and an operator's gain could leave a note sounding for ever;
  - an encoder that missed a step stayed half a click out from then on;
  - a late or repeated RTP-MIDI packet could leave a note hanging;
  - HDMI at 4K60 could halt the Pi, some SSD1306 sizes the settings allowed did not work, and a stuck I2C device held up every bus.

- **If you are upgrading:**
  - FTP's `QUIT` and `BYE` no longer reboot the Pi, so any FTP client can be used. `SITE REBOOT` reboots it.
  - A MIDI System Reset puts the tuning back to the settings'.
  - A setting a script changes with `config.set` goes back when the script is unloaded. At hook points that only tell of something, returning `true` no longer stops the later handlers.
  - Your own copy of `menu/layout.lua` on the card has to be made again. Scripts that call `native` directly may need new names: a function that both read and set is now two, `..._get` and `..._set`.

**Since lua-1.4.1**

- **The HDMI screen** (above): plug in a monitor or TV and it shows the dashboard at boot: the performance and tempo, a table of the TGs (idle ones greyed), the output levels, the notes playing on an 88-key strip, the CPU's load and temperature, and whether the encoders, the LCD and the DAC have been found. The menus appear as an outline worked from the PC keyboard, with search, typed values and undo; F1 shows the keys. A Lua console and the system log (paged with Shift+Page Up/Down) share the screen. `screen.dashboard` chooses the layout script, `screen.blank_after_ms` blanks it when idle, and `screen.enabled = false` turns it off at no cost.
- **Sound to HDMI as well:** with the screen on, the sound goes to the monitor's speakers as well as to the DAC or headphone jack (`sound.also_hdmi`), resampled to follow HDMI's own clock.
- **TG presets** (`engine.preset`): one name sets the number of TGs, the sample rate and the chunk size (and, for some, the notes per TG): `"TG16 48kHz"`, `"TG32 96kHz"`, `"TG64 48kHz"` and so on, with the aliases `default`, `super-safe` and `risky`. Anything set in the file itself wins ([Configuring](docs/configuring.md#tg-presets)).
- **Up to 64 TGs, experimentally, on a Pi 4**, and a Pi 4 or 5 now starts with 32. The engine is faster again: the TGs are shared out among the cores, a note's blocks are worked on together, and the compressors run four TGs at once.
- **A welcome message** on the LCD (`display.welcome`) until the first input.
- **The chorus** takes stereo in, with a delay line for each channel.
- **Scripts** can read the build (`require "buildinfo"`), tell when someone is at the controls (the `ui.input` hook) and check the devices found (`require "hardware"`).

**Since lua-1.4**

- **More notes:** the synth engine plays about a fifth more notes in the same time on a Pi 4 (24 voices from the Soundplantage performances: 2.2 µs a note for each 64 samples, 2.7 µs before), with the same output, bit for bit. Each note's feedback operator is a long chain of dependent steps, so four notes' are now worked on together, and the notes are summed as integers.
- **Reliability:** a third bug hunt, of the card, the hardware inputs, and the engine under hostile settings. Among the faults fixed:
  - an effects route into a bus nothing else used (delay to reverb, with the reverb off) stopped the kernel;
  - an SPI clock under 4 kHz (allowed by the settings) or a long SPI transfer stopped the Pi at every boot;
  - a data file of LuaJIT bytecode (a performance, a checkpoint, the settings) could crash it; a start-up performance whose load failed left every TG silent;
  - unplugging a USB MIDI keyboard with keys or the sustain pedal down left the notes sounding, and a USB device that stopped taking messages held up the main loop for seconds;
  - a chunk size that was not a whole number of 64-frame blocks played out of tune and clicked (it is now rounded, with a warning);
  - mono with fewer voices than keys held kept the first note, and a key transposed below note 0 played a thump;
  - an empty (0-byte) settings file, as a write cut short leaves, replaced the last good copy kept for just that case;
  - the reset button or MIDI LED set on an I2S DAC's pin silenced it;
  - an LFO's start state was left as memory had it, so a voice could sound slightly different from boot to boot.
- **More reliability:** a fourth hunt, of the Lua runtime, the scheduler and tempo, and the curves:
  - a script that set the global `debug` (as a flag: `debug = true`) halted the Pi, at every boot if the script was on the card, and stopped MIDI and the timed tasks;
  - a note played to several TGs, then a fast run of controller messages (a mod wheel), could leave its note off out of the TG's queue: the note hung;
  - after about 95 hours on a Pi 4 the microsecond clock jumped back to 0, and timed tasks (note offs a script scheduled too) stopped for as long again;
  - a note off a script timed with `tempo.after` never came while a DAW looped back before it;
  - a long curve (hours) ran slow and, after about 9 hours, stopped;
  - a timed task at a time of NaN held back every task after it;
  - a script on the card that could not be read was left out, not replaced by its last good copy as an empty one is.

**Since lua-1.3**

- **Compressors:** each TG's compressor now has its threshold, ratio, attack, release and pre-gain (it had only on and off), and a new compressor on the whole mix comes last in the effects, off until enabled (by default gentle: -12 dBFS at 2:1). An older performance's `compressor = true` still loads.
- **Stereo:** the whole mix's width (0 mono, 1 as it is, 2 twice as wide) and position, as an effect after the EQ. The modulation matrix can move them: an LFO on `stereo.position` pans the whole mix.
- **Phase** (a TG setting): where each note's oscillators start. `random`, the default, starts a new note's silent operators at a random phase, so a unison sounds the same from the first note. Before, its TGs started in phase and the sound changed suddenly after 20-30 notes. `sync` starts them at zero, as key sync does. A note that several TGs play now starts in all of them in the same audio chunk.
- **Pitch bend steps and portamento fixed** (upstream issues #917 and #916): with a bend step, the wheel bends in steps of that many semitones up to the bend range (it always bent an octave, and a 7-bit wheel stopped a step short). Portamento's fingered mode glides only between held keys in mono; it used to turn portamento off. CC 65 is now the portamento switch.
- **Values changed from outside are shown** (#549): a value a CC moves (the CC map, MIDI learn), such as `TG1 Cutoff 64`, is shown for a moment, as SysEx voice edits already were (`display.show_cc_edits`).
- **Envelopes in the modulation matrix** (#576): `eg1`-`eg4`, four-stage envelopes started by the notes, with DX-style rates and levels. They give the DX7II's pan EG (route one to `pan`), or a filter or effect sweep.
- **The Pi over MIDI:** the patch editor (or `tools/lua-sysex.py`) sends a performance to the Pi, where it plays at once and can be saved. It also gets the Pi's current performance back, and sends scripts. A performance can name the scripts it needs (`load_scripts`): they load and unload with it, from `lua/library/` on the card.
- **The patch editor:** copy a TG and paste it over another (Ctrl+C, Ctrl+V); the DX7, Console and Amber themes; a Wide layout (a TG's groups in two rows, the operators in one); Reset opens E.PIANO 1 in unison on every TG, with no effects, and Unison detunes across ±7 cents; each slider's tooltip starts with the name a script, the CC map or MIDI learn uses for it, and its OSC address.
- **Faster boot:** the built-in Lua modules are also kept as bytecode, the card's sectors are cached, and the settings file is read once. On a Pi 4 the start-up performance plays about 0.2 s sooner than in lua-1.3.
- **FTP:** `ls FOLDER` lists that folder (it always listed the current one). An upload replaces a file only once all of it has arrived, so a failed one leaves the file as it was.
- **Reliability:** more faults found in review and by fuzzing are fixed. Among them:
  - RTP-MIDI packets with running status, or cut short, read wrongly or past their end;
  - program changes ignored on every channel once a performance select channel was set;
  - a TG's MIDI channel changing while keys were held left them hanging;
  - a hung FTP transfer holding a session until a reboot.

  System Reset now also cancels scripts' tasks and reloads the performance's scripts. Saves are atomic: a reset or power cut during one leaves the old file.
- **A pin map** of the GPIO header ([Pinout](#pinout)): where two encoders, MIDI, an I2C or SPI display and an I2S DAC go, and which pins are left for LEDs and buttons.
- **For script writers:** the natives count slots, voices, encoders, curves and MIDI thru routes from 1, and the console's `encoder` command too. Functions that fail return nil and the reason, not false. `md_safe_mode` is gone: use `require("native").safe`. Upstream's `updater.py` and `miditest.py` are removed, and `syslogserver.py` is now in `tools/`.

**Since lua-1.2**

- **The patch editor** (above).
- **Pan is the right way round:** pan 0 is now left and 127 right, as the performance file says. All earlier versions, including upstream MiniDexed, had the sides swapped, so a performance balanced by ear comes out mirrored.
- **Effects:** a send's gain is now the square of its value, so the default send of 50 is -12 dB, not -24. The reverb's and delay's levels go up to 4 (+12 dB), and the chorus's to 2. **Existing performances sound wetter**: turn their sends down if they are too wet.
- **The CPU guard** now acts before the sound can break up, as the Pi nears its heat limit or an audio chunk nears its time, not only once the Pi has slowed.
- **JSON performances:** a `.json` file in a performance bank loads like a `.lua` one, and the Performance menu can export the current performance for the editor.
- **Reliability:** about 30 faults found in review and by fuzzing are fixed. Among them:
  - notes left hanging when the transpose, note limits or a script's MIDI handler changed while keys were down, and when a voice's own transpose changed (as the editor's slider does);
  - silence after a NaN value (from OSC or a setting);
  - hangs from an empty performance bank or a damaged `.kbm` tuning file;
  - "Save as default" overwriting another bank's first performance;
  - OSC's `/midi/raw` letting the network load scripts even with that turned off.

  Voice banks are now saved safely: a reset during a save no longer leaves a bank cut short. Changing a TG's `delay_ms` while it plays crossfades (about 10 ms) instead of clicking.

## Features carried over from MiniDexed

- [x] Uses [Synth_Dexed](https://codeberg.org/dcoredump/Synth_Dexed) with [circle-stdlib](https://github.com/smuehlst/circle-stdlib)
- [x] SD card contents can be downloaded from [GitHub Releases](../../releases)
- [x] Runs on all Raspberry Pi models (except Pico); see below for details
- [x] Produces sound on the headphone jack, HDMI display or [audio extractor](https://github.com/probonopd/MiniDexed/wiki/Hardware#hdmi-to-audio) (better), or a [dedicated DAC](https://github.com/probonopd/MiniDexed/wiki/Hardware#i2s-dac) (best)
- [x] Supports multiple voices through Program Change and Bank Change LSB/MSB MIDI messages
- [x] Loads voices from `.syx` files from SD card (e.g., using `getsysex.sh` or from [Dexed_cart_1.0.zip](http://hsjp.eu/downloads/Dexed/Dexed_cart_1.0.zip))
- [x] Menu structure on optional [HD44780 display](https://www.berrybase.de/sensoren-module/displays/alphanumerische-displays/alphanumerisches-lcd-16x2-gr-252-n/gelb) and rotary encoder
- [x] Runs up to 8 Dexed instances simultaneously (like in a TX816) and mixes their output together; up to 32 on a Pi 4 or 5, and 64 experimentally on a Pi 4
- [x] Allows for each Dexed instance to be detuned and stereo shifted
- [x] Allows to configure multiple Dexed instances through performance files (`performance.lua`; `tools/ini2lua.py` converts the `performance.ini` files of older versions, e.g. those [converted](https://github.com/BobanSpasic/MDX_Vault) from DX1, DX5, TX816, DX7II, TX802)
- [x] Compressor effect
- [x] Reverb (plate or Dattorro), delay, chorus and EQ effects
- [x] Voices can be edited over MIDI, e.g., using the [synthmata](https://synthmata.github.io/volca-fm/) online editor (requires [additional hardware](https://github.com/probonopd/MiniDexed/wiki/Hardware#usb-midi-devices))

## System Requirements

- **This Lua version has been run on real hardware only on a Raspberry Pi 4**, which is the one to use (32 TGs by default, the HDMI screen). The Pi 3 runs in an emulator for the tests; the kernels for the other models are built but have not yet been run on one.
- Raspberry Pi 1, 2, 3, 4, or 400. Raspberry Pi Zero and Zero 2 can be used but need HDMI or a supported i2s DAC for audio out. On Raspberry Pi 1 and on Raspberry Pi Zero there will be severely limited functionality (only one tone generator instead of 8)
- Raspberry Pi 5 can be used but currently support is experimental: HDMI sound and USB Gadget mode are not available yet, and it is not clear if there are implications for cooling from running MiniDexed. *Hence, you may consider using one of the less expensive, older Raspberry Pi boards for your first build.*
- A [PCM5102A or PCM5122 based DAC](https://github.com/probonopd/MiniDexed/wiki/Hardware#i2s-dac), HDMI display or [audio extractor](https://github.com/probonopd/MiniDexed/wiki/Hardware#hdmi-to-audio) for good sound quality. If you don't have this, you can use the headphone jack on the Raspberry Pi but on anything but the Raspberry 4 the sound quality will be seriously limited
- Optionally (but highly recommended), an [LCDC1602 Display](https://www.berrybase.de/en/sensors-modules/displays/alphanumeric-displays/alphanumerisches-lcd-16x2-gr-252-n/gelb) (with or without i2c "backpack" board) and a [KY-040 rotary encoder](https://www.berrybase.de/en/components/passive-components/potentiometer/rotary-encoder/drehregler/rotary-encoder-mit-breakoutboard-ohne-gewinde-und-mutter)

## Documentation

- [Quick start](docs/quickstart.md): set up the SD card and play
- [Configuring](docs/configuring.md): the settings, controls, performances and voices
- [The patch editor](docs/patch_editor.md): editing performances in a browser
- [Using Lua](docs/using_lua.md): scripts for note filters, menus, actions and more
- [Live coding](docs/live_coding.md): changing scripts while you play
- [Lua API at a glance](docs/lua_api.md): the functions scripts use
- [Development notes](notes/): how this version is built, tested and released

## Usage

- In the case of Raspberry Pi 4, Update the firmware and bootloader to the latest version (not doing this may cause USB reliability issues)
- Download `MiniDexed-VERSION-image.zip` from [GitHub Releases](../../releases), unzip it, and write the `.img` file to an SD/microSD card with Raspberry Pi Imager ("Use custom") or balenaEtcher. That card is complete. (The `-files.zip` holds the same card's files, for updating a card without erasing it or for tinkering, and the `-editor.zip` the patch editor; see the [Quick start](docs/quickstart.md).)
- Put SD/microSD card into Raspberry Pi 1, 2, 3 or 4, or 400 (Zero and Zero 2 can be used but need HDMI or a supported i2c DAC for audio out)
- Attach a PCM5102A or PCM5122 based DAC (best audio quality): the release's card selects I2S sound output (`sound.device = "i2s"` in `minidexed.lua`)
- Alternatively, attach headphones to the headphone jack using `sound.device = "pwm"` in `minidexed.lua` (poor audio quality except on a Pi 4)
- Alternatively, attach a HDMI display with sound and select HDMI sound output using `sound.device = "hdmi"` in `minidexed.lua` (this may introduce slight latency). With a DAC or the headphone jack, the sound goes to an HDMI monitor as well, by default
- Optionally, plug in an HDMI monitor or TV: it shows the dashboard, the menus (worked from a USB PC keyboard), a Lua console and the log
- Attach a MIDI keyboard via USB (alternatively you can build a circuit that allows you to attach a "traditional" MIDI keyboard using a DIN connector, or use a DIN-MIDI-to-USB adapter)
- The release's card expects the hardware of the [Pinout](#pinout) below: an LCDC1602 on an i2c "backpack" board at address 0x27 (change `hd44780.i2c_address` in `minidexed.lua` to the one your backpack is set to) and two rotary encoders. For an LCD wired to the GPIO pins set `hd44780.i2c_address = nil`; for another display, change `display.type`
- Boot
- Start playing
- If the system seems to become unresponsive after a few seconds, remove `usbspeed=full` from `cmdline.txt` and repeat ([details](https://github.com/probonopd/MiniDexed/issues/39))
- Optionally, put voices in `.syx` files onto the SD card (e.g., using `getsysex.sh`)
- See the [Quick start](docs/quickstart.md) for the menus
- For voice programming, use the [patch editor](docs/patch_editor.md) in this repository, or any DX series editor (using MIDI sysex), including Dexed
- For library management, use the dedicated [MiniDexedLibrarian](https://github.com/BobanSpasic/MiniDexedLibrarian) software

## Pinout

All devices on Raspberry Pi GPIOs are **optional**. This map shows one full setup: an I2S DAC, serial MIDI in and out, two rotary encoders, and a display on I2C or SPI. The encoders' pins are clear of every display's, so the same wiring takes any of them. The pins marked free are for LEDs and buttons.

![The GPIO header: a DAC on I2S, MIDI on the UART, two encoders, I2C, SPI, and the free pins](docs/images/gpio-pinmap.svg)
<!-- docs/images/gpio-pinmap.svg is drawn by tools/gpio-pinmap.py, from the pins of hwconfig/luaminidexed.lua -->

The settings for this wiring are the board preset [`hwconfig/luaminidexed.lua`](hwconfig/luaminidexed.lua) (`boards/luaminidexed.lua` on the card, where `board = "luaminidexed"` sets them): a DAC on I2S, the I2C LCD, and the two encoders, the menus' on GPIO 5, 6 and 13 and the volume's on 12, 16 and 26. The release's card has them already, each in its place in `minidexed.lua`. Without them (a card of your own), the menu encoder's default pins are GPIO 10, 9 and 11, as upstream MiniDexed has them. Those are SPI's pins, so they can stay there only without an SPI display.

The other displays, and the free pins, for example:

```lua
-- display.type = "ssd1306"                                    -- an OLED on I2C
-- display.type = "st7789"; st7789.data = 9; st7789.reset = 25 -- on SPI 0
fault_led.pin = 23
midi_led.pin = 24
controls.buttons = { { pin = 27, click = "panic" } }
```

An I2C backpack made for 5 V pulls SDA and SCL up to 5 V. Power it from 3.3 V, or remove its pull-ups, so the Pi's pins only ever see 3.3 V. [Configuring](docs/configuring.md) has every pin setting, the actions, and the board presets for ready-made boards. The original MiniDexed [wiki](https://github.com/probonopd/MiniDexed/wiki) has more wiring details.

## Downloading

Compiled versions are available on [GitHub Releases](../../releases). Write the image to an SD card and it is ready to play; see the [Quick start](docs/quickstart.md).

## Building and testing

See [notes/build.md](notes/build.md) to build it, [tests/README.md](tests/README.md) for the tests in QEMU and on the host, and [notes/testing.md](notes/testing.md) for the tests on a real Pi.

## Acknowledgements

This project stands on the shoulders of giants: [MiniDexed](https://github.com/probonopd/MiniDexed) by [probonopd](https://github.com/probonopd) and its contributors, and the projects it builds on. Special thanks to:

- [raphlinus](https://github.com/raphlinus) for the [MSFA](https://github.com/google/music-synthesizer-for-android) sound engine
- [asb2m10](https://github.com/asb2m10/dexed) for the [Dexed](https://github.com/asb2m10/dexed) software
- [dcoredump](https://github.com/dcoredump) for [Synth Dexed](https://codeberg.org/dcoredump/Synth_Dexed), a port of Dexed for embedded systems
- [rsta2](https://github.com/rsta2) for [Circle](https://github.com/rsta2/circle), the library to run code on bare metal Raspberry Pi (without a Linux kernel or operating system) and for the bulk of the MiniDexed code
- [smuehlst](https://github.com/smuehlst) for [circle-stdlib](https://github.com/smuehlst/circle-stdlib), a version with Standard C and C++ library support
- [Banana71](https://github.com/Banana71) for the sound design of the [Soundplantage](https://github.com/Banana71/Soundplantage) performances shipped with MiniDexed
- [BobanSpasic](https://github.com/BobanSpasic) for the [MiniDexedLibrarian](https://github.com/BobanSpasic/MiniDexedLibrarian) software, [MiniDexed performance converter](https://github.com/BobanSpasic/MDX_PerfConv) and [collection of performances for MiniDexed](https://github.com/BobanSpasic/MDX_Vault)
- [diyelectromusic](https://github.com/diyelectromusic/) for many [contributions](https://github.com/probonopd/MiniDexed/commits?author=diyelectromusic)
- [dwhinham/mt32-pi](https://github.com/dwhinham/mt32-pi) for creating networking support for Circle
- [omersiar](https://github.com/omersiar) for porting networking support to MiniDexed
- [soyersoyer](https://github.com/soyersoyer) for sound and other improvements, and for debugging
