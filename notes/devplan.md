# MiniDexed Lua development plan

This plan is for moving all of MiniDexed's non-audio work (UI, inputs, MIDI, configuration)
from C++ to LuaJIT scripts. Audio-rate code stays in C++. The detailed design, the survey and
the reasoning behind decisions are in `notes/lua-plan.md`; build, test and per-phase results
are in `notes/build.md`. This file is the overview: where we are, what comes next, and what is
still open.

## Goals

- Small, simple, fast and configurable. The Lua scripts must be easy to read and change.
- Scripts load from the SD card at boot and from MIDI SysEx at runtime.
- Use LuaJIT's FFI to call C++, through small, generic shims.
- Avoid fixed parameters: the system can be configured at startup and at runtime.
- Work in stages. Test each stage for equivalence with the C++ it replaces, and commit with
  the code working at all times.
- Treat it as a performance instrument. A Lua failure must never crash, lock up or silence
  it. A MIDI panic always restores normality, and a full reset over MIDI brings back a known
  good state.

## Steps and status

| Step | What | Status |
|---|---|---|
| 1 | LuaJIT built into the kernel, "hello world" over serial | Done |
| 2 | One small component rewritten and tested for equivalence (config loader) | Done |
| 3 | Migration plan (`notes/lua-plan.md`) | Done |
| 4 | Migrate all remaining components (phases A–J), then remove the C++ they replace | Done (hardware checks still to do) |
| 5 | Load scripts from SD and SysEx; a registration and hook system | Done |
| 6 | Move what is left to Lua (ini files to Lua config, etc.) | Done |
| 7 | Remove the quirks of the original code | Done (see "Step 7" below) |
| 8 | Robustness: fallbacks, panic, full reset | Done (see "Step 8" below; hardware checks still to do) |
| 9 | Move back to C++ what gains from it and has nothing to configure | Done (see "Step 9" below; hardware checks still to do) |
| 10 | Core support for scripts: scheduler, events, curves, mixer | Done (see "Step 10" below; to hear on hardware) |
| 11 | The ini files to Lua files, with a porting script | Done (see "Step 11" below) |
| — | The C++ note fallback and network takeover removed; the PC keyboard reduced (user request after Step 11) | Done (see "The C++ note fallback removed" below) |

## Phases of Step 4

```
A ─┬─ B ── C ──────────────┐
   └─ D0 ─ D1 ─ D2 ─┐      │
                    E ─ F ─ G ─ H ─ I ─ J ─ cleanup
```

The phase sections below are a record. They mention the modes used while C++ and Lua ran
side by side (`LuaMIDI`, `LuaPerformance`, `LuaSynth`, `route`, `perf on`, `synth on`,
`synth verify`, `VerifyLua`): the cleanup removed them all.

### Done

- **A, infrastructure.**
  - The native API: the `LUAAPI_FUNCTIONS` X-macro in `luaapi.h`, cast to FFI pointers by
    `native.lua`.
  - The IRQ-safe event queue, the serial console, trace lines and the QEMU test harness
    (`tests/run-qemu.sh`).
  - File system shims.
- **B, performance files.**
  - `performance.lua`, which loads, saves (byte for byte), lists banks, names, creates and
    deletes performances.
  - Tested against the C++ on generated trees and the Soundplantage performances.
- **C, voice banks.**
  - `voices.lua` scans the `.syx` banks, including headerless files, subdirectories and
    MSB/LSB numbering, and unpacks voices.
  - Tested against the C++ on generated trees.
- **D0, latency.**
  - Lua's own dispatch adds about 0.1–0.3 ms in QEMU.
  - The long delays come from C++ performance load and save blocking the main loop: up to
    20 ms for a load and 45 ms for a save.
  - Decision: stay pure Lua, and make load and save stepwise in phase H.
- **D1, MIDI dispatch.**
  - `midi.lua` handles everything the C++ handler did for routed devices: channel
    messages, CCs, system CCs, performance and expression channels, TX816 and voice SysEx,
    dump requests, MIDI buttons.
  - Its synth traces match the C++ exactly under three sets of settings
    (`tests/run-midi.sh`).

### Done: D2, transport parsing

- **MIDI thru stays in C++** (user decision). It runs before a routed message goes to Lua,
  so thru never waits for the main loop.
- **Raw input goes to Lua.**
  - Serial MIDI bytes and USB PC-keyboard reports are queued as raw events.
  - `midiparse.lua` (the running-status parser) and `pckeyboard.lua` (the key map, now
    editable data) turn them into messages.
  - The messages go back through the C++ handler, for its trace and thru.
- **USB SysEx reassembly stays in C++,** because thru needs whole messages.
- **Results.**
  - `tests/run-parse.sh`: Lua parsing matches C++ exactly (821 trace lines).
  - With Lua also handling the messages, the synth and midi lines match per category.
### Done: E, inputs

- `buttons.lua` is the click, double-click and long-press state machine.
  `test buttons` compares it with `CUIButton` over 1.4 million generated steps.
- `ui.lua` (`LuaUI=1`, or `ui on` on the console) does the following:
  - polls the GPIO buttons and handles the MIDI buttons;
  - maps button events to menu events (data: `ui.ButtonEvents`);
  - handles the encoder.
- C++ hands over through a `"ui"` event device. MIDI buttons and encoder events are queued
  for Lua when it is routed, and C++ takes over again if Lua stops.
- `tests/run-ui.sh`: menu and synth traces match C++ under two sets of settings.
- QEMU reads all GPIO pins as 0, so GPIO buttons are tested only through the state machine.
  They need a check on real hardware.

### Done: F, menus

- `menu.lua` (`LuaMenu=1`, or `menu on`) is `CUIMenu` in Lua: menus as tables of items,
  parameter ranges and formatters as data, the C++ handlers, and the message timers in
  `menu.tick()`.
- C++ hands over through `MD_ROUTE_MENU` on the `"ui"` device: redraws it asks for are
  noted and done by Lua (`md_menu_pending`). The display is written through
  `display.lua` (phase G), traced as `lcd` lines.
- The synthesizer's state stays in C++ until phase H; about 20 natives read and change it.
- `tests/run-menu.sh`: about 18,000 menu events over every menu, limit, shortcut, name
  entry and performance operation give identical display, menu and synth traces, with
  both `PerformanceSelectToLoad` settings. Planted faults are found.
- Only 8 TGs are tested (QEMU is a Pi 3); 1 and 16 TGs need hardware.

### Done: G, display

- `display.lua` formats the two-line menu display (`display.write`) and draws the boot
  screen (`display.boot`, called from `CUserInterface::Initialize` through
  `CLuaAPI::CallHook` as soon as the display exists; C++ draws the old one if Lua fails).
- The one native left is generic: `md_lcd_write(bytes, n)` to the display's character
  device, escape sequences included. `md_display_write` is gone.
- The width is the `LCDColumns` setting, or `display.columns` if set at run time.
- New trace category `display`: the bytes sent to the display device.
- Tests: `test display` compares `display.format` with the C++ formatter
  (`md_test_display`) on 20,000 generated writes, 1–40 columns, with control and high
  bytes; `tests/run-menu.sh` also compares the `display` bytes (about 20,700 lines per
  run). A planted off-by-one is found (5,921 cases differ).
- The trace ring is now 256 KB, allocated when tracing is first switched on: at 32 KB the
  menu test dropped about 1,100 lines in bursts, identically on both sides, so they went
  unchecked. `run-qemu.sh` now fails a run that drops trace lines.
- **Kernel size check.** A static 256 KB ring made the kernel hang at boot with no
  message: the kernel image **and its static data (.bss)** must fit in `KERNEL_MAX_SIZE`,
  as the stacks follow them, and Circle does not check this. `src/Makefile` now does
  (`kernelcheck`, the default goal), and prints what is left.
- Left in C++ for now: `CUserInterface::DisplayWrite` for the C++ menus (fallback, removed
  in the cleanup) and the IP address screen at network start (in `net.lua` since phase I).

### Done: H1, performances

- `performance.lua` (`LuaPerformance=1`, or `perf on`, which also turns the Lua menus on)
  holds the run-time state of `CPerformanceConfig` and does what `CMiniDexed::Process`
  deferred: select and load, bank select, first performance, save, save as new, delete.
  - Each request runs as a coroutine, one step per main-loop pass after `events.drain()`:
    a 512-byte read or write, the parse, one TG applied or gathered. The console and the
    menu redraws wait meanwhile, so traces come out in C++'s order.
  - Requests from C++ (the C++ MIDI handler, `md_global_set` of the performance bank)
    are forwarded as `MD_EV_PERF` events on the `"perf"` device.
  - Off, each function asks C++ as before; menus and `midi.lua` always call this module.
  - `perf off` hands the bank and performance back to C++ (`md_perf_sync`).
- New natives: `md_bank_select`, `md_note_limits`, `md_perf_voice_load`, `md_tg_perf_get`
  (state for saving, until H3), `md_parameter_changed`, `md_display_changed`,
  `md_perf_sync`. The console's `perf` command: `on|off|load|bank|save|stats`.
- **Tests:**
  - `tests/run-menu.sh` has a third run, `menu-perf.cmd`: lcd, display, menu and synth
    lines match C++ under both settings, and so do the 395 performance files on the SD
    card afterwards (saved, saved as new and deleted by the cases). Planted faults (voice
    data in lowercase hex; first performance skipping index 0) are found.
  - `tests/run-midi.sh` has a third run, `midi-perf.cmd`: matches under all three settings.
- **Latency** (`tests/cmd/latency-perf.cmd` against `latency.cmd`, QEMU): notes during
  loads max 10.8 ms (C++ owning: 29 ms), during saves max 20.5 ms (C++: 48 ms); the main
  loop's longest gap outside Lua fell from 33 and 47 ms to about 8 ms. The longest steps
  left are a sector write (21 ms in QEMU), the parse and the serialization (11–13 ms):
  to measure on a Pi 4 before splitting them further.

### Done: H2, the TG and global state, and `LuaSynth`

- `synth.lua` wraps each native that changes TG or global state (`md_volume` ...
  `md_at_target`, `md_midi_channel`, `md_bank_select/msb/lsb`, `md_program`,
  `md_note_limits`, `md_tg_set`, `md_global_set`) under the native's own name. It always
  calls the native (same trace lines, same effect); while Lua owns the state it also keeps
  the value C++ stores (clamped, cut to a byte, ignored for an inactive TG, the pending
  bank MSB, the channel before omni), and the getters (`md_tg_get`, `md_global_get`,
  `md_midi_prev_channel`, `channel`) answer from it. `midi.lua`, `menu.lua` and
  `performance.lua` call it, never the natives.
- C++ still stores the same values, so C++ can take over at any time without a hand-back.
- `LuaSynth=1` or `synth on|off` (`main.own`): Lua takes the state over from C++, routes and
  parses every device's MIDI, runs the UI and menus and owns the performances; off hands
  it all back.
