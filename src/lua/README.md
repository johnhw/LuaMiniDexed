# MiniDexed's Lua modules

Everything MiniDexed does that is not audio or a driver is here, built into
the kernel (`embed.py`). A file's path is its module's name:
`menu/layout.lua` is `require "menu.layout"`. Each file begins with a summary
of what it offers. This list is the map.

**Where to make changes** (most need none of these files):

- **Settings:** `SD:/minidexed.lua` (the sections and every setting:
  `configschema.lua`).
- **Your own code:** a script in `SD:/lua/scripts/`. It hooks in through
  `hooks`, `sched`, `actions` and the rest, without changing a module. See
  `docs/using_lua.md` and `examples/scripts/`.
- **A module's constants** (upper-case names, such as `pckeyboard.Velocity`):
  the `modules` setting, e.g. `modules = { demo = { Step = 250 } }`.
- **A module itself:** copy it to `SD:/lua/`, keeping its folder, and edit
  it there. The copy replaces the built-in module.
- **The menus' items, their order and names:** a table, `Menus` in
  `menu/layout.lua`, to change from `SD:/lua/startup.lua`.

What a TG sounds like, and everything that is the DX7's (its voices, waves, algorithms,
SysEx and voice menus), is the synth core's: `src/cores/dexed/lua/`, listed in
`src/cores/dexed/README.md`. The modules here reach it only through `require "synthcore"`
(`src/cores/README.md`).

Marks: **S** means scripts use it directly; **G** means generated (do not
edit).

## Running the system

| Module | What it does |
|---|---|
| `main` | The main program: the boot steps, and what each main-loop pass runs |
| `config` | Reads and checks the settings (`SD:/minidexed.lua`) |
| `configschema` | The settings as data: sections, kinds, defaults, ranges, comments |
| `kinds` | The kinds of value the settings and the performance files share, checked once |
| `datafile` | Runs a Lua data file (settings, performances) in a sandbox |
| `scripts` | User scripts: loaded from the card at boot and over SysEx while running |
| `live` | Live coding: a script sent over FTP runs at once |
| `hooks` **S** | Named hook points, each with an ordered list of handlers |
| `events` | Takes the input events from C++ and passes them on (MIDI, keys) |
| `fault` | Errors in the built-in code, logged, never fatal |
| `filelist` | The files of a kind in a folder of the card, for a synth core |
| `cpuguard` | Gives up voices before the audio would break up |
| `checkpoint` | The whole configuration as data, to keep and restore |
| `console` | A command console on the debug UART |
| `logging` | The log level |
| `trace` | Trace lines for the equivalence tests |
| `demo` | The demo mode: a scale until the first note arrives |
| `native` | The C functions (`src/lua_support/luaapi.h`) through FFI |
| `lfs` | LuaFileSystem's API on the SD card |
| `zipfile` | A zip archive's files, listed and read where they are |
| `buildinfo` **G** | The build: its tag, commit and date (`tools/buildinfo.py`) |
| `util` | Small shared helpers: deep copy and equality, ... |

## The synthesizer

| Module | What it does |
|---|---|
| `synth` **S** | The TGs' state and settings, voice banks, bank select, program change |
| `midi` **S** | MIDI in and out: channels, the CC map, SysEx, routing notes to TGs |
| `channels` | MIDI channel values (1-16, omni, off), as Lua and C++ have them |
| `synthcore` | The synth core, for the rest: its description (`core.lua`) made into what the host asks of any core |
| `cores` | The synth cores on the card, and a restart into another, on trial first |
| `corespec` | What a core's description may say, and what a voice is by it |
| `library` | The library of voices: files of any name, folders and zips, found by name and played |
| `prepare` | What a core's voices name and that takes long (a soundfont): got ready in steps, shared by the TGs |
| `targets` | Every parameter a CC, MIDI learn, an action or a script can move, by name |
| `performance` **S** | The performances and their banks: select, load, save, delete |
| `fx` **S** | The effects by name: their parameters, the route |
| `response` | Velocity and controller responses (128-value curves) |
| `curves` **S** | A parameter following a curve in the audio loop |
| `modmatrix` **S** | The modulation matrix: LFOs, macros, controllers, notes and TGs' levels moving parameters |
| `layers` | Soft layers: the gains of a range of notes or velocities whose edges fade |
| `expression` **S** | Per-note gain and pitch |
| `tuning` | Microtuning: Scala files, the MIDI Tuning Standard, master tune |
| `venue` | The venue EQ: the output's, for the room, kept by the unit |
| `sched` **S** | Timed tasks: arpeggios, note delays, slow LFOs |
| `tempo` **S** | Musical time: tempo, beats, MIDI clock, tasks timed in beats |
| `learn` | MIDI learn: a CC moves the parameter the menus show |
| `nrpn` | RPNs and NRPNs: the standard ones, and `midi.nrpn`'s map |
| `gamepad` **S** | USB game controllers: buttons to actions, notes and CCs; the sticks as modulation |
| `actions` **S** | Named actions that controls and scripts run, and scripts add |

