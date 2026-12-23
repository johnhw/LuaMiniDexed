# How this MiniDexed is built

This is the design as it stands (lua-1.2, December 2026): what runs in C++, what runs in
Lua, and why. The user's side is in `docs/`; how to build, test and release is in
`build.md`, `testing.md` and `releasing.md`; the operator waves have their own design,
`waves.md`.

## Goals

- Small, simple, fast and configurable. The Lua scripts must be easy to read and change.
- Lua-first: the UI, inputs, MIDI handling, settings and performances are Lua. C++ keeps
  what runs at audio rate, the drivers, and the few things listed below.
- Scripts load from the SD card at boot and over MIDI SysEx at runtime, and hook into
  everything through one registration system.
- No fixed parameters where a setting will do: configurable at start-up and at runtime.
- A performance instrument: a Lua failure never crashes, hangs or silences it for long;
  a MIDI panic always works; a full reset over MIDI or from a button restores a known
  good state.

## The split

### C++ (`src/`)

| Folder | What |
|---|---|
| `core/` | start-up (`main`, `kernel`), the synth (`minidexed`: the TGs, the TG parameter table `tgparam.h`, the effects chain), the settings C++ needs at boot (`config`), control encoders |
| `audio/` | the Dexed adapter, the mixer, the effects (plate and Dattorro reverbs, feedback delay, chorus, EQ, stereo field, compressor), the shared delay line, curves, sample conversion, the null sound device |
| `lua_support/` | the Lua engine (`luaengine`: modules, searchers, watchdog), executable memory for the JIT (`execmem`), the natives (`luaapi`, `synthapi`), in-kernel test natives (`luatest`) |
| `midi/` | USB, serial and UDP MIDI devices, the MIDI 1.0 byte parser, the PC keyboard's key reports, MIDI thru, the panics |
| `net/` | the network bring-up steps (decided in Lua) and its services: RTP-MIDI, UDP MIDI, FTP, mDNS, telnet console, syslog |
| `support/` | `common.h`, tracing, GPIO and LEDs, the inflate decoder, boot marks |

`src/patches/` holds the changes applied to submodules at build time: LuaJIT on bare
metal; Synth_Dexed's microtuning, curves, per-note gain and pitch, voice handling and
operator waves; Circle's SD card poll, I2C timeout, TCP ACK and WM8960 changes.

What stays in C++ and why (Step 9's rule: only what is better in an interrupt handler,
or for speed or concurrency, **and** has nothing a user would configure):

- Audio: the TGs, mixing, effects, curves (advanced per audio buffer on the audio core),
  click-free ramps for pan, sends and volumes, performance-change fades, mute.
- MIDI byte parsing (`CMIDIParser`, MIDI 1.0 exactly) for serial, UDP and USB SysEx
  joining; MIDI thru (latency).
- The panics (All Sound Off, Reset All Controllers, All Notes Off, System Reset), taken
  as they arrive so they work while Lua is busy or stuck. Lua gets them afterwards too.
- The reset SysEx (`F0 7D 4D 44 05 flags F7`), the reset button, the Lua watchdog, the
  MIDI and fault LEDs.
- Drivers and the network stack (Circle).

### Lua (`src/lua/`)