- New natives: `md_bank_valid`; `md_tg_perf` gains the pending `bank_msb`.
- **Tests:** `menu-synth.cmd` and `midi-synth.cmd`, in `run-menu.sh` and `run-midi.sh`, run
  with `synth verify on`: after every change the TG's state (33 parameters, previous
  channel, pending MSB, note limits) and the globals are compared with C++'s. Traces,
  performance files and state all match under every setting; a planted fault (pan clamped
  to 126) is reported. The test cases set globals through `synth.lua`.
- Not yet: performance saving still reads the state through `md_tg_perf_get` (identical,
  as checked); expression is not kept.

### Done: H3, voice banks and the start-up

- While Lua owns the state, `synth.lua` has the voice banks too (`voices.lua`, loaded by
  `synth.enable`) and does bank select (MSB, LSB, `md_tg_set`), program change (with
  `ExpandPCAcrossBanks` and `MIDIAutoVoiceDumpOnPC`), bank validity, names and stepping
  itself, with C++'s trace lines. C++ only stores the result (`md_tg_store_voice`) and
  loads the voice into the TG (`md_perf_voice_load`).
- With `LuaSynth=1` C++ loads neither the voice banks nor applies the start-up
  performance (it still reads it). `main.lua` does both: program 0 on each TG (and C++'s
  transpose 24), then the performance as the first request of `performance.lua`.
- **Fallback:** if `main.start()` fails, C++ loads the banks and applies the start-up
  performance itself; if `main.tick()` fails later, or on `synth off`, C++ loads the banks
  (`CMiniDexed::TakeOverStartup`, `md_cpp_load_banks`).
- **Tests:**
  - The QEMU SD card now has the voice bank test cases as `SD:/sysex/voice` (it had no
    banks: only the built-in bank 0 was ever selected).
  - `tests/run-boot.sh`: the state after a C++ start and after a LuaSynth start ("synth
    dump": every TG parameter, note limits, pending MSB, previous channel, a hash of each
    voice, the globals) for three start-up performances (default; each TG on its own bank,
    some not loaded, with voice data; no MIDI channel).
  - `menu-boot` and `midi-boot` runs: the menu and MIDI cases after a LuaSynth start.
  - With `synth verify on` and C++'s banks loaded (`synth on` at run time), each bank's
    validity and each voice loaded are also compared with the C++ voice banks.
- Found with real banks: when a menu handler changed a parameter, the C++ menus redrew
  at once, inside the change (a program step into the next bank showed the new bank with
  the old voice first). Lua's menus merged those redraws into one at the end; they now
  redraw right after each `md_tg_set` and `md_global_set`, as C++ did.
- `run-midi.sh` compares the number of deferred redraws ("menu event 3") rather than
  where they fall among MIDI-button menu events, which varies from run to run.
- Quirk kept (until Step 7): a start-up performance that is not applied leaves every voice
  transposed to 24, whatever the voice says.

### Done: I, network bring-up

- With `LuaSynth=1` C++ leaves the network to `lua/net.lua`. `net.start(cfg)` (from
  `main.start`) chooses DHCP or the static address and starts the device. `net.tick()`
  starts the services once the network is up: UDP MIDI and RTP-MIDI, FTP, the IP address
  screen, mDNS, syslog. It also withdraws and republishes the mDNS services as the link
  goes down and comes back. That is what `InitNetwork` and `UpdateNetwork` did.
- The protocols stay in C++. Each step is a `CMiniDexed::Net*` method and a native
  (`md_net_start`, `md_net_running`, `md_net_ip`, `md_net_udpmidi`, `md_net_ftp`,
  `md_net_publish`, `md_net_unpublish`, `md_net_syslog`, `md_net_ready`). `InitNetwork` and
  `UpdateNetwork` now call the same methods.
- The values the C++ code fixed are now fields of `net.lua`: the WLAN firmware path, the
  WPA configuration file, the FTP user and password, the syslog port, and the list of
  mDNS services.
- `net.tick()` waits while a performance loads. The start-up performance loads in steps
  after the network has come up, and its redraw would cover the IP address screen. C++
  applied it before.
- An mDNS service that cannot be published is logged, where C++ stopped (`LOGPANIC`).
- **Fallback:** if `main.start()` fails, C++ runs `InitNetwork`. If `main.tick()` fails
  later, C++ calls `UpdateNetwork` from Lua's state on (`md_net_ready` keeps C++'s copy);
  the services already started are not started again (`TakeOverNetwork`). Both were tested
  with a failure planted in `net.lua`.
- **Tests:** `tests/run-net.sh` starts seven network setups with C++ and with
  `LuaSynth`, and compares the `net` trace lines (written by the C++ steps whoever calls
  them) and the last screen:
  - a static address with every service, the link going down and up twice;
  - DHCP;
  - neither DHCP nor an address;
  - FTP off, with syslog on but no server;
  - no network device;
  - an unknown type;
  - network disabled.
- **Test tools:**
  - `trace=MASK` on the kernel command line traces from boot (`qemu/run.sh -a`).
  - `qemu/run.sh -n FWD` adds QEMU's USB network device.
  - `net link down|up|real` forces the link state that C++ and Lua see.
