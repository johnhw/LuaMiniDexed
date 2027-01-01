# MiniDexed's Lua modules

Everything MiniDexed does that is not audio or a driver is here, built into
the kernel ([`embed.py`](embed.py)). A file's path is its module's name:
[`menu/layout.lua`](menu/layout.lua) is `require "menu.layout"`. Each file begins with a summary
of what it offers. This list is the map; which of them need each other, and why, is in
[`notes/architecture.md`](../../notes/architecture.md#how-the-lua-modules-hang-together).

**Where to make changes** (most need none of these files):

- **Settings:** `SD:/minidexed.lua` (the sections and every setting:
  [`configschema.lua`](configschema.lua)).
- **Your own code:** a script in `SD:/lua/scripts/`. It hooks in through
  `hooks`, `sched`, `actions` and the rest, without changing a module. See
  [`docs/using_lua.md`](../../docs/using_lua.md) and [`examples/scripts/`](../../examples/scripts/).
- **A module's constants** (upper-case names, such as `pckeyboard.Velocity`):
  the `modules` setting, e.g. `modules = { demo = { Step = 250 } }`.
- **A module itself:** copy it to `SD:/lua/`, keeping its folder, and edit
  it there. The copy replaces the built-in module.
- **The menus' items, their order and names:** a table, `Menus` in
  [`menu/layout.lua`](menu/layout.lua), to change from `SD:/lua/startup.lua`.

What a TG sounds like, and everything that is the DX7's (its voices, waves, algorithms,
SysEx and voice menus), is the synth core's: [`src/cores/dexed/lua/`](../cores/dexed/lua/), listed in
[`src/cores/dexed/README.md`](../cores/dexed/README.md). The modules here reach it only through `require "cores"`
([`src/cores/README.md`](../cores/README.md)).

Marks: **S** means scripts use it directly; **G** means generated (do not
edit).

## Running the system

| Module | What it does |
|---|---|
| [`main`](main.lua) | The main program: the boot steps, and what each main-loop pass runs |
| [`config`](config.lua) | Reads and checks the settings (`SD:/minidexed.lua`) |
| [`configpins`](configpins.lua) | The settings' GPIO pins: who has each, and what is left out for it |
| [`configschema`](configschema.lua) | The settings as data: sections, kinds, defaults, ranges, comments |
| [`bootmodes`](bootmodes.lua) | The boot's modes (`boot.mode`) as data: what each has, and the settings it holds |
| [`sdram`](sdram.lua) **S** | The card's files read into RAM, and synced to it (`boot.sdram`) |
| [`kinds`](kinds.lua) | The kinds of value the settings and the performance files share, checked once |
| [`datafile`](datafile.lua) | Runs a Lua data file (settings, performances) in a sandbox |
| [`scripts`](scripts.lua) | User scripts: loaded from the card at boot, and while running |
| [`upload`](upload.lua) | What comes and goes over SysEx: scripts and performances sent, the performance and what the synth has read, values asked for |
| [`live`](live.lua) | Live coding: a script sent over FTP runs at once |
| [`hooks`](hooks.lua) **S** | Named hook points, each with an ordered list of handlers |
| [`inputnames`](inputnames.lua) | The MIDI inputs by names people know, for the menus |
| [`events`](events.lua) | Takes the input events from C++ and passes them on (MIDI, keys) |
| [`fault`](fault.lua) | Errors in the built-in code, logged, never fatal |
| [`features`](features.lua) | The optional parts, each only in a kernel built with it: started, asked for their console commands, told of a reboot |
| [`filelist`](filelist.lua) | The files of a kind in a folder of the card, for a synth core |
| [`collector`](collector.lua) | Lua's garbage collected a little in each pass of the main loop, so that no note waits for a whole cycle |
| [`cpuguard`](cpuguard.lua) | Gives up voices before the audio would break up |
| [`blackbox`](blackbox.lua) **S** | What went wrong lately, what came before a crash (to the card), and late sound said |
| [`checkpoint`](checkpoint.lua) | The whole configuration as data, to keep and restore |
| [`console`](console.lua) | A command console on the debug UART |
| [`commands`](commands.lua) | Its commands |
| [`logging`](logging.lua) | The log level |
| [`trace`](trace.lua) | Trace lines for the equivalence tests |
| [`demo`](demo.lua) | The demo mode: a scale until the first note arrives |
| [`native`](native.lua) | The C functions ([`src/lua_support/luaapi.h`](../lua_support/luaapi.h)) through FFI |
| [`lfs`](lfs.lua) | LuaFileSystem's API on the SD card |
| [`zipfile`](zipfile.lua) | A zip archive's files, listed and read where they are |
| `buildinfo` **G** | The build: its tag, commit and date ([`tools/buildinfo.py`](../../tools/buildinfo.py)) |
| [`rng`](rng.lua) | Random numbers: new at each start, or again from a seed; a script's own |
| [`util`](util.lua) | Small shared helpers: deep copy and equality, ... |