Built into the kernel (compressed, with each module's bytecode, loaded on `require`).
The card has no copies of them; one put in `SD:/lua/` is found first, so a user edits a
module without a rebuild, and a card module that fails to load falls back to the built-in
one. Copies of another build (`SD:/lua/BUILD`) are skipped if `SD:/lua/MANIFEST` shows
them unedited, and used with a warning if edited (`notes/build.md`, Refreshing a Pi).

| Area | Modules |
|---|---|
| Boot and main loop | `main` (boot steps and `tick` parts as lists), `fault`, `cpuguard` (fewer voices before the sound breaks up), `logging`, `trace`, `console`, `live` (live coding: a script sent over FTP reloaded) |
| MIDI | `midi` (dispatch, CC maps, system SysEx table), `channels`, `expression`, `response` (velocity and CC curves), `learn` (MIDI learn), `tempo` (clock, tap) |
| Synth | `synth` (TG state, voices as tables, the one TG API), `voices` and `voices_rom` (banks, sidecars), `patch` (voice SysEx), `tuning` (Scala, MTS), `waves` and `tx81z` (operator extension), `fx` and `fxparams` (effects) |
| Modulation | `targets` (every settable thing by name and unit), `curves`, `modmatrix` (routes from sources to targets, LFOs), `sched` (timed tasks) |
| Performances and settings | `performance`, `perffile` (the file format), `checkpoint`, `config` and `configschema` (the schema, also exported as JSON), `datafile` (sandboxed data files) |
| UI | `ui`, `buttons`, `actions`, `menu` and `menu/*`, `display`, `pckeyboard`, `gpio`, `i2c`, `spi` |
| Scripts | `scripts` (load from SD and SysEx, unload), `hooks`, `events` |
| Screen (HDMI) | `screen` (the text screen and its natives), `panels`, `themes`, `menuview` (the menus on the screen), `screenui` (the dashboard, blanking, the system log), `screenconsole` (the Lua console), `lineedit` |
| Network | `net` (which services start, and when), `osc` (OSC messages and the OSC map) |

### The natives

C++ hands Lua function pointers (`CLuaAPI::Register`, `lua/native.lua`), called through
the FFI; there is no `dlopen`. They are small and generic: a TG parameter by number
(`md_tg_param`, with its range table `md_tg_param_info`), a voice's bytes, an effect
parameter, a curve slot, a GPIO pin, a file. Policy (what a CC does, what a menu shows,
what a file means) is Lua's.

## The main loop and latency

- One main loop on core 0. MIDI interrupts queue events; `main.tick()` drains the queue
  and runs its parts in turn (events, scheduled tasks, performance jobs, UI, menus,
  display, network, console). There is no C++ note fast path (decision below): note
  latency is how long a pass takes (measured: `testing.md`, What the Pi 4 has shown).
- Slow work runs in steps that let the queue drain: performance load and save, listing
  banks, display writes (only changed characters, a few bytes a pass), SD writes in
  32 KB blocks, I2C transfers with a time limit.
- `lua.late_note` (100 ms): note ons that waited longer than that (Lua held up) are
  skipped; their note offs and everything else play.
- The audio runs on its own core(s); Lua and the audio core share curves, ramps and
  effect parameters through small locked copies.

## Robustness

- Every tick part, boot step, event, hook, scheduled task and console command runs
  through `fault.call`: an error is logged in full once, repeats are counted, and Lua
  goes on. A script's hook that fails, or is too slow time after time, is removed. A hook
  that leaves malformed MIDI is undone.
- The watchdog (a 10 ms timer) interrupts Lua code that runs too long
  (`lua.watchdog_stop`, 1 s) with an error; it can reboot if Lua stays stuck. User code
  runs in the interpreter so that it can be interrupted.
- If `main.tick()` itself fails: a full reset; again within 10 s, a reset in safe mode
  (built-in modules only, no scripts); again, Lua stays stopped until the reset SysEx or
  button. There is no C++ fallback that plays notes (decision 6).
- A full reset closes the Lua state and boots it again as at power on (0.3 s on a Pi 4);
  the network and the console carry over.
- Lua's memory is capped below C++'s heap; running out restarts the Pi cleanly.
- The settings file that last ran is kept (`minidexed.last-good.lua`) and used if a new
  one cannot run. The hardware watchdog (15 s) restarts a Pi that hangs outside Lua.

## Scripts and hooks

- Hook points cover every MIDI message by type, panics, UI events, menus, performance
  load and save, settings changes and the tick; scripts declare points of their own.
  A misspelt point is warned of. At the points that can be used up a handler's `true`
  ends the run; at those that only tell, it means nothing (`hooks.Points`).
- Everything a script registers (hooks, scheduled tasks, menu items, actions, console
  commands, routes, curves, settings handlers) has the script as owner and goes when it
  is unloaded; a setting it changed goes back to what it was, unless set since by someone
  else (`config.set`). System Reset puts the scripts back as at boot.
- Scripts are loaded from `SD:/lua/scripts/` at boot and over SysEx at runtime (off for the
  network by default). They run with full access to the Lua state, as the card already
  gives (decision 7).
- `examples/scripts/` are tested by `tests/lua/examples.lua`.

## Settings and performances

- `SD:/minidexed.lua` holds the settings in sections; anything left out has its default.
  The schema (`configschema.lua`: path, kind, default, comment) is the one source: the
  defaults file `src/config/minidexed.lua`, validation, the menus and `tools/ini2lua.py`
  (via JSON) all come from it. C++'s defaults in `config.h` are the fallback when Lua
  fails, and `tests/host/config-defaults.sh` checks they agree.
- Performances are Lua tables: `SD:/performance.lua` (the start-up one) and
  `SD:/performance/NNN_Bank/NNNNNN_Name.lua`. A TG or setting left out has its default.
  Scripts save their own data in a performance's `scripts` table.
- The data files run sandboxed, with an instruction limit.
- The old ini files are not read; `tools/ini2lua.py` converts a card, carrying the old
  loader's rules (checked setting for setting by `tests/host/config-equiv.sh` and
  `perf-equiv.sh`). Only files Circle or the firmware read stay: `config.txt`,
  `cmdline.txt`, `wpa_supplicant.conf`.