- **Not tested:** the traffic itself. Stock QEMU's USB network device does not deliver
  received frames to Circle (Circle's notes ask for a patched QEMU). So DHCP gets no
  answer, and FTP and UDP MIDI from the host did not arrive. WLAN cannot be emulated.
- C++ fixes made while splitting the code into steps:
  - `m_pFTPDaemon` was never initialized.
  - With no network device, `UpdateNetwork` dereferenced a null `m_pNetDevice`; now the
    network is simply never up.

### Done: J, boot

- `main.start` runs `main.boot`, an ordered list of named steps that a script can change:
  modules, own, synth, performance, network, console.
- With `LuaSynth=1`, C++ sets none of the start-up state. The constructor and
  `Initialize` skip the global and per-TG defaults (`ApplyGlobalDefaults`,
  `ApplyTGDefaults`) and the program change log lines.
- `synth.boot(cfg)` sets them, from `synth.defaults` (a table to change, no longer fixed
  values):
  - the master volume and the performance select channel, from the settings;
  - reverb and compressor;
  - each TG's volume, expression, program 0 and transpose;
  - the engine's controllers (`md_tg_controller`, the engine only, as `Initialize` did);
  - pan and reverb send.
- C++ is left with constructing the hardware objects (kernel), the sound device and the
  TGs, and the bookkeeping of its own copy (the performance bank, zeroed parameters).
- **Fallback:** if `main.start()` fails, C++ applies all the defaults, program 0 and the
  start-up performance (`TakeOverStartup`). Tested with a failure planted in the first
  step: the `synth` trace from boot (`trace=1`) has the same 245 lines as a C++ start; only
  the performance bank reset comes at another point.
- **Tests:** `synth dump` now includes the engine's own state, through `md_test_engine`:
  - for each TG: gain, controllers, master tune, portamento, mono, filter, compressor,
    transpose, and the mixer gain and pans;
  - for the effects: the reverb's stored coefficients and the master volume.

  `tests/run-boot.sh` compares it after a C++ start and a LuaSynth start. A planted
  controller fault is found in the case where no start-up performance is applied.

### Done: the cleanup (end of Step 4)

Lua runs everything, always. C++ keeps the hardware, the audio, the protocols and very
small fallbacks. No C++ original stays as an alternative path.

**What C++ keeps:**
- `kernel.cpp`: makes the hardware objects (GPIO, I2C, SPI, USB host or gadget), reads the
  settings through `config.lua`, makes `CMiniDexed`, runs the main loop, starts Lua and
  calls `main.tick()`.
- `CMiniDexed`: the audio engine (TGs, mixers, reverb, sound device, cores), one setter per
  engine parameter, and the network steps (`Net*`).
- The MIDI transports (USB, serial, UDP, RTP-MIDI, USB gadget) queue every message for
  Lua. MIDI thru stays in C++.
- The display devices and the rotary encoder driver, both feeding Lua.
- The FTP, mDNS, AppleMIDI and syslog protocols.
- `CConfig`: one table (`CONFIG_FIELDS` in `config.h`) of the 67 settings C++ reads, with
  their defaults; it makes the members and the getters. `config.lua` reads the file.

**What went** (about 8,400 lines of C++ in `src/`: 19,000 → 10,600, not counting `net/`):
- The C++ menus (`uimenu`), buttons (`uibuttons`, `midipin`), performance files
  (`performanceconfig`), voice banks (`sysexfileloader`, `voices.c`) and the C++ config
  loader with its comparison.
- The C++ MIDI dispatch (system CCs, SysEx, previous channel), the parameter switches and
  getters, the deferred actions in `Process()`, the start-up defaults, the network decisions.
- The reference copies in `luatest.cpp` (only `md_test_midi_gen` is left), 40-odd natives,
  and all the modes.

**The fallbacks:**
- **`config.lua` fails:** C++ reads each setting of its table straight from
  `minidexed.ini` with Circle's parser (`CConfig::LoadFallback`), so the sound device,
  display and network come up as configured.
- **Lua fails to start:** `CMiniDexed::StartFallback` applies the default effects and
  master volume, keeps INIT VOICE on every TG and puts TG 1 on omni; `TakeOverNetwork`
  brings the network (and FTP, to repair the scripts) up from C++.
- **Lua stops at run time, or its queue is full:** the routes reset and
  `CMIDIDevice::HandleFallback` plays notes, pitch bend, mod wheel, sustain, All Sound Off
  and All Notes Off on each TG's channel. MIDI thru goes on.
- **Encoder:** holding the switch for 2 minutes reboots if Lua does not take the event.
- Step 8 builds on these.

**Tests:** the equivalence tests compared C++ with Lua. Their reference outputs were frozen
in `tests/expected/` (gzipped, `tests/expected.sh`) while both still matched, and the
runners now compare Lua with those files. `FREEZE=1` accepts a deliberate change, to check
with `git diff`. Re-frozen during the cleanup, each for a known reason:
- the config hash: the five `Lua*` mode keys left the table;
- the queue counts: with the C++ dispatch gone, the overflow test drops 88 messages.

All models build within the 6 MB limit. Kernel images after the cleanup: Pi 5 3,802,336,
Pi 4 3,826,384, Pi 3 3,785,696, Pi 2 3,070,596, Pi 1 3,230,124 bytes.

Planted faults checked in QEMU: `config.lua` raising an error, `main.lua` failing at start,
and Lua stopping at run time (notes go on playing).

**Sub-stages**, each tested with the full suite and committed:
1. Freeze the expected outputs.
2. Lua owns everything: the modes go.
3. The C++ menus, buttons and MIDI pins.
4. The C++ MIDI handler, down to the minimal fallback.
5. and 6. The performances, voice banks and `CMiniDexed`'s state and switches.
7. `CConfig`: cut to what C++ reads, from `config.lua`'s table only.

### Done: Step 5, user scripts and hooks

- **`hooks.lua`:** named hook points, each an ordered list of handlers.
  - `hooks.on(point, fn, { name, order, owner })`, `hooks.off`, `hooks.run`,
    `hooks.remove_owner`, and `hooks.watch` (called when a point's list changes).
  - The first true result ends a run; for the input points it means "used up".
  - A failing handler is logged and removed (`xpcall`); the others and the built-in
    handling go on.
  - Lists are never changed in place, so a handler may add or remove hooks while a run is
    in progress.
  - A point without handlers costs one table lookup.
- **The points MiniDexed runs:**
  - MIDI in: `midi.in`, then one point per message type (`midi.note_on`, `midi.cc`, ...).
    A handler may change the bytes in place or use the message up.
  - `midi.after`, after the built-in handling.
  - `midi.out`: what Lua sends. `midi.send` is the one way out; the auto voice dump uses
    it too.
  - `ui.event`: menu events from buttons and the encoder.
  - `menu.build`: adding a handler rebuilds the menus; `menu.value_item` makes an item that
    edits a value.
  - `performance.load`, `performance.applied`, `performance.save` (extra keys).
  - `tick`.
- **`scripts.lua`:** a script is a named chunk.
  - Its hooks belong to it (`hooks.owner` while it loads).
  - Loading the same name replaces the script; `unload()` runs first and its hooks go.
  - A script that fails while loading leaves no hooks behind.
  - At boot (main.boot step `scripts`, before the start-up performance), every
    `SD:/lua/scripts/*.lua` loads in name order.
- **SysEx upload:** `F0 7D 4D 44 cmd ... F7`, with the commands BEGIN (flags, size, name),
  DATA (sequence number, data packed 7 in 8), END (FNV-1a of the source) and UNLOAD.
  - Each message is answered on its device with a status.
  - The flags store the script on the SD card or delete it.
  - Up to 64 KB per script.
  - `midi.lua` takes these messages before any hook, so a script cannot block uploads.
  - The host tool is `tools/lua-sysex.py`: a `.syx` file, hex, or sent through
    python-mido, waiting for each answer.
- **Settings:** `LuaScripts` and `LuaScriptSysEx` (both default 1) in `minidexed.ini`.
- **Console:** `script [list|load|unload|delete|reload]`, `hooks`, and `sysex FILE` (injects
  a `.syx` file from the SD card through the MIDI input).
- **Example and guide:** `examples/scripts/` (transpose with a menu item; the README).
- **Tests:**
  - `test hooks` (`tests/lua/hooks.lua`), 42 checks: the registry, script loading and
    replacing, error handling, the MIDI points through the real input, `midi.out`, the
    SysEx protocol (chunks, bad hash, Lua errors, names, sizes, disabled), and storing,
    loading from and deleting on the SD card.
  - `tests/run-scripts.sh`: uploads the example over SysEx and stores it, plays notes
    through it, sets it with its menu item, replaces it while a note is held, then unloads
    it. A second boot of the same SD image must load it by itself.
  - Re-frozen: the config test's hash (the two new keys). The other frozen outputs are
    unchanged: with no scripts loaded, nothing behaves differently.

### Done: Step 6, what was left

- **Settings in Lua:** (Step 11 replaced this with a Lua file alone.) `SD:/minidexed.lua`, if it exists, runs after `minidexed.ini` is
  read. Every setting it assigns replaces the ini's.
  - A value counts as if written in the ini (`true` is 1, an IP address is a string or
    `{ a, b, c, d }`), so it is checked and resolved the same way. Logic is allowed
    (`if platform.MultiCore then ... end`), and `ini(name)` gives the ini's text.
  - It runs in a sandbox (no `require`, `io` or natives) with an instruction limit. On an
    error the whole file is skipped and the ini stands.
  - Unknown names and values that cannot be settings are logged.
  - `tools/ini2lua.py` converts an ini, with the types from `config.lua`.
  - `test configlua` (31 checks) includes the shipped ini converted to Lua, which must give
    the same settings as the ini.
- **Why the ini stays as the base:**
  - The hardware configurations (`hwconfig/*.override`, `customize.sh`) patch it at build
    time.
  - The C++ fallback (`CConfig::LoadFallback`) reads it with Circle's parser when Lua
    fails.
  - Users and guides know it.
  - A Lua file over it gives the Lua-first path without breaking any of these.
- **Performances stay ini files** (until Step 11, which made them Lua as well). They are interchange data: shared collections
  (Soundplantage), other tools and older MiniDexed versions read them. Scripts can add
  their own keys (`performance.save` hook), so nothing needs a new format. The voice banks
  stay `.syx`, a standard format.
- **The self test** that ran in C++ at every boot (Step 1: hello world, FFI checks,
  1M-loop timing) became `test jit` (`tests/lua/jit.lua`). The boot logs only the version
  and whether the JIT compiler is on. `CLuaEngine::SelfTest` and `RunFile` went.
- **`SD:/lua/startup.lua`** runs at the start of `main.start`, before the boot steps,
  which it may change. It used to run inside the self test, before the settings and the
  synthesizer existed.
- **MIDI buttons** go straight from `midi.lua` to `ui.midi_button`. Before, they went to
  C++ (`md_ui_midi`, `UIMIDICmdHandler`) and back to Lua as a raw "ui" event.
- **Re-frozen,** each for this reason only:
  - smoke: three `event ui raw3` lines of that round trip are gone;
  - queue: the overflow test counts 512 events instead of 1,024, as no "ui" event is
    queued per CC. The 88 dropped messages are unchanged.
- **Stays as it is:** files Circle reads itself (`cmdline.txt`, `config.txt`), and
  `performance.ini`.

## Step 8: robustness

A Lua failure must never crash, hang or silence the instrument; panic must always work; a
full reset must be possible over MIDI and from a button.

**Errors** (`fault.lua`, `events.lua`, `main.lua`):
- Each part of `main.tick()` (events, performance, UI, menus, network, console) and each
  boot step runs through `fault.call`. An error is logged in full the first time; repeats
  are counted and summed up at most every 5 s (`faults` console command). Lua no longer
  stops on a built-in error.
- Each queued event is handled on its own. If its handler fails, the message goes to the
  C++ fallback (`md_midi_fallback`: notes, pitch bend, modulation, sustain, the panic
  CCs), and raw input to the C++ parser. So the note that failed still plays.
- A performance load that fails half way is logged and not retried.
- User hooks were already isolated (Step 5): a failing hook is removed.

**Panic** (`midi.lua`, `CMIDIDevice::HandleFallback`):
- All Sound Off (CC 120), Reset All Controllers (CC 121), All Notes Off (CC 123) and System
  Reset (FF: every TG silent, controllers at rest) are handled before any script hook, so a
  script that swallows messages cannot block them. Scripts then get the `midi.panic` hook,
  to drop their own held notes.
- The C++ fallback handles the same messages (CC 121 and FF are new).
- Changed output: the parse test's FF byte now resets every TG (`parse-synth` refrozen).

**Watchdog** (`CLuaEngine`, a 10 ms kernel timer):
- `LuaWatchdogTakeover` (100 ms): if one main-loop pass of Lua runs longer, nothing more
  is queued for Lua and C++ plays every message from the IRQ handler. When Lua returns, the
  note ons still queued are dropped (too late); their note offs, and all else, are handled.
- `LuaWatchdogStop` (1000 ms): the running Lua code is interrupted with an error (a count
  hook set from the IRQ). It is caught like any other error: the hook or command is dropped
  and Lua goes on. Compiled code cannot be interrupted, so user code (scripts, console
  chunks, `startup.lua`) runs in the interpreter (`scripts.Compile` turns that off).
- `LuaWatchdogReboot` (s, default 0: never): reboot if Lua is still stuck.
- The boot is watched with ten times the limits (it reads the SD card).
- `watchdog off|on` console command; `test NAME` turns it off while the test runs, and
  each console command is timed on its own (`md_watchdog_kick`), since the console runs
  every command up to the next `wait` in one pass.

**Full reset** (`CKernel::Reset`):
- The Lua state is closed and made again; it boots as at power on (settings, default
  performance). The hardware settings stay as read at boot; the network keeps running and
  the new state adopts it (`md_net_state`). The console's unread commands carry over.
- Asked by SysEx `F0 7D 4D 44 05 flags F7` (taken in C++, so it works with Lua stuck), the
  `reset [safe]` console command (`md_system_reset`), or a button: `ResetButtonPin` held
  `ResetButtonHold` ms (default 3000), read by the watchdog timer.
- Safe mode (flags 1, and the button): only the built-in Lua modules (no SD card modules),
  no `startup.lua` or scripts. (Until Step 11 also no `minidexed.lua`; since then it holds
  every setting, and is read.)
- If Lua is stuck (over 500 ms in one pass) when a reset is asked, the system reboots.

**Tests:** `tests/run-fault.sh` (injected errors in the MIDI handlers, `ui.tick`, a
performance load; panic messages past a swallowing script) and `tests/run-watchdog.sh`
(takeover, stale note on dropped, endless loop stopped, reset, safe reset by SysEx).

**Not covered:**
- Memory exhaustion: Lua has no memory cap. An allocation failure in a handler is an error
  like any other; one in the allocator outside a protected call ends in Lua's panic handler.
- The reset button and the reboot are untested on hardware (no GPIO in QEMU).

## Step 9: what went back to C++

The rule (CLAUDE.md): move back only what would be better in an interrupt handler, or for
speed or concurrency, **and** has nothing a user would configure or a developer would tweak.

**Moved: the MIDI byte-stream parser** (`src/midi/midiparser.cpp`, `CMIDIParser`, a port of
`midiparse.lua`, which is gone).
- It is the MIDI 1.0 protocol: nothing to configure.
- Serial bytes no longer go through the queue twice (raw bytes to Lua, then each parsed
  message back through C++ for thru and again to Lua). Serial thru now runs as the bytes
  are read, as USB thru does.
- There is one parser instead of two. The C++ one, used while Lua was down or busy, still
  had the old quirks; its stale state after a failed chunk (open problem 2) is gone too.
- It is reusable: UDP MIDI datagrams now go through it as well (open problem 5). A
  datagram may hold several messages or part of one; RTP-MIDI was already parsed.
- Checked against `midiparse.lua` on the host: identical messages and too-long counts
  for 300 random streams (every message type, running status, real-time bytes inside
  messages, SysEx around and over the 4104-byte limit, random chunking). `run-parse.sh`
  matches unchanged.
- `MD_EV_BYTES` input is never queued now; `MD_ROUTE_RAW` still gives Lua the PC keyboard's
  key reports (the key map is Lua's) and the UI input.

**Moved: serial MIDI input while Lua holds up the main loop.** Serial is read by the main
loop, so during a Lua stall it went silent although the watchdog had given USB MIDI to C++,
and after 0.65 s the 2 KB receive buffer overflowed. Now the watchdog timer (10 ms) also
reads serial MIDI once C++ has taken over (`CLuaEngine::SetBusyPoll`,
`CMiniDexed::PollWhileBusy`): the bytes are parsed and played by C++, up to 10 ms late.
The hook is generic: other polled inputs can be added there. The watchdog test now checks
serial bytes (split across chunks, running status) during a takeover; the IRQ read itself
needs hardware (in QEMU the UART carries the log).

**Kept in Lua, and why:**
- Note and controller dispatch (`midi.lua`): channels, the CC maps, the system CCs and the
  hooks are all configuration. Note latency is set mostly by how long a main-loop pass
  takes, not by this dispatch (decision 5); to measure on hardware (`latency`).
- Buttons (`buttons.lua`): the timings and actions are settings, the UI is not time
  critical, and the reset button is already read by the watchdog timer. The rotary encoder
  was always C++ (`CKY040`, in its IRQ).
- PC keyboard (`pckeyboard.lua`): the key map is data to edit. It does not play while Lua
  is stuck; it is a convenience input.
- Performance load and save, voice banks, menus, display layout, settings, network
  bring-up: file formats, layouts and choices that users change, none on a hot path.
  (The slow steps are open problem 1.)
- Already in C++: USB MIDI packets and SysEx joining, MIDI thru, voice SysEx checks, the
  watchdog, the reset SysEx and the panic fallback.

**Found, not changed (not Lua's):**
- Network MIDI (UDP, RTP) runs in Circle tasks that the main loop schedules, so it stops
  while Lua holds up the main loop. Reading it from an IRQ would mean changing Circle's
  network stack.

**The display stall** (found in Step 9, fixed). The display is written from the main loop,
up to 100 bytes a pass. Circle's HD44780 driver sends every character with its own address
command, about 2 ms a character on I2C by its delays and bus time, so a whole two-line
redraw holds up the main loop for some 60 ms (an estimate, to measure). The original had the
same stall but played USB notes from the USB IRQ, so only serial MIDI waited for it. Since
dispatch moved to the main loop every note waits, and the watchdog does not take over (the
stall is in C++, outside `main.tick`).
- `display.lua` sends only what changed (`display.update`): runs of changed characters,
  each with a cursor move, against a model of what the display shows. A cursor tail (the
  name editor) is sent again from where a whole write leaves the cursor. It falls back to
  the whole write if the width changed, a line has control characters, or anything else
  wrote to the display since (`md_lcd_writes`). `display.Diff = false` turns it off.
- C++ sends at most `md_lcd_chunk()` bytes a pass: 8 for the HD44780, 100 (as before) for
  the others, whose drivers redraw the whole screen per write. `display.chunk(n)` sets it.
- While the display is behind (`md_lcd_queued`), a new write waits and only the latest is
  sent (`display.flush`, every main-loop pass), so the queue stays short and nothing is
  dropped. The menu test turns this off (`display.Coalesce = false`), so that its bytes
  do not depend on timing.
- Checked: `test display` drives 2,800 writes of small changes (and cursor tails) through
  a model of Circle's character device, as whole writes and as updates: the same screen
  and cursor after every write, with 35% of the bytes. The menu test's display bytes,
  replayed through the same model, give the same 15,539 screens as before with about a
  quarter of the bytes (refrozen: `menu-*-display`, `test-display`).
- Left: the SSD1306 sends its whole frame buffer per write (about 12 ms at 400 kHz),
  however little changed. To measure on hardware, as is the HD44780 time per character.

## Step 10: core support for scripts

Small pieces for scripts to build on (arpeggios, note delays, LFOs, envelopes).

**Scheduler** (`sched.lua`): `sched.after(ms, fn, ...)`, `every(ms, fn, ...)` (on its grid,
no drift; ticks missed by more than a period are dropped, not played in a burst; `fn`
returning false stops it), `at(us, ...)`, `cancel`, `now()` (microseconds; does not wrap
like `md_clock_us`). In Lua, from the main loop after the input events: a task is up to one
pass late, which suits arpeggios and coarse LFOs; audio-rate changes are the curves' job.
A failing task is logged and cancelled. A task belongs to the script that was loading or
whose hook or task was running (`hooks.owner`, the new `hooks.current`); unloading the
script cancels it. System Reset cancels every task (a delayed note must not sound after a
panic). Console: `sched`. Test: `test sched` (a fake clock; 2,000 random tasks against a
sorted list).

**Events:** the hooks of Step 5 are the event system (every MIDI message by type, panic,
UI events, menus, performances, `tick`), and scripts may run points of their own. Nothing
was added but `hooks.current`.

**Curves** (`src/audio/curves.cpp`, `curves.lua`): a parameter follows a table of up to 64
points (ms, value), step, linear or cubic (Hermite through the points; a loop's ends are
neighbours), once or looping. Up to 16 run at a time, on the audio core, once per audio
buffer before the TGs render; they advance by audio time (samples), not the clock.
- Targets: per TG cutoff, resonance, volume (times expression), pan, reverb send, pitch
  bend, tune; master volume, reverb level. Values in 0..1 (bend -1..1, tune in cents).
- A curve sets the target, not the setting: the menus keep showing the setting, and
  stopping a curve applies the setting again (`curves.stop(slot, keep)`). A curve that
  does not loop holds its last value until stopped. `curves.setting` and
  `curves.applied` read both. Script unload, System Reset and a full reset stop curves.
- Locking: a spinlock between Lua (core 0) and the audio core, held for the copy of a
  curve and for one pass over the curves.
- Test: `test curves` (interpolation at and between points, ends, loops, the cubic's
  continuity and slope, 300 random tables hashed; then live: a curve rises in audio time,
  is applied to the TG, ends at its last value, and stop and System Reset restore the
  setting). In QEMU audio time runs at about half the clock.

**Mixer:** the graph (TGs with pan, a reverb send, the reverb, master volume) already does
what scripts need, so it was not made configurable. What was missing is smoothness: a pan,
reverb send, reverb level or master volume change now ramps over one audio buffer from the
last buffer's gains (Dexed already ramps its own volume). Checked on the host with stub DSP
functions. Also fixed: the mono mixer added an unset buffer at unity gain (unused).

**Left:** to hear on hardware (the ramps, curves on cutoff and pitch). A tempo or MIDI clock
follower for `sched` is for a script to add when it is needed.

## Step 11: the ini files to Lua

The settings and the performances are Lua files now; the ini files are not read. Only
files Circle or the boot loader read stay as they are: `config.txt`, `cmdline.txt`,
`wpa_supplicant.conf`.

**Settings: `SD:/minidexed.lua`** (`config.lua`, `src/config/minidexed.lua`):
- In sections (`sound`, `engine`, `midi`, `performance`, `display`, `hd44780`, `ssd1306`,
  `spi`, `st7789`, `buttons`, `midi_buttons`, `encoder`, `network`, `usb`, `lua`,
  `reset_button`, `debug`). Every section exists before the file runs, so a file may set
  only what it changes (`sound.device = "i2s"`), whole sections, or return a table.
  `platform` is there for logic. Sandboxed, with an instruction limit (`datafile.lua`).
- A setting left out has its default. The defaults are the last shipped
  `minidexed.ini`'s values, so a short file acts like the full one (before, a setting left
  out of the ini had a default that was often not the shipped value: LCD off, other pins,
  the Back and Home actions swapped, no MIDI buttons). `src/config/minidexed.lua` shows them all,
  with comments; it is generated from the schema in `config.lua`
  (`tools/ini2lua.py config --defaults`).
- A value of the wrong kind is logged and its default used; so are names that are not
  settings (a typo no longer passes silently).
- The file that last ran is kept (`SD:/minidexed.last-good.lua`) and used when the file
  cannot run, so a syntax error does not cost the sound device or the display.
- The resolved table kept the old names (`SoundDevice`, ...) at first; it now has the
  file's shape and paths (see "One name per setting" below).
- C++ no longer parses the file: if `lua/config.lua` fails, the built-in one is tried
  (an SD override may be broken), then C++'s defaults (now the same as Lua's). Circle's
  Properties library is no longer linked.
- Safe mode reads the settings file: it is sandboxed data, and holds the sound device.

**Performances: `SD:/performance.lua` and `SD:/performance/NNN_Bank/NNNNNN_Name.lua`**
(`perf.lua`):
- `return { tg = { { voice = 5, channel = 1, ... }, ... }, compressor = true,
  reverb = { ... } }`. One table per TG, in order; a setting or a TG left out has its
  default. Channels are 1-16, `"omni"` or `"off"`; voices are 1-based, as before.
- Saved files are written in a fixed layout (`perf.serialize`), which the porting script
  also writes. A value that is not valid is logged and its default used.
- Scripts save data with a performance: the `performance.save` hook fills a table, saved as
  the file's `scripts`; `performance.load` gets the file's table, and `perf.scripts` has it.
  (Before, scripts appended ini keys and read them back from the parser.)
- `properties.lua`, the port of Circle's parser, is gone from the kernel.
- An old `performance.ini` or `*.ini` performances are not read; MiniDexed says so once
  and names the porting script.
- Running a file is one main-loop step (4 ms in QEMU for a 16-TG Soundplantage file);
  reading its settings and writing a file yield after each TG (at most 7.5 and 3.7 ms a
  step; writing a file in one piece took 27 ms). The longest steps are still listing a
  bank (21-28 ms) and applying a TG (7-9 ms), as before.
- Fixed: `perf stats` failed after a save (the job's result was taken for a step name).

**Porting script: `tools/ini2lua.py`:**
- `ini2lua.py sd DIR` converts a whole SD card (or a copy) in place: `minidexed.ini`,
  `performance.ini` and every bank. The ini files stay; existing Lua files are kept
  unless `--force`. `config` and `performance` modes convert one file (or a tree).
- It carries the old version's rules: Circle's parser (first definition wins, sections,
  syntax errors), the `strtoul` numbers and the old defaults, so a converted file gives
  the settings the old version gave. The layout and comments come from `config.lua` and
  `perf.lua` (the release has copies in `tools/lua/`).
- Hardware files: `hwconfig/customize.sh` writes `minidexed_NAME.lua`: the defaults with
  the `.override` values (`--defaults --set-file`). The overrides keep the old names.
- `qemu/make-sd.sh KEY=VALUE` still takes the old names (`--set`).
- The release build converts the Soundplantage performances it ships.

**Intended changes** (the rest is checked to be the same):
- An empty number (`SPIBus=`) is not set. It read as 0: the shipped ini opened SPI bus 0
  on every Pi, though its comment said blank means none.
- The old `customize.sh` changed only lines the shipped ini had uncommented, so these
  override values were dropped: `MIDIThru` (chrissy-mt32-pi-midi-hat,
  dxeus_machina_eurorack (`ttyS1,ttyS1`), serdaco_mp32l) and `ChunkSize=256` (DT-DX). They
  apply now.
- `MIDIButtonNotes` is a boolean; a performance's voice 0 is written as 1 (both are
  voice 1).

**Tests:**
- `tests/host/config-equiv.sh` (host LuaJIT, the old loader from git): the 29 config test
  cases, the last shipped ini and the 11 hardware files, on two platforms. Every setting is
  the same through the old loader and through the conversion and the new loader: 9,825
  settings, plus the 100 empty numbers and 13 override values above.
- `tests/host/perf-equiv.sh`: the performance test cases, the shipped performance and the
  362 Soundplantage performances (409 files): all 179,520 settings of 16 TGs the same, and
  every converted file exactly what `perf.serialize` writes. (One case, a tab in a value,
  did not load before and is not converted.)
- In QEMU the tests now read the converted files: `test config`, `configlua` (69 checks
  of the new file: partial files, kinds, warnings, errors, sandbox, the last good copy),
  `perf` (the converted cases, Soundplantage and the listing), and the new `perflua`
  (50 checks of the performance format and of scripts' data). Their hashes were re-frozen.
- Everything else gives the same output from the converted files as from the ini files:
  smoke, queue, midi, parse, ui, menu (but the saved files' checksums), boot (all three
  start-up performances), net, scripts and fault. Re-frozen: watchdog (the safe mode line
  that said the Lua settings were not read) and the menu tests' saved files.

## The C++ note fallback removed

Asked for after Step 11. The fallback played notes in C++ when Lua failed on a message, or
when Lua was busy for over 100 ms (the takeover). It played them untransformed, so with a
note filter, microtuning or an arpeggiator loaded it played wrong notes, which is no better
than a short silence. That reverses part of Step 8's "never silent" for notes.

**What C++ still does:**
- **Panics:** All Sound Off, Reset All Controllers, All Notes Off (not on omni TGs, nor with
  `midi.ignore_all_notes_off`, as in `midi.lua`) and System Reset are taken as they arrive
  (`CMIDIDevice::HandlePanic`, the IRQ for USB), so they work while Lua is busy or stuck.
  Lua gets them too, for its own state and the `midi.panic` hook (each panic shows twice
  in the synth trace).
- **The reset SysEx** and the reset button, as before.
- **The watchdog stop** (`lua.watchdog_stop`) and reboot, as before.
- **Late note ons:** MIDI waits in the queue while Lua is busy. If a tick ran past
  `lua.late_note` (100 ms, was `lua.watchdog_takeover`), note ons that waited longer than
  that are marked `md_event.late` and skipped; their note offs, and all else, play.
  `ini2lua.py` carries `LuaWatchdogTakeover` over to it.

**What changed when Lua fails:**
- A message whose handling fails is reported and dropped (a failing hook is removed
  first, as in Step 8, and the message goes on through the built-in handler).
- `main.tick()` fails: an automatic full reset; again within 10 s, a reset in safe mode;
  again within 10 s, Lua is left stopped (logged; the reset SysEx or button tries again).
  It played in C++ before, with Lua stopped until a reset.
- Lua does not start at boot or after a reset: a reset in safe mode; if that fails too,
  the same. `CMiniDexed::StartFallback` (INIT VOICE, TG 1 omni, played by C++) is gone.
- Fixed on the way: `md_con_unread` dropped the console input that an earlier reset had
  handed back but Lua had not read yet; it now goes after the text handed back.

**Removed:** `CMIDIDevice::HandleFallback` and `Fallback`, `md_midi_fallback`, the route
mask (`md_midi_route`, `MD_ROUTE_RAW`, `MD_ROUTE_MENU`, `md_event.routed`), the takeover
(`CLuaAPI::Suspend`, `CLuaEngine::SetBusyPoll`, `CMiniDexed::PollWhileBusy`,
`CSerialMIDIDevice::PollWhileBusy`), `CMiniDexed::StartFallback`, and the C++ key map of
`CPCKeyboard`: it now only queues the key reports, and `pckeyboard.lua` makes the notes.

**Tests:** `tests/run-watchdog.sh` rewritten (a note at 250 ms of a 300 ms stall plays, one
queued at 0 ms is skipped and its note off plays, serial bytes during a stall play after it,
All Sound Off during a stall, the endless loop, two automatic resets, the manual and SysEx
resets); `tests/run-fault.sh`: the notes sent while the handler fails are now dropped, and
the panics show twice.
- The rest of the QEMU suite differs only as intended, and was re-frozen: each panic twice in
  the MIDI and parse tests (C++ then Lua), and the config hashes (the setting's new name:
  with the name mapped back, the resolved settings of all 30 files are the same).
  `tests/host/config-equiv.sh` maps the rename and still finds 0 differences.
- Kernel sizes within 1 KB of before (Pi 4: 3,957,848 bytes with static data).

**The network bring-up, after that:** `lua/net.lua` alone decides it. C++ took it over when
Lua failed (`CMiniDexed::InitNetwork`, `UpdateNetwork`, `TakeOverNetwork`); those are gone,
with the network settings only they read from `CConfig` (`NetworkEnabled`, `NetworkDHCP`,
`NetworkType`, the addresses, `NetworkSyslog*`, `NetworkFTPEnabled`: Lua's schema keeps
them). If Lua fails even in safe mode, the network is not started either (nor FTP).
`md_net_ready` stays: the services' state outlives a Lua reset. `tests/run-net.sh` and the
rest of the suite are unchanged.

**The per-TG state in CMiniDexed:** `lua/synth.lua` keeps the only copy C++ does not need.
Ten arrays were written and never read (pitch bend range and step, the portamento values,
mono, the four controller ranges) and are gone. The four controller targets were kept only
for `setModController`, which set one bit of a target: `synth.lua`'s `md_tg_set` now maps
each parameter to its setter native and sets the bit itself, with the trace line C++ wrote,
so `CMiniDexed::SetTGParameter`, `setModController`, `TTGParameter` and the `md_tg_set`
native are gone too. The arrays left are read by C++: the curves' base values (volume,
expression, pan, tune, cutoff, resonance, reverb send, pitch bend), the note limits, the
operator mask and the MIDI channel (UDP MIDI, the voice dump). The suite is unchanged. The
eight controller range and target setters are now two (`SetModRange`, `SetModTarget`, by
source), with the same natives and trace lines.

**Menu redraws:** every parameter change goes through `lua/synth.lua`, so it notes the
redraws the menus need (`synth.take_pending`); the 18 `ParameterChanged` calls of
CMiniDexed, the UI's pending flags and `md_menu_pending`, `md_parameter_changed`,
`md_display_changed` are gone. The suite is unchanged.

**The voice:** C++ keeps three natives: `md_tg_voice` (read the 156 bytes),
`md_voice_load` (a whole voice, all operators on) and `md_voice_write` (some bytes).
`synth.lua` does the rest: Dexed's SysEx check (`synth.sysex_check`, its codes), a voice
dump loaded from SysEx, a parameter change, the 163-byte voice dump, the menus' voice and
operator parameters (with the operator mask kept in the TG state) and the voice name.
Removed: `md_sysex_check`, `md_voice_data`, `md_voice_dump`, `md_voice_param_get/set`,
`md_voice_name`, `md_voice_name_set`, `md_perf_voice_load` and their CMiniDexed methods,
the operator mask array and C++'s INIT VOICE copy. Quirks fixed on the way: the
`voice_load` trace printed 10 bytes of the voice data, not its name (4 expected outputs
re-frozen: only those lines); a bank's checksum is read from the end of the message, not
byte 161; a parameter change for an offset above 155 is ignored (it wrapped, or wrote one
byte past the voice).

**The reset:** C++ no longer applies its own copy of the defaults (`ApplyGlobalDefaults`,
`ApplyTGDefaults`); `CMiniDexed::Silence` stops the curves and silences every TG, and
`synth.boot()` sets the defaults when Lua starts again. Checked in QEMU: `synth.dump()`
(with the engine's own state) after a reset, with parameters and controllers changed
before it, is the same as after boot.

**Debug output in Lua:** `debug.midi_dump` is done by `midi.lua` (every message it gets,
not the clock or active sensing, SysEx 16 bytes a line); C++ logged it from the interrupt
handler. `debug.profile` is a boot step of `main.lua` that prints the longest audio chunk
every second, from `md_audio_chunk_max` (also in the console's `stats`); C++ measures it
always (two clock reads a chunk). `CPerformanceTimer` is gone, and with it the only use of
`std::cout`: the kernel is about 700 KB smaller (the C++ stream library is no longer
linked).

**The network out of CMiniDexed:** `CNetwork` (`src/net/network.cpp`) has the bring-up
steps (`md_net_*`) and the services, and keeps each TG's MIDI channel for the UDP MIDI
device; CMiniDexed owns one (`GetNetwork`). Also removed: `m_nMIDIChannel` (only read by
code that was commented out) and that code. `tests/run-net.sh` and the suite are unchanged.

**The TG parameter table:** `src/core/tgparam.h` has one row per TG parameter (name,
range, default, setting or controller, curve target and scale). `CMiniDexed::SetTGParam`
clamps, traces (`<name> tg=N v=V`), stores (`m_nTGParam`) and applies through one switch
(`ApplyTGParam`); a curve applies through the same switch, and restores and reads the
setting from the same store. This replaced 21 setters, 8 stored arrays and the per-target
branches of the curve functions. Lua has two natives, `md_tg_param` and
`md_tg_param_info`, instead of 22 (and `md_pitchbend`): `synth.lua` makes
`md_<name>` of each row and takes the ranges and the defaults from the table. Out-of-range
values are now clamped the same way in C++ and Lua (the controller ranges to 0..99 and
the targets to 0..7, which C++ had not clamped or Lua had kept unclamped), and the trace
shows the value given. Re-frozen: `midi-1/2/3-other` (a TX816 sensitivity of 127 scales to
838: it was cut to a byte, 70, and is now clamped to 99).

**The Lua modules on the SD card:** the release ships every module in `SD:/lua/` (written
by `lua/embed.py --sd`, in the layout `require` searches, with `SD:/lua/BUILD`, a hash of
the modules' names and contents that the kernel also has). They are found first, so a user
edits them without a rebuild; the kernel's compressed copies are the fallback. A module that
does not load is logged and its built-in copy is used (before, the start failed and the
kernel went to safe mode); a `BUILD` that is not the kernel's logs a warning, as the modules
may not fit its natives. `qemu/make-sd.sh` ships them too, so the suite runs from the SD
card's copies; `tests/run-sdlua.sh` checks the shipped, edited, broken, stale and absent
cases.

**Restoring missing modules:** the setting `lua.restore_modules` (default off): at boot
(the first step of `main.lua`, not in safe mode) each built-in module whose file is not in
`SD:/lua/` at all is written there, as the release has it, and `SD:/lua/BUILD` too if no
module was there. A file that is there is kept, whatever it holds. The natives
`md_lua_builtin_name`, `md_lua_builtin_source` and `md_lua_build` give Lua the built-in
modules; Lua writes the files. `tests/host/config-equiv.lua` accepts settings added since
its reference loader (`added`).

**GPIO and the MIDI LED:** `support/gpio.{h,cpp}`: `CGPIO` (the pins Lua reads and writes:
`md_gpio_read`, `md_gpio_write`; an output reads back its last level) and `CMIDILED`, the
LED that C++'s MIDI handler flashes on each message (not the clock or active sensing), so it
works when Lua is busy or stopped; the main loop turns it off. Lua configures it
(`midi_led.pin`, `.flash`, `.active_low`; `md_midi_led`). `lua/gpio.lua` (read, write,
pulse) is for scripts. Trace category `gpio`; `tests/run-gpio.sh`. `config-equiv` now takes
the settings added since its reference loader from the new schema.

**Microtuning:** Synth_Dexed computed a note's pitch from a fixed equal temperament
(`midinote_to_logfreq`). `src/patches/synth-dexed-tuning.diff` (applied by
`Synth_Dexed.mk` when make starts, once) gives each instance a table of 128 logfreqs
(`Dexed::setTuning`, `Controllers::tuning`); NULL keeps the original code path exactly.
Glissando snaps to the table's notes (binary search: tables are ascending). `CMiniDexed`
keeps a table per TG and a tune offset (cents, every TG: the master tune), and goes back to
equal temperament on a full reset (`Silence`). Natives `md_tuning` (Hz, as doubles),
`md_tune_offset`, `md_note_logfreq`. `lua/tuning.lua` parses Scala scales and keyboard
mappings, takes MIDI Tuning Standard bulk dumps and single note changes (every TG), and
applies the settings `tuning.scale`, `.keymap`, `.offset` (a new kind, `cents`). In-kernel
test `test tuning` (33 checks). Not done: a tuning per performance or per TG in the
settings (the Lua API is per TG).

**Actions and control buttons:** `lua/actions.lua` names what a control does: mute,
volume, tune (the tune offset), panic, the menu events, a full reset; `name:amount` gives an
amount (`tune_down:5`); an encoder passes its steps. Scripts add or replace actions (theirs
go when they are unloaded; a replaced built-in comes back). The setting `controls.buttons`
(a new kind, a list) binds GPIO pins, or MIDI button CCs, to actions per trigger (click,
double click, long press); `ui.lua` steps them with the other buttons. Mute is in C++
(`md_mute`): the audio path ramps to silence and the master volume is kept; System Reset and
a full reset unmute. In-kernel test `test actions`; `tests/run-gpio.sh` also runs the
controls through MIDI buttons (`controls.gz`).

**Control encoders:** `controls.encoders` (a list, 8 at most) adds rotary encoders:
`{ clock, data, turn = "action" [, switch, click/double_click/long_press, resolution] }`.
`CControlEncoder` (`core/encoder.cpp`) decodes them from GPIO interrupts (the KY-040
quadrature table; bounces cancel) and pushes an `MD_UI_CONTROL` event per detent (slot,
+1/-1); `ui.lua` runs the turn action with the steps, and the switch is a controls button.
`md_control_encoder` sets a slot (the same pins again keep it); `md_test_control_encoder`
feeds levels. The settings leave out a control whose pin is in use (the menu encoder, a
menu button, the MIDI LED, another control), with a warning. A button held when it is
configured now waits for its release: in QEMU (GPIO inputs read low) pin 11 used to fire a
spurious Back at boot, which `tests/run-midi.sh` had counted as a redraw.

**Fault LED:** `fault_led = { pin, hold, active_low }`, read at boot by the kernel (as the
reset button), so it works without Lua. `CFaultLED` (`support/gpio.cpp`, main loop only): lit
for `hold` ms after a caught Lua error (`fault.signal()`: `fault.report`, failed hooks,
timed tasks and scripts call it; native `md_fault_led`), 0: until a reset; blinking (250 ms)
in safe mode; lit while Lua is stopped or could not start. A full reset sets the state and
clears the errors. The fault LED is left out (a warning) if its pin is in use.
`tests/run-gpio.sh` checks it (`faultled.gz`).

**One native for the performance controls:** `md_tg_control(tg, control, value)`
(`CMiniDexed::SetTGControl`, a table of trace names) replaces ten natives (sustain,
sostenuto, hold, panic, notes off, mod wheel, breath, foot, aftertouch, refresh);
`midi.Control` names them, and Reset All Controllers resets a list. `md_master_volume_step`
replaces the volume get and change. `luaapi.h` is grouped by subsystem. Traces unchanged.

**One input model:** every button and encoder is a control whose triggers run actions. The
menu encoder is `controls.encoders[1]` (a `CControlEncoder`; Circle's `CKY040` and the
`MD_UI_ENCODER` event are gone): `turn = "menu"`, `press_turn = "menu_press"` (the
shortcuts: a turn while the switch is held, which then fires nothing else), its switch's
click/double click/long press bound to select/home/back, and a new trigger, `hold`
(`hold_time` ms: 120000, `reboot`), replacing `EncoderRebootHold`. The MIDI buttons are
`controls.midi_buttons` (CCs or notes bound to the menu actions); `controls.midi_channel`,
`.midi_notes`, `.double_click`, `.long_press` are the old button settings. The `buttons`,
`midi_buttons` and `encoder` sections are gone; `tools/ini2lua.py` converts the old
`ButtonPin*`/`ButtonAction*`/`MIDIButton*`/`Encoder*` keys (and the hardware overrides) into
the lists, leaving out pins and CCs that cannot be one, and `--set` takes a setting's path
with a Lua value. Menu events are names (`select`, `up`, `press_up`, ...), the same as their
actions; the `ui.event` hook gets them. The console's `encoder [SLOT] cw|ccw` turns a
controls encoder and `pin PIN 0|1|off` sets a GPIO input's level for the buttons (QEMU has
no inputs), so the UI test now runs the encoder's switch. Checked: the menu and UI tests
give the old event sequences exactly (numbers mapped to names), `config-equiv.sh` checks
the conversion of the old keys against the old loader's settings. The fault LED test now
checks the LED's level at the end (whether a reset printed "off" depended on the blink
phase).

**One name per setting:** a setting is named by its path only. The schema rows are
`{ path, kind, default, comment }`; `config.load` returns a table shaped as the file
(`cfg.sound.device`, `cfg.controls.encoders`), every value filled in, `engine.type` as its
name and `midi.thru` as `{ from, to }`. C++ reads its fields by path (`CONFIG_FIELDS` has
the path beside each C++ name; a field that is not there keeps the C++ default;
`GetEngineTypeId` maps the engine name). The modules read the table directly, without
fallbacks of their own: the defaults are only in the schema (`main.lua` passes
`config.resolve({})` if no file was loaded). The old ini names live only in
`tools/ini2lua.py` (`INI_NAMES`, name to path), which `config-equiv.sh` also uses to
compare with the old loader (same counts as before, 0 different).

**Menus as data:** every item that edits a value goes through one helper (`edit`: step
on down and up, write with `set`, pass on the shortcuts), so the global, TG, voice,
operator and script (`menu.value_item`) items differ only in where the value lives and
how it is shown. The menus are lists built with `items(handler, { {name, param}, ... })`,
`item` and `submenu`; items that need more than one TG carry `when = multi`. The
parameter ranges are table constructors. The menu traces are unchanged. Comments that
described the code by the C++ classes it replaced, or by plan phases, now describe it.

**Debug features:**
- Log level: the setting `debug.log` (off, error, warning, notice, debug; the console's
  `log LEVEL` at runtime, `lua/logging.lua`). Lua's print is a notice, fault.lua's lines
  are errors (`md_log(severity, text)`). At off the logger writes to a device that drops
  everything (C++'s lines too, Circle's own included) and Lua's print is an empty
  function. C++'s own lines below off follow Circle's `loglevel=` (cmdline.txt): its
  logger's level is fixed at boot.
- `make NOLOG=1` (or `NOLOG=1 ./build.sh`: make reads it from the environment): the C++
  log lines are compiled out (`support/nolog.h`, force-included; LOGPANIC is kept),
  `md_log` does nothing and the logger writes nothing from the kernel's start; the level
  cannot be raised. Checked: it builds, boots and runs console commands in silence.
- Demo mode: `debug.demo = true` plays a C major scale (`debug.demo_step` ms a note,
  `debug.demo_channel`) through `midi.play` (as if received on the channel: whatever
  the start-up performance has there) until the first note on from any device, which
  plays as usual; a panic stops it too. `lua/demo.lua`, the console's `demo`.
  Test: `tests/run-debug.sh`.

**Leftovers moved to Lua:**
- The master volume's steps of 1/127 (`synth.master_volume_step`, for the menu and the
  volume actions) read the setting back (`curves.setting`) and set it; the native
  `md_master_volume_step` and `CMiniDexed::ChangeMasterVolume` are gone.
- The performance select channel and bank are Lua's globals only (`synth.EngineGlobals`:
  the engine's are the first 8); C++'s `TParameter` stops at the reverb level. Their
  trace lines are written from Lua, unchanged.
- The synth-wide SysEx messages (TX816 channel, device master volume, MIDI Tuning
  Standard) are entries of `midi.sysex` (length and byte patterns, a handler), which
  scripts may extend.

**Hardware debug tools (debug_plan.md, stage 0):** `notes/make-hw-sd.sh` (a Pi 4 card image:
the QEMU card's contents, boot files, serial console, Wi-Fi and FTP), `tools/hwconsole.py`
(the serial console, paced against the 2 KB receive buffer), `tools/deploy.py` (FTP), and
`tests/hw/` (`RUNNER=tests/hw/run.sh` runs any `run-qemu.sh` test on the Pi; `run-hw.sh`
runs stage 3's set). `quit` reboots unless the command line has `exit=semihost`
(`qemu/run.sh`); the console has `reboot`. `qemu/make-sd.sh` takes `SD_IMG`, `SD_SIZE`,
`SD_PART`, `SD_SOUND` and `SD_VOICES`.

**Dattorro's reverb** (`src/audio/effect_dattorro.*`, ported from
github.com/johnhw/dattoro_reverb, MIT): an alternative to the plate reverb, chosen by the
setting `reverb.type` (`plate`, `dattorro`) or `synth.reverb_type(name)` at runtime. The
performance's reverb parameters drive both (size → decay, high damp → damping, low pass →
bandwidth with the plate's curve, diffusion → decay diffusion 1). Dattorro's own parameters
(`reverb.dattorro.*`: predelay, size, modulation, its rate, input diffusions) come from the
settings, and every parameter can be set with `synth.dattorro(name, value)`. For long,
ambient tails it has three more, each off by default so that the tail stays the paper's:
`tank_modulation` (a second LFO, at 0.618 of the rate, on the tank's two long delays,
read with allpass interpolation), `low_cut` (a one-pole high pass in each half of the tank)
and `freeze` (the tank's input shut, its gain 0.9998, its filters aside; a guard drops
the gain to 0.99 while the tank is louder than as it froze, because fast modulation adds
energy). Fixed while
porting: the left half of the tank was never written, the halves were not cross-coupled,
modulation never switched on, the output taps were not scaled with the rate and size,
bandwidth in Hz was mapped linearly, short delays read outside their buffer. The tank's
modulated allpasses have the paper's reversed sign, and decay diffusion 2 follows the decay
(table 1). One buffer pool of power-of-two lines (no allocation after construction), a
magic-circle LFO, allpass interpolation kept away from its pole. Host tests
(`tests/host/reverb/reverb-test.sh`): the impulse response matches a reference written from
the paper (within 1e-8), properties at the extremes, level within about 1 dB of the plate's,
60 ns a frame against the original C's 150. In the kernel: `test reverb`. A switch clears
the new reverb's tail; the plate reverb gained `clear()` (its bypass cleared only once, with
a static flag).

**Feedback delay** (`src/audio/effect_delay.*`): a stereo delay with a one-pole low pass in its
loop, so each echo is darker than the last. Fed from the reverb's send (each TG's reverb send),
it is mixed into the output and, by its own reverb send, into the reverb. Settings `delay.*`
(times left and right, feedback, tone, ping-pong, level, reverb send); `synth.delay(name,
value)` at runtime. Level 0 is off and skips it; turned on again it starts silent. A change of
time glides over about 50 ms (a tape-like bend, no click). About 10 ns a frame on the host;
one 1 MB buffer (2 s a side at 48 kHz), allocated once. Host tests:
`tests/host/delay/delay-test.sh`; in the kernel: `test delay`.

**The delay line** (`src/audio/delayline.h`, `CDelayLine`): the reverb's thirteen lines, the
delay's two and the chorus's one are the same unit: a power-of-two buffer with its own write
position, plain, linearly interpolated and allpass reads. The refactor left the reverb's and
the delay's output bit for bit as before.

**Chorus** (`src/audio/effect_chorus.*`): three taps on one mono line, swept by one quadrature
LFO a third of a cycle apart and spread left, centre and right; an insert on the TGs' mix
(the delay and reverb sends are taken before it). Settings `chorus.*` (rate, depth, delay,
level); `synth.chorus(name, value)`. Level 0 is off. About 12 ns a frame on the host. Host
tests: `tests/host/chorus/chorus-test.sh`; in the kernel: `test chorus`.

**Performance changes fade** (upstream #828, #603): the output fades out
(`performance.fade_ms`, 20 ms), the notes stop, the effects' tails are cleared, the
performance is applied, and the output fades in (`md_fade`, `md_fx_clear`). The controllers
come to rest at every load, so a mod wheel left up does not carry over.

**The original project's issues done in Lua** (all tested by `test issues` and in the menus):

| Issue | What |
|---|---|
| #978 | TG menu "Note Limits": Low, High, Shift (and the filter below) |
| #995 | Note filter (DX7II odd/even, generalised): a TG plays every Nth note number; per performance (`note_filter`, written only when set) |
| #856 | The Save menu shows the performance's name on Overwrite, and "Saved" with the name |
| #396, #314 | Main menu "All TGs": voice, bank and the main TG parameters for every TG at once |
| #315 | TG menu "Unison": voices, detune and spread over the TG and the ones after it |
| #404 | Edit Voice "Randomize" (a playable random voice); Performance "Randomize" (every TG) |
| #975, #541 | Edit Voice "Store": the TG's voice into a slot of a bank file (a new file for a bank without one) |
| #748 | A bank bulk dump received over MIDI is saved as a new bank (`NNNNNN_received.syx`) |
| #180 | TX802 (and other) `.syx` files with other messages before the bank load |
| #63 | MIDI learn: Main menu MIDI, "Learn CC" maps the next CC to the parameter last shown; kept in `SD:/midi-learn.lua`; "Forget CCs" |
| #549 | A voice parameter changed by SysEx is shown for a moment (`display.show_midi_edits`) |
| #647 | MIDI activity mark in the display's last column (`display.midi_activity`) |
| #654 | The menus' voice changes go out as bank select and program change (`midi.program_out`) |
| #763 | SysEx `F0 7D 4D 44 06 F7` reboots (`tools/lua-sysex.py reboot`) |
| #144, #453 | MIDI thru route 1 from the MIDI menu, and per performance (`midi_thru`); C++ keeps the routes in a table Lua sets (`md_midi_thru`) |
| #336 | Pin checks: serial MIDI, the I2S DAC, I2C, SPI and the display's pins are reserved; clashes are warned of, controls on them left out |
| #644 | `sound.compressor` forces the compressor on or off (off helps a Pi 2) |
| #1049 | A USB PC keyboard works the menus (arrows, Enter, Esc, Home, Page Up/Down, Tab, keypad +/-) |

Not done: #24 (performance SysEx, PCED): the TX802/DX7II byte layout was not found in a
source that could be checked, and guessing it would be worse than nothing. #1049's other half,
the display on HDMI, is not done either: the HDMI screen is the log's.

## Hardware results (debug_plan.md)

- **2026-12-11, Pi 4, no debug kit:** the kernel of f745c1b, card from
  `notes/make-hw-sd.sh`, `cmdline.txt` without `logdev` (the log on HDMI).
  It boots, Lua starts, and `debug.demo = true` plays the scale correctly on
  the headphone jack (noisy, as expected of PWM) and cleanly on an I2S DAC
  (`sound.device = "i2s"`). Stage 1 passes, apart from the serial console;
  stage 4 step 1 passes.
- **Stage 2, Wi-Fi and FTP:** the Pi joins the Wi-Fi at boot; ping, FTP login,
  listing, get, put (new folders too), delete and RMD all work from the host.
  Found: the FTP server's LIST and NLST ignore a path (they list the working
  folder; NLST only its files), and MKD of an existing folder answers 450,
  not 550: `tools/deploy.py` now changes folder before listing and accepts
  both. Files written over FTP are dated 1980 (no clock).
- **Stage 4, the effects by ear (I2S DAC, demo at 1.5 s a note, set over
  FTP):** Dattorro's reverb, the plate, the feedback delay and the chorus
  each work, and all three together (chorus, delay, Dattorro) play cleanly
  with E.PIANO 1 on four TGs: no crackle, dropout or click. Settings liked:
  - Dattorro: performance reverb size 90, high_damp 30, low_pass 75,
    level 65; reverb.dattorro.size 1.5, predelay 50. (Size 99 with
    dattorro.size 2 was too long; high_damp 5 with low_pass 99 too bright,
    level 99 too wet.)
  - Delay: level 0.8, tone 10000, feedback 0.5 (the defaults, level 0.4 and
    tone 3000, were too quiet and too dark).
  - Chorus: the defaults at level 0.6.
  - With the default performance's reverb (low_pass 30: Dattorro's input
    at about 600 Hz, high_damp 50) Dattorro sounds dull: those values suit
    the plate. A sustained voice (FLUTE 1) hides the effects; E.PIANO 1 and
    HARP 1 show them.
  - A demo scale set from SD:/lua/startup.lua (demo.Scale) worked.