## The synthesizer

| Module | What it does |
|---|---|
| [`synth`](synth.lua) **S** | The TGs' state and settings, voice banks, bank select, program change |
| [`midi`](midi.lua) **S** | MIDI in and out: channels, the CC map, SysEx, routing notes to TGs |
| [`send`](send.lua) **S** | A MIDI or OSC message to the synth, in one line |
| [`channels`](channels.lua) | MIDI channel values (1-16, omni, off), as Lua and C++ have them |
| [`synthcore`](synthcore.lua) | One synth core, for the rest: its description made into what the host asks of any core |
| [`corevoice`](corevoice.lua), [`corestore`](corestore.lua), [`coreasked`](coreasked.lua) | Of it: the TGs' voices and banks; what a voice and a bank are; what the menus and the targets ask |
| [`cores`](cores.lua) | The synth cores in the kernel, which of them each TG plays, and their functions put together |
| [`notemod`](notemod.lua) | The rows of a voice that move each note by itself: envelopes, LFOs, routes |
| [`tone`](tone.lua) | A TG's filter and compressor: the rows and menus, for every synth core |
| [`corespec`](corespec.lua) | What a core's description may say, and what a voice is by it |
| [`describe`](describe.lua) | The description as other programs have it, in groups of rows: `remote`'s, and the patch editor's files |
| [`library`](library.lua) | The library of voices: files of any name, folders and zips, found by name and played |
| [`prepare`](prepare.lua) | What a core's voices name and that takes long (a soundfont): got ready in steps, shared by the TGs |
| [`targets`](targets.lua) | Every parameter a CC, MIDI learn, an action or a script can move, by name |
| [`performance`](performance.lua) **S** | The performances and their banks: select, load, save, delete |
| [`scriptdata`](scriptdata.lua) | What scripts keep with a performance: their settings, and what their save handlers give |
| [`jobs`](jobs.lua) | Slow work, a step a pass, in the order asked: a performance loaded or saved, a file written |
| [`files`](files.lua) | What a job wants of the card, by a task beside the main loop: the job yields until it is done |
| [`fx`](fx.lua) **S** | The effects by name: their parameters, the route |
| [`response`](response.lua) | Velocity and controller responses (128-value curves) |
| [`curves`](curves.lua) **S** | A parameter following a curve in the audio loop |
| [`modmatrix`](modmatrix.lua) **S** | The modulation matrix: LFOs, macros, controllers, notes and TGs' levels moving parameters |
| [`layers`](layers.lua) | Soft layers: the gains of a range of notes or velocities whose edges fade |
| [`expression`](expression.lua) **S** | Per-note gain and pitch |
| [`tuning`](tuning.lua) | Microtuning: Scala files, the MIDI Tuning Standard, master tune |
| [`venue`](venue.lua) | The venue EQ: the output's, for the room, kept by the unit |
| [`asleft`](asleft.lua) | The box starts as it was left: the settings changed in the menus, and the volume, kept on the card |
| [`usbsound`](usbsound.lua) | What the USB audio interface does (`sound.also_usb`), or why it is not used, in words |
| [`sched`](sched.lua) **S** | Timed tasks: arpeggios, note delays, slow LFOs |
| [`mutesolo`](mutesolo.lua) **S** | A TG muted or soloed while playing: no setting, never saved |
| [`tempo`](tempo.lua) **S** | Musical time: tempo, beats, MIDI clock, tasks timed in beats |
| [`click`](click.lua) **S** | Short beeps in the output that take no TG and that no recording has: a metronome, a signal |
| [`scales`](scales.lua) **S** | Keys and scales by name, and the note of one nearest to a note |
| [`signature`](signature.lua) | The time signatures there are, and a bar's length in beats |
| [`sequence`](sequence.lua) **S** | Notes and other events at beats, from a MIDI file or a script's, played exactly on the beat and changed as they play |
| [`learn`](learn.lua) | MIDI learn: a CC moves the parameter the menus show |
| [`controllers`](controllers.lua) | controller files: what is on a keyboard, by plain names, used by itself for that device |
| [`nrpn`](nrpn.lua) | RPNs and NRPNs: the standard ones, and `midi.nrpn`'s map |
| [`gamepad`](gamepad.lua) **S** | USB game controllers: buttons to actions, notes and CCs; the sticks as modulation |
| [`actions`](actions.lua) **S** | Named actions that controls and scripts run, and scripts add |

