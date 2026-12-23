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
| `cpuguard` | Gives up voices before the audio would break up |
| `checkpoint` | The whole configuration as data, to keep and restore |
| `console` | A command console on the debug UART |
| `logging` | The log level |
| `trace` | Trace lines for the equivalence tests |
| `demo` | The demo mode: a scale until the first note arrives |
| `native` | The C functions (`src/lua_support/luaapi.h`) through FFI |
| `lfs` | LuaFileSystem's API on the SD card |
| `util` | Small shared helpers: deep copy and equality, ... |

## The synthesizer

| Module | What it does |
|---|---|
| `synth` **S** | The TGs' state and settings, voice banks, bank select, program change |
| `midi` **S** | MIDI in and out: channels, the CC map, SysEx, routing notes to TGs |
| `channels` | MIDI channel values (1-16, omni, off), as Lua and C++ have them |
| `targets` | Every parameter a CC, MIDI learn, an action or a script can move, by name |
| `performance` **S** | The performances and their banks: select, load, save, delete |
| `fx` **S** | The effects by name: their parameters, the route |
| `response` | Velocity and controller responses (128-value curves) |
| `curves` **S** | A parameter following a curve in the audio loop |
| `modmatrix` **S** | The modulation matrix: LFOs, controllers and notes moving parameters |
| `expression` **S** | Per-note gain and pitch |
| `tuning` | Microtuning: Scala files, the MIDI Tuning Standard, master tune |
| `sched` **S** | Timed tasks: arpeggios, note delays, slow LFOs |
| `tempo` **S** | Musical time: tempo, beats, MIDI clock, tasks timed in beats |
| `learn` | MIDI learn: a CC moves the parameter the menus show |
| `actions` **S** | Named actions that controls and scripts run, and scripts add |

## Files and data

| Module | What it does |
|---|---|
| `patch` **S** | DX7 voices as Lua tables, and back to the DX7's bytes |
| `voices` **S** | DX7 voice banks (`.syx`) on the card, and the voice layout |
| `voices_rom` | The built-in voice bank (ROM1A), unpacked |
| `waves` **S** | The operators' waves and their harmonic tables |
| `tx81z` | An operator's TX81Z frequency, and the DX7 frequency nearest it |
| `perffile` | Performance files and performance banks (the Pi's format) |
| `perfjson` | Performances and TGs as JSON (the patch editor's exchange format) |
| `json` | JSON text from Lua values and back |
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
| `menu/unison` | The menus' unison: a TG and the next ones play its voice, detuned and spread |
| `display` **S** | What the display shows |
| `pckeyboard` | Notes from a USB PC keyboard |

## Hardware and network

| Module | What it does |
|---|---|
| `gpio` **S** | GPIO pins for scripts: LEDs, relays, buttons of your own |
| `i2c` **S** | I2C devices for scripts: ADCs, port expanders, LED drivers |
| `spi` **S** | SPI devices for scripts: ADCs, shift registers, DACs |
| `net` | Network bring-up, and the services as it comes and goes |
| `osc` **S** | Open Sound Control over UDP |

## Third-party

`3rdparty/` holds libraries kept unmodified, under their usual names
(`require "inspect"`): see `3rdparty/README.md`.