- Found: Raspberry Pi Imager leaves the written card without a drive letter
  in Windows. The card is fine: assign one (Disk Management) or reinsert.

## Open problems

1. **Main-loop stalls.**
   - Performance load and save run in steps (phase H1). The longest steps left are a sector
     write (21 ms in QEMU), the parse and the serialization (11–13 ms); notes wait for them.
   - Measure on a Pi 4 before splitting them further.
2. **Handler errors.** Fixed in Step 8: errors are isolated per event and per main-loop
   part; the failed message went to the C++ fallback, and since that was removed (after
   Step 11) it is dropped. (The stale state of the C++ raw
   parser went with Step 9: MIDI bytes are parsed only in C++.)
3. **Kernel size.**
   - The limit (`KERNEL_MAX_SIZE`) covers the image **and its static data**; earlier
     reports counted only the image. After phase G, image plus static data: Pi 5 4,046,744,
     Pi 4 4,072,744, Pi 3 4,029,544, Pi 2 3,283,820, Pi 1 3,441,036. At the old 4 MB limit
     the Pi 4 had only 121,560 bytes left.
   - **Raised to 6 MB (0x600000)** after phase G (user decision): about 2.1 MB left on
     every model. It costs 2 MB of heap. The build fails if the limit is exceeded.
   - **Still to check on hardware:** a boot on a Pi 4 and a Pi 5 with the 6 MB layout
     (QEMU covers only the Pi 3).
   - The Lua modules are built in compressed (raw deflate, `src/support/inflate.c`).
   - Next options, in order: bytecode, then raise the limit (needs a clean Circle rebuild).
   - Most of the kernel is C++ and LuaJIT; deleting the C++ that Lua replaces (Step 4 cleanup)
     will win space back.