## Files and data

| Module | What it does |
|---|---|
| [`perffile`](perffile.lua) | Performance files and performance banks (the Pi's format) |
| [`ownfile`](ownfile.lua) | The files MiniDexed writes and people edit too (MIDI learn's, the venue EQ's, what was left): one with a mistake is put aside, not written over; written in steps, or at once |
| [`ownvoices`](ownvoices.lua) | The user's own voices of every synth but the DX7: a bank of them each, `SD:/voices/NAME.lua` |
| [`kept`](kept.lua) | What a file has that is not understood here, kept for a save to put back |
| [`tgpresets`](tgpresets.lua) | The TG presets (`engine.preset`): the TGs, the rate and the chunk size by one name |
| [`remote`](remote.lua) | The synth asked over MIDI: what it has, its values by name, set and watched |
| [`wavhead`](wavhead.lua) | What a WAV file says of itself (its rate, its key, its loop), for the synths that play them |
| [`perfjson`](perfjson.lua) | Performances and TGs as JSON (the patch editor's exchange format) |
| [`json`](json.lua) | JSON text from Lua values and back |
| [`record`](record.lua) **S** | Recording the output to memory, and saving it as a WAV |
| [`held`](held.lua) | The notes and pedals a stream of MIDI leaves held, to be let go |
| [`recmidi`](recmidi.lua) | The MIDI file beside a recording |
| [`recnumber`](recnumber.lua) | The highest number of any session's recordings, looked for in the background |
| [`rectake`](rectake.lua) | Recordings written while they are played (`record.save = "background"`): the files one after another, how each ended, what a power cut left |
| [`smfplay`](smfplay.lua) **S** | Plays a MIDI file in, as if it came in |
| [`storage`](storage.lua) | USB drives: mounted as they are plugged in |
| [`stick`](stick.lua) | a USB drive with sounds on it: its banks, voices, controller files and scripts, there at once, and copied by Install |
| [`fxparams`](fxparams.lua) **G** | The effects' parameter tables, from the C++ ([`tools/generate.lua`](../../tools/generate.lua)) |

## The interface

| Module | What it does |
|---|---|
| [`ui`](ui.lua) | Buttons and rotary encoders, bound to actions by the settings |
| [`buttons`](buttons.lua) | The button state machine: click, double click, long press, hold |
| [`menu`](menu.lua) **S** | The menus' engine |
| [`menu/layout`](menu/layout.lua) | The menus' data: items, order, names, how values show (replace it on the card) |
| [`menu/notes`](menu/notes.lua) | The menus' note limits, shift and filter |
| [`menu/text`](menu/text.lua) | The menus' text entry |
| [`menu/library`](menu/library.lua) | The library in a TG's menus: its folders, its voices heard as they are stepped to, Find, Keep |
| [`menu/screen`](menu/screen.lua) | The menus' Screen: the HDMI screen's dashboard, theme, blanking and margins |
| [`menu/learn`](menu/learn.lua) | MIDI learn in the menus: Learn CC, Learn Mode, Learnt CCs, Forget CCs, Save as File, and what the display says of it |
| [`menu/items`](menu/items.lua) | The items that scripts make (`menu.value_item`, `settings`, `add` ...), and Undo, Panic, Lock, Scripts |
| [`menu/sounds`](menu/sounds.lua) | The voices, banks and performances in the menus: turned, chosen by name, stored, saved, deleted, random |
| [`menu/box`](menu/box.lua) | The MIDI devices, thru, tuning, response, mute and solo, the problems, the SD card in the menus |
| [`menu/values`](menu/values.lua) | The values behind the items: for a view that shows a whole list, set from outside, and chosen by name |
| [`menu/undo`](menu/undo.lua) | Undo and redo of what the menus change |
| [`menu/find`](menu/find.lua) | A search of all the menus, and of the settings of the file (Ctrl+F on the HDMI screen) |
| [`menu/take`](menu/take.lua) | The menus' Take TGs: TGs of another performance into TGs here |
| [`menu/stick`](menu/stick.lua) | The menus' USB Drive: Install, and whether its scripts may run |
| [`menu/unison`](menu/unison.lua) | The menus' unison: a TG and the next ones play its voice, detuned and spread |
| [`menu/programs`](menu/programs.lua) | The program changes that come in over MIDI for the TGs: a step to undo, and said on the display |
| [`menu/welcome`](menu/welcome.lua) | What shows as the power comes on: the welcome, the network's address, the boot's problems |
| [`display`](display.lua) **S** | Which display there is, and what it shows |
| [`shortly`](shortly.lua) | A reason in the few words that a small display has room for |
| [`pckeyboard`](pckeyboard.lua) | Notes from a USB PC keyboard |
| [`keycodes`](keycodes.lua) | A PC keyboard's key codes, by name |
| [`inslist`](inslist.lua) | An instrument list (.ins) of the banks and performances, for a DAW |
| [`help`](help.lua) | The PC keyboard's keys, shown over the HDMI screen |

## The HDMI screen

| Module | What it does |
|---|---|
| [`screen`](screen.lua) **S** | The text screen: panes, colours, the log |
| [`panels`](panels.lua) **S** | Layouts of framed panels, and their themes |
| [`panels/widgets`](panels/widgets.lua) | The panels' widgets: labels, meters, tables, large text, indicators, keys, and a script's own |
| [`panels/checks`](panels/checks.lua) | The options of panels, widgets and themes, checked |
| [`screenfont`](screenfont.lua) **S** | Load a cell font and render text as a picture for HDMI |
| [`ansifonts`](ansifonts.lua) | The original stage alphabet and its six styles |
| [`themes`](themes.lua) | The panels' colour themes |
| [`menuview`](menuview.lua), [`menukeys`](menukeys.lua) | The menus as an outline on the screen, and the PC keyboard's keys on them |
| [`screenui`](screenui.lua) | Which dashboard is shown, blanking, paging the log |
| [`screenconsole`](screenconsole.lua), [`lineedit`](lineedit.lua) | The Lua consoles on the screen, and their line editor |
| [`consoleview`](consoleview.lua) | The Lua console over the whole screen (F11) |
| [`complete`](complete.lua) | What Tab completes in the consoles |
| [`cp437`](cp437.lua) **G** | The characters of code page 437 |

## Hardware and network

| Module | What it does |
|---|---|
| [`card`](card.lua) **S** | The SD card's lock (`boot.mode`): whether it is read-only, and the reboot that opens it |
| [`pinguard`](pinguard.lua) | Bad wiring kept from doing harm, always: shorted pins, a stuck I2C bus, the supply's voltage |
| [`pinsafe`](pinsafe.lua) | Wiring faults found for the Pi's owner, with what to do (with the demo): when each part runs, and where it is said |
| [`pinsafe/early`](pinsafe/early.lua) | That survey as the Pi is powered on, before a device has its pins (`config.load` runs it) |
| [`pinsafe/survey`](pinsafe/survey.lua) | What is on each GPIO, found by pulling it up and down |
| [`pinsafe/watch`](pinsafe/watch.lua) | What moves on the header as the knobs are tried |
| [`pinsafe/advice`](pinsafe/advice.lua) | What that says of the wiring the settings expect, and what to do |
| [`pinsafe/guide`](pinsafe/guide.lua) | The walkthrough (`debug.walkthrough`): what comes in, what is shown, what is kept |
| [`pinsafe/steps`](pinsafe/steps.lua) | What it tries, and how it adapts: a knob, a button, MIDI, an LED, the display, the sound |
| [`pinsafe/walk`](pinsafe/walk.lua) | Its course: one step after another, the times, the results |
| [`pinsafe/answers`](pinsafe/answers.lua) | Yes, try again, or off: from a key, a word, a note, a button or a knob |
| [`pinsafe/small`](pinsafe/small.lua) | What a small display says of each step, in a few words |
| [`pinsafe/blink`](pinsafe/blink.lua) | What the Pi's green LED says |
| [`pinsafe/wifi`](pinsafe/wifi.lua) | Mistakes in `wpa_supplicant.conf`, and how far the network came up |
| [`pinsafe/pi`](pinsafe/pi.lua) | Which Pi it is, its power, the monitor (its EDID) |
| [`pinsafe/report`](pinsafe/report.lua), [`pinsafe/page`](pinsafe/page.lua) | The report as text, and as a page on the HDMI screen |
| [`pinsafe/header`](pinsafe/header.lua) | The 40-pin header: which GPIO is on which pin |
| [`gpio`](gpio.lua) **S** | GPIO pins for scripts: LEDs, relays, buttons of your own |
| [`segments`](segments.lua) **S** | Auxiliary LED displays, ownership, timing and recovery ([examples](../../docs/segments.md)) |
| [`segments/wiring`](segments/wiring.lua) | RAM words and bars shared with the host panel |
| [`segments/board`](segments/board.lua) | HT16K33 layouts and glyphs |
| [`segments/device`](segments/device.lua) | The image and its transfers |
| [`segments/format`](segments/format.lua) | Values that fit the available digits |
| [`segments/view`](segments/view.lua) | Automatic views of the instrument |
| [`i2c`](i2c.lua) **S** | I2C devices for scripts: ADCs, port expanders, LED drivers |
| [`spi`](spi.lua) **S** | SPI devices for scripts: ADCs, shift registers, DACs |
| [`mdns`](mdns.lua) **S** | The unit's name and services on the local network (mDNS) |
| [`net`](net.lua) | Network bring-up, and the services as it comes and goes |
| [`hardware`](hardware.lua) **S** | Whether the controls, the display and the DAC are there; the unit's name |
| [`animals`](animals.lua), [`words`](words.lua) | The names a unit and a session are given |
| [`osc`](osc.lua) **S** | Open Sound Control over UDP |
| [`samplefiles`](samplefiles.lua) | the card's WAV files, SD:/samples/*.wav (and in folders in it), as what a synth core's voices name and as voice banks, for a core that makes its sound of one of them (the pad, the granular synth) |

## Third-party

[`3rdparty/`](3rdparty/) holds libraries kept unmodified, under their usual names
(`require "inspect"`): see [`3rdparty/README.md`](3rdparty/README.md).