## Conventions (scripts' side)

(How the code itself is written: `coding.md`.)

- Numbers count from 1 in Lua: TGs, channels (1–16), voices, banks, performances,
  operators. The natives convert to the engine's indexes.
- One name and one unit for every settable thing: `targets.lua`'s names
  (`"tg3.cutoff"`, `"tg1.op2.level"`, `"sound.master_volume"`) in the units of the setting,
  used alike by CC maps, MIDI learn, actions, curves and modulation routes.
- Setters return `true`, or `nil` and why. Values out of range are held to the range.
- Times in milliseconds.
- Voice parameters in a voice table's numbers (algorithm 1–32, detune −7..7);
  `synth.voice_get`/`voice_set` are the byte layer.

## Decisions taken

1. **All MIDI dispatch is Lua's.** C++ parses bytes, does thru and takes the panics and
   the reset SysEx.
2. **Kernel size:** Lua source compressed in the kernel (raw deflate), with each module's
   bytecode, which is loaded instead of parsing the source (`LUA_BYTECODE=0` builds the
   sources only). The kernel limit is 6 MB (`KERNEL_MAX_SIZE`), about 1.7 MB to spare.
3. **Testing:** QEMU (a Pi 3) for the suite; real hardware is a Pi 4.
4. **Libraries:** an `lfs` shim and `inspect.lua` only.
5. **Main loop:** pure Lua, no C++ note fast path; slow work in steps.
6. **No C++ note fallback:** it played notes untransformed (wrong, with a filter or tuning
   loaded); Lua is made robust instead.
7. **Accepted:** scripts have full access; SysEx script loading can be switched off.
8. **Not planned:** a general audio graph, sample-accurate events (64-frame blocks, 1.3 ms,
   are below audible jitter), Lua-defined algorithms (shelved: the 32 algorithms cover
   nearly every useful shape; operator waves widen the sound more for less), performance
   SysEx (PCED: no checkable source for the layout). (The display on HDMI was once here;
   it is now the screen, with the dashboard, menus and Lua console.)

## Open problems

1. **Untested hardware.** Only the Pi 4 has run on real hardware. The Pi 3 runs in QEMU
   only; the Pi 5 kernel (its own I2C, the 6 MB layout) has never booted; the Pi 1, 2 and
   Zero builds (interpreter only, no JIT) have never run.
2. **Main-loop steps** of 10–25 ms remain (a sector write, a performance parse, listing a
   bank, a voice bank's first read); notes wait for them. Measured on the Pi 4: not
   heard as a problem yet.
3. **Network MIDI** runs in Circle tasks the main loop schedules, so it waits while Lua
   holds up the loop. UDP MIDI datagrams are untested (QEMU has no network MIDI input).
4. **QEMU console input** stops at 2 KB per command file (Circle's receive ring); tests
   inject long SysEx from files instead.
5. **The character displays** were busy waits in the main loop: an HD44780 on I2C about
   0.8 ms a character, an SSD1306 its whole frame (12-23 ms) at every write. Since
   `circle-hd44780-fast.diff` and `circle-ssd1306-changes.diff` they send only what
   changed, a few times quicker (host-tested; not yet on the real displays).