4. **Real hardware is unmeasured.**
   - Latency and behaviour still need checking on a Pi 4: a USB keyboard and the `latency`
     console command. The cleanup itself is tested only in QEMU so far.
   - The interpreter-only Pi 1/2/Zero builds are unmeasured, and QEMU here cannot run them.
5. **UDP MIDI datagrams** are parsed as a byte stream since Step 9 (`CMIDIParser`); RTP-MIDI
   was parsed already. Untested: QEMU has no network MIDI input.
6. **Minor:** the state of `md_test_midi_gen` is not `volatile` (test code only).
7. **Long console input is cut at 2 KB in QEMU.** QEMU sends a command file at once, and
   what Circle's 2048-byte receive ring holds before Lua reads it is all that arrives (found
   after Step 11: a watchdog test file of 2,333 bytes stopped at byte 2,048).
   `run-qemu.sh` warns about files over 2000 bytes. The tests inject long SysEx from
   `.syx` files (`sysex FILE`). Typed input on hardware is read long before the ring fills.
8. **Scripts run with full access** to the Lua state and the natives, as the SD card
   already gave. SysEx upload can be turned off (`lua.script_sysex = false`). A script that loops
   forever is stopped by the Step 8 watchdog.

## Step 7: the quirks of the original code

The Lua ports reproduced these on purpose, so that the equivalence tests held. Step 7 fixed
most of them; each fix has a test case, and each re-frozen expected output changed for that
fix only. What is left is kept on purpose (reason given).