## Files and data

| Module | What it does |
|---|---|
| `perffile` | Performance files and performance banks (the Pi's format) |
| `kept` | What a file has that is not understood here, kept for a save to put back |
| `tgpresets` | The TG presets (`engine.preset`): the TGs, the rate and the chunk size by one name |
| `remote` | The synth asked over MIDI: what it has, its values by name, set and watched |
| `perfjson` | Performances and TGs as JSON (the patch editor's exchange format) |
| `json` | JSON text from Lua values and back |
| `record` **S** | Recording the output to memory, and saving it as a WAV |
| `held` | The notes and pedals a stream of MIDI leaves held, to be let go |
| `recmidi` | The MIDI file beside a recording |
| `smfplay` **S** | Plays a MIDI file in, as if it came in |
| `storage` | USB drives: mounted as they are plugged in |
| `fxparams` **G** | The effects' parameter tables, from the C++ (`tools/export-schema.sh`) |

## The interface

| Module | What it does |
|---|---|
| `ui` | Buttons and rotary encoders, bound to actions by the settings |
| `buttons` | The button state machine: click, double click, long press, hold |
| `menu` **S** | The menus' engine |
| `menu/layout` | The menus' data: items, order, names, how values show (replace it on the card) |
| `menu/notes` | The menus' note limits, shift and filter |
| `menu/text` | The menus' text entry |
| `menu/library` | The library in a TG's menus: its folders, its voices heard as they are stepped to, Find, Keep |
| `menu/take` | The menus' Take TGs: TGs of another performance into TGs here |
| `menu/unison` | The menus' unison: a TG and the next ones play its voice, detuned and spread |
| `display` **S** | Which display there is, and what it shows |
| `pckeyboard` | Notes from a USB PC keyboard |
| `keycodes` | A PC keyboard's key codes, by name |
| `inslist` | An instrument list (.ins) of the banks and performances, for a DAW |
| `help` | The PC keyboard's keys, shown over the HDMI screen |

## The HDMI screen

| Module | What it does |
|---|---|
| `screen` **S** | The text screen: panes, colours, the log |
| `panels` **S** | Panels of widgets on it: layouts, meters, tables |
| `themes` | The panels' colour themes |
| `menuview`, `menukeys` | The menus as an outline on the screen, and the PC keyboard's keys on them |
| `screenui` | Which dashboard is shown, blanking, paging the log |
| `screenconsole`, `lineedit` | The Lua console on the screen, and its line editor |
| `cp437` **G** | The characters of code page 437 |

## Hardware and network

| Module | What it does |
|---|---|
| `card` **S** | The SD card's lock (`boot.mode`): whether it is read-only, and the reboot that opens it |
| `gpio` **S** | GPIO pins for scripts: LEDs, relays, buttons of your own |
| `i2c` **S** | I2C devices for scripts: ADCs, port expanders, LED drivers |
| `spi` **S** | SPI devices for scripts: ADCs, shift registers, DACs |
| `mdns` **S** | The unit's name and services on the local network (mDNS) |
| `net` | Network bring-up, and the services as it comes and goes |
| `hardware` **S** | Whether the controls, the display and the DAC are there; the unit's name |
| `animals`, `words` | The names a unit and a session are given |
| `osc` **S** | Open Sound Control over UDP |

## Third-party

`3rdparty/` holds libraries kept unmodified, under their usual names
(`require "inspect"`): see `3rdparty/README.md`.