**MIDI dispatch (D1)** (`midi.lua`, `ui.lua`):
- Fixed: only CC 11 on the global expression channel sets the expression (any CC did).
- Fixed: bank select on the performance select channel selects the performance bank only,
  no longer also the voice bank of the TGs on that channel.
- Fixed: the TX816 parameter message is checked in full (maker 43, 1n, F7).
- Fixed: system CCs work with any number of TGs (they needed 8 or more), for as many TGs as
  a map lists (`midi.SystemCCMaps`). They still work only on channels that TGs listen to.
- Fixed: a note or CC that is a MIDI button no longer also plays.
- Kept: a dump request is answered once, by the first TG on the channel (one reply per
  request); Omni Off restores the remembered channel; All Notes Off is ignored by omni TGs
  (MIDI 1.0 says so).
- Kept: a bank bulk upload is checked but not stored (there is nowhere to store it yet).

**Serial parser (D2)** (`midiparse.lua`; in C++ since Step 9, `CMIDIParser`): as MIDI 1.0
says now.
- Fixed: system common messages (F1, F2, F3, F6) are passed on and thru; they cancel running
  status.
- Fixed: F9 and FD are dropped without cancelling the message in progress.
- Fixed: SysEx has its own buffer, so F0 in a channel message no longer corrupts it.
- Fixed: F0 inside a SysEx starts a new one, and a status byte that ends a SysEx early
  starts its own message (it was lost).
- Kept: SysEx longer than 4104 bytes is dropped, now counted (`CMIDIParser::GetTooLong`).
- The old C++ parser, used only while Lua was down, kept the old behaviour until Step 9
  replaced it.

**USB MIDI** (`CMIDIKeyboard`):
- Fixed: one SysEx buffer per cable, not per device.
- Fixed: a SysEx that fits in its first packet is sent (it swallowed the next message).
- Fixed: a status byte inside a SysEx ends the SysEx, and its message is still handled.
- Fixed: after an overlong SysEx, the rest is skipped up to F7 (it was passed on as
  messages); stray data packets are dropped.
- Tested with the `packet` console command (`md_midi_inject_packet`).

**Buttons and encoder (E)** (`buttons.lua`, `ui.lua`):
- Fixed: button time is real time (ms), so a slow main loop no longer stretches the
  timeouts, and timeouts above 6553 ms work.
- Fixed: a button held long with no long press bound clicks on release (MIDI buttons did
  nothing).
- Fixed: the encoder's reboot hold is a setting, `EncoderRebootHold` (seconds, 0: never).
- Kept: with a double click bound, a single click waits for the double click timeout (it
  must, to know no second click follows).
- Kept: the settings name 11 buttons; scripts can add more (`ui.ButtonNames`,
  `ui.ButtonEvents`).

**Menus (F)** (`menu.lua`):
- Fixed: program up/down skips empty voices, at most one pass round the banks.
- Fixed: program, bank and TG up/down act on the TG whose menus are open, read from the
  live part of the menu stack (stale entries could pick another TG).
- Fixed: the performance bank the menus show follows the loaded bank (it started at 0 and
  missed bank changes over MIDI); the Load menu's bank shortcut searches from the bank.
- Fixed: the volume and pan bars fit the display width (they assumed 16 columns); the
  performance bank maximum is 127.
- Fixed: modulation parameters are redrawn when MIDI changes them.

**Display (G)** (`display.lua`, `menu.lua`):
- Fixed: both lines are cut and padded to the display width; the second line is placed
  with a cursor move, not by the first line's wrap.
- Fixed: viewing the voice name no longer writes it, and characters outside 32–126 step to
  the nearest end first.
- Kept: the boot text and the layout are `display.BootText` and `display.format`, which
  scripts can change, but have no setting.

**Performances (H1, B)** (`performance.lua`, `perf.lua`):
- Fixed: a performance with no MIDI channel on any TG is applied (it was not). After any
  load, if no TG has a channel, TG 1 goes to omni.
- Fixed: a file that cannot be read or parsed is logged and not applied; the settings stay
  as they were.
- Fixed: Save as new records the name as the file has it (cut to 14 characters; an empty
  name is "PerfNNNNNN"), so the new performance is valid at once.
- Fixed: a request for a bank that does not exist is logged and dropped (it was retried on
  every pass and blocked performance selects).
- Fixed: voice data that is not 156 hex bytes is logged and ignored (it was decoded with
  C++'s `npos` arithmetic).
- Fixed: only the long name counts for `*.ini` (`000005_x.inibak` listed as `x.in`);
  directories and hidden banks are skipped; `000003_.ini` is a valid performance, shown as
  `Perf000003`.
- Kept: Save writes to the file of the performance loaded, also after a bank change over
  MIDI that loaded nothing.
- Kept: the start lists the banks in one step (about 45 ms in QEMU, at boot only).

**Voice banks (C)** (`voices.lua`):
- Fixed: the bank name is the whole name after `NNN_` (it ended at the first space), cut
  to 30 characters.
- Fixed: the header's substatus and byte count are checked; a wrong checksum is logged,
  and the bank is loaded all the same (many banks in the wild have one).
- Fixed: with headerless set, only a file of exactly 4096 bytes is bare voice data.
- Fixed: hidden and system files are skipped.
- Kept: of two files with the same bank number, the first in directory order wins (logged).

**Start-up (J)** (`synth.lua`, `main.lua`):
- Fixed: `PerformanceSelectChannel=16` is channel 16 (it meant omni; 17 and up are omni).
- Fixed: the engine's controllers are set from the stored parameters at start-up (targets
  1 against 7 until a performance was applied), and program 0 keeps its own transpose (24
  was forced).

**Network (I)** (`net.lua`, `CMiniDexed`):
- Fixed: when the link goes down, every service of the host name is withdrawn (one was), so
  none is listed twice when it comes back.
- Fixed: the FTP service is published only when FTP is on.
- Fixed: the FTP daemon gets the mDNS publisher (it got none), so an FTP `BYE` that reboots
  withdraws the services.
- Kept: the IP address screen stays until the next redraw; the syslog daemon is never
  stopped and its port is `net.syslog_port`.

**PC keyboard, configuration:**
- Kept: the key map and velocity are `pckeyboard.Keys` and `pckeyboard.Velocity` (scripts can
  change them); modifier keys are ignored.
- Kept: `properties.lua` parses numbers as Circle does (`strtoul`, so negative numbers wrap);
  `minidexed.lua` (Step 6) is the place for anything beyond that.

## The source layout

`src/` holds the makefiles, `config.txt` (the Pi firmware's, read by the firmware before
the kernel) and `patches/`; the SD card's default Lua files (`minidexed.lua`, the settings,
and `performance.lua`, the default performance) are in `config/`; the code is in folders (each is on the include path,
so `#include "name.h"` works from any of them):

| Folder | What |
|---|---|
| `core/` | start-up (`main`, `kernel`), the synth (`minidexed`), the settings (`config`), the UI devices (`userinterface`) |
| `audio/` | the audio path: the Dexed adapter, the mixer, the reverb, the curves, the sample conversions, the null sound device |
| `lua_support/` | the Lua engine (`luaengine`, `execmem`) and the natives (`luaapi`, `synthapi`, `luatest`) |
| `lua/` | the Lua modules (built into the kernel as the fallback, and on the release's SD card to be edited; only `*.lua` and `embed.py`) |
| `midi/` | the MIDI devices (USB, serial, UDP, the PC keyboard) and the byte parser |
| `net/` | the network (`network`: the bring-up steps for `net.lua` and the services) and its protocols (RTP-MIDI, UDP MIDI, FTP, mDNS) |
| `support/` | helpers: `common.h`, `trace.h`, `inflate` |


## How we test

- QEMU (64-bit `raspi3b`, 8 TGs) with injected input and the serial log. Each run ends at
  its `quit`; `qemu/run.sh -t SECS` kills a hung QEMU (SIGKILL 5 s after SIGTERM). The audio path is
  assumed correct until hardware testing (Pi 4 only, later).
- The Lua watchdog (Step 8) acts on real time. On a heavily loaded host QEMU can trip it
  (C++ then handles MIDI that Lua would have, and traces differ); `run-qemu.sh` says so.
  Run the suite on an otherwise idle host.
- **Frozen outputs:** the `trace:` lines (or an in-kernel test's hash) must match
  `tests/expected/`, recorded while the C++ and Lua paths still matched each other.
  - The test cases are generated, edge cases included: `tests/gen-*-tests.py`.
  - The runners are `tests/run-midi.sh`, `tests/run-parse.sh` and
    `tests/run-qemu.sh <cmd> [expected]`, plus the `test NAME` console command for the
    in-kernel tests (`tests/lua/`).
- **Regression set before each commit:** `tests/run-all.sh` (about 20 minutes):
  - the host test of the inflate decoder (`tests/test-inflate.sh`);
  - smoke (against `tests/expected/smoke.trace`);
  - queue;
  - voices;
  - perf;
  - midi;
  - parse;
  - ui;
  - menu;
  - boot (`tests/run-boot.sh`);
  - net (`tests/run-net.sh`);
  - scripts (`tests/run-scripts.sh`);
  - fault (`tests/run-fault.sh`) and watchdog (`tests/run-watchdog.sh`);
  - every in-kernel test in `tests/lua/` (`test buttons`, ...);
  - a Pi 4 build (`notes/build-hw-all.sh ~/build/MiniDexed 4`) with a kernel-size check.
- Builds run in Linux clones synced from this tree (`notes/sync-to-build-clone.sh`).

## Decisions taken

1. **MIDI:** all MIDI dispatch goes through Lua; C++ keeps only the panics and the reset
   SysEx (the fallback handler was removed after Step 11). **MIDI thru stays in C++** for its latency (decided at D2).
   The parsing of byte streams went back to C++ in Step 9.
2. **Kernel size:** embed Lua source for now. If space runs short, compress it, then use
   bytecode, then raise the limit.
3. **Testing:** QEMU until much later. Real hardware means a Pi 4 only.
4. **Libraries:** the `lfs` shim and `inspect.lua`. Serpent was planned for Lua performance
   files; Step 11 made them Lua with a small writer of its own (`datafile.lua`). Penlight and
   others only if a real need appears.
5. **Main loop:** stay pure Lua, without a C++ note fast path. Slow work (load, save, LCD)
   must run in steps that let the event queue drain.
6. **No C++ fallback** (after Step 11): if Lua fails even in safe mode, nothing plays and the
   network is not started until a reset. Keep it simple; make Lua robust instead.
7. **Accepted for now:** scripts run with full access (open problem 8), SysEx loading
   covers scripts only, and the 2 KB console input limit is QEMU-specific (open problem 7).
   The hardware checks (open problems 1, 3, 4) come later.
