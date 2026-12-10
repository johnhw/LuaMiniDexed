# Lua migration plan (Step 3)

**Status:** carried out. All the components below marked for Lua have moved,
and the C++ they replaced has been removed (Step 4, see `devplan.md`). This
file is kept for the design reasoning; its line counts and "today" describe
the code before the migration.

The goal from `CLAUDE.md`: everything in `src/` that does not run at audio rate moves to
LuaJIT. That covers the UI, inputs, MIDI processing and configuration. The C++ that
remains is the synth engine plus small, generic hardware shims.

Steps 1 and 2 are done. LuaJIT runs in the kernel. Built-in modules can be overridden from
`SD:/lua/`. `minidexed.ini` is loaded by `lua/config.lua`, and on every boot a shadow
comparison checks it against the C++ loader.

## 1. What is in `src/` today

| Component | Lines | What it does | Where it ends up |
|---|---|---|---|
| `minidexed.cpp/.h`: audio | ~500 | Audio processing, multicore dispatch, mixer and reverb | **Stays in C++** |
| `minidexed.cpp/.h`: control | ~2000 | Parameter state for each TG; performance load, apply and save; bank and program select; deferred-action flags in `Process()`; network start-up | Lua (phase H) |
| `dexedadapter.h`, `effect_*`, `arm_*`, Synth_Dexed | — | DSP | **Stays in C++** |
| `config.cpp/.h` | 1290 | `minidexed.ini` | Done (Step 2). Shrinks to the fields that C++ still needs |
| `performanceconfig.cpp/.h` | 1500 | Performance `.ini` load and save; performance and bank directories | Lua (phase B) |
| `sysexfileloader.cpp/.h` | 550 | Scans `sysex/voice/`, loads `.syx` banks, unpacks voices | Lua (phase C) |
| `mididevice.cpp/.h` | 970 | MIDI message dispatch, system CCs, SysEx, MIDI thru, routing to TGs | Lua (phase D) |
| `midikeyboard`, `serialmididevice`, `udpmididevice`, `usbminidexedmidigadget` | 600 | Transports, including USB SysEx reassembly and the serial byte parser | Thin C++ transports feeding a queue. The parsing moves to Lua |
| `pckeyboard.cpp` | 190 | Maps a USB PC keyboard to notes | Lua (phase D). The key-to-note table becomes data |
| `uibuttons.cpp/.h` | 720 | GPIO buttons: click, double-click and long-press detection, plus "MIDI buttons" | Lua (phase E), reading GPIO through a shim |
| `userinterface.cpp/.h` | 540 | Creates the display, maps button and encoder events, formats `DisplayWrite` | Lua (phases E and G). Creating the display stays in C++ as a shim |
| `uimenu.cpp/.h` | 2280 | The menu tree, editors and value formatters | Lua (phase F). This is the largest gain: the menus become data |
| `net/*` | 3000 | FTP, mDNS, AppleMIDI, UDP MIDI | **Protocols stay in C++.** Bring-up and settings move to Lua (phase I) |
| `kernel.cpp`, `main.cpp` | 240 | Boot | C++ keeps hardware construction and the main loop. Lua runs the boot sequence (phase J) |
| `perftimer`, `midipin`, `common.h` | — | Helpers | `midipin` disappears with `uibuttons` |

## 2. Constraints found in the survey

These shape the order of the phases and need answers before Step 4.

### 2.1 Interrupt context (blocking)

Several callbacks that end up in UI and MIDI code run in **interrupt context** today:

- **USB MIDI packets.** `CUSBMIDIDevice::CallPacketHandler` runs from the USB completion
  routine. `CMIDIKeyboard::MIDIPacketHandler` then calls `MIDIMessageHandler` directly, and
  that calls `keydown()` and the other synth methods.
- **The rotary encoder.** `CKY040` is built with the GPIO manager, so it uses GPIO
  interrupts. `EncoderEventHandler` then calls `CUIMenu::EventHandler`, which means the
  whole menu system can run in IRQ context.
- **`uimenu` timers.** Three `StartKernelTimer` callbacks run from the timer IRQ.

The Lua state cannot be entered from an IRQ. It isn't reentrant, and it may allocate or run
the GC. LuaJIT on AArch64 also needs the FPU and SIMD state preserved.

**So the first piece of infrastructure is an event queue.** IRQ handlers and other tasks
push small fixed-size records onto a lock-free single-producer/single-consumer ring (one per
source), and Lua drains them from the main loop on core 0. A record holds a source id, the
MIDI bytes or event code, and a timestamp. Long SysEx goes into a separate byte ring.

Network MIDI (AppleMIDI, UDP) comes from cooperative scheduler tasks. These also go through
the queue, because any shim that yields would otherwise let a second task re-enter Lua.

### 2.2 MIDI latency and main-loop stalls (decided: pure Lua)

Today a note-on reaches Dexed **from the USB IRQ, immediately**, even while the main loop is
blocked (performance load, SD writes, I2C LCD updates). With dispatch in Lua, latency becomes
"time until the main loop next drains the queue".

**Decision:** all MIDI goes through the queue to Lua. Lua drains the queue several times per
loop pass, and slow work (file I/O, LCD) is split into steps or run in coroutines that yield
back to the drain. Phase D0 measures latency (IRQ timestamp to `keydown`) while idle, during
performance loads and during saves. A C++ fast path may be used temporarily if the numbers
are bad, but it is to be removed by the end of Step 4.

**D0 result (QEMU, see notes/build.md):**
* Lua dispatch adds about 0.1 to 0.3 ms.
* Main-loop stalls in C++ add up to 20 ms during a performance load and 45 ms
  during a save, so notes wait that long.
* Pure Lua stays the decision, on one condition: performance load and save
  (and later LCD and other slow work) must not block the drain. When they
  move to Lua (phase H), they run in steps, with `events.drain()` between TGs
  and file chunks. Until then, routing stays off by default.

**D1 result:** all MIDI dispatch for routed devices is in `midi.lua` and
matches C++ exactly over the generated cases. It keeps the C++ handler's
quirks, for step 7 to decide:
* Any CC on the global expression channel sets every TG's expression to its
  value, not just CC 11.
* Bank select on the performance select channel also changes the voice bank
  of the TGs on that channel; only CC 7 is kept from the TGs.
* The TX816 parameter message is recognised by length and byte 3 alone
  (vendor and end byte are not checked); a dump request goes to the first TG
  on the channel, other SysEx to all of them.
* System CCs work only on a channel some TG listens to, and only with 8 TGs
  or more (and only for TGs 1-8).
* Omni Off restores a "previous channel" kept per device in C++ (read with
  `md_midi_prev_channel`); All Notes Off is ignored by omni TGs.
* MIDI buttons get every note and CC on their channel, also those that play.
* A bank bulk upload is checked but not stored.
* A TX816 channel message for TG 9-16 on an 8-TG system is traced by C++ but
  dropped by Lua (the only known difference; not in the tests).

**D2 result:** MIDI thru is back in C++ (it must not wait for the main loop).
Serial MIDI bytes and PC keyboard reports are parsed by Lua
(`midiparse.lua`, `pckeyboard.lua`), matching C++ exactly; parsed messages
go back through the C++ handler for trace and thru. USB SysEx reassembly
stays in C++, since thru needs whole messages. Quirks kept, for step 7:
* Serial parser:
  * system common messages (F1-F6: MTC quarter frame, song position, song
    select, tune request) are dropped, not passed on, not even thru;
  * F9 and FD are not treated as real-time: they cancel the message in
    progress;
  * F0 inside a SysEx is stored as data instead of starting a new SysEx;
  * SysEx and channel messages share one buffer, so a SysEx in the middle of
    a channel message corrupts its status byte;
  * a SysEx ended by a status byte other than F7 is dropped, and that status
    byte is lost too (it does not start a new message);
  * a SysEx longer than 4104 bytes is dropped silently.
* USB (C++ `CMIDIKeyboard`):
  * one SysEx buffer per device, not per cable;
  * a SysEx that starts and ends in its first packet (F0 ... F7 in up to 3
    bytes) is never sent, and blocks until the next status byte;
  * a status byte inside a SysEx drops the SysEx and that message.
* PC keyboard: the map and velocity were hard-coded; they are now
  `pckeyboard.Keys` and `pckeyboard.Velocity`, but there is no setting for
  them yet. Modifier keys are ignored (no octave shift).
* UDP MIDI and RTP-MIDI hand each datagram to the handler as one message,
  even if it holds several (not parsed by Lua yet).
* If Lua stops while parsing, the C++ parser takes over with its old state
  (its last keys or a half message): at most a stray note on or off.

**F result:** the menus are in `menu.lua` (`LuaMenu=1`) and match C++
(display, menu events and synth calls, about 62,000 trace lines). Quirks
kept, for step 7:
* Program up/down meant to skip empty voices but tested for the wrong
  events, so it never does (the Voice menu does skip them).
* Program, bank and TG up/down pick the TG with `(A and B) or C` over menu
  stack entries that are not cleared when menus are left, so after visiting
  TG3 they can still act on TG3 from the main menu.
* The performance bank the menus show starts at 0, not at the loaded bank;
  the bank shortcut in the Load menu stops its search at the performance
  number, not the bank.
* The pan marker is always 13 characters (16 columns) and the TG volume bar
  14, whatever `LCDColumns` is; the master volume bar follows it.
* The performance bank parameter's maximum is 128, one past the last bank.
* Viewing the voice name menu writes the voice name on every event.
* Characters above 126 in a name are stepped as large numbers.
* The Voice menu looped forever (C++ recursed) if every voice was empty;
  Lua stops after one pass over all banks.
* Modulation parameters are not redrawn when MIDI changes them.
* The voice menu's up arrow is always shown.
* Deliberate difference: Lua redraws for changes from outside the menus
  (MIDI, performance loads) once per main-loop pass, not after every
  parameter.

**E result:** the button state machine, MIDI buttons, the button-to-menu
mapping and the encoder are in `buttons.lua` and `ui.lua` (`LuaUI=1`), and
match C++. The menus are still C++ (phase F). Quirks kept, for step 7:
* Button time is counted in steps, one per main-loop pass at least 100 us
  after the last, not in real time. A slow main loop stretches the
  double-click and long-press timeouts.
* The step timer is 16 bits, so a timeout above 6553 ms never ends.
* A MIDI button held past the long-press timeout does nothing, because MIDI
  buttons only have a click.
* With a double click bound, a single click fires only when the double-click
  timeout ends, not on release.
* GPIO buttons share one pin per name list. The defaults put Back, Select,
  Home and the encoder switch all on GPIO 11, told apart by click, double
  click and long press.
* At most 11 GPIO and 11 MIDI buttons, with fixed names and events. The Lua
  version has no limit, but the settings still only name these 11.
* The encoder reboots after 120 s of holding the switch, with no setting.

### 2.3 GC and allocation in the hot path

The MIDI path must not allocate:

- messages reach Lua as FFI pointers or numbers, never as Lua strings;
- handlers are plain functions;
- the GC stays in its normal incremental mode, driven by allocation. An explicit
  `collectgarbage("step")` on every loop pass would keep doing GC work even when
  nothing allocates, so it is added only if D0 shows long pauses.

Pi 1/2 and Zero have no JIT (32-bit builds are interpreter only). The interpreter is
fast enough for MIDI rates, but phase D0 measures that as well.

### 2.4 Multicore

Lua runs on **core 0 only**. Cores 1 to 3 run only audio. The synth API that Lua calls
(section 3) must keep the existing locking (`m_ReverbSpinLock`, and the TG writes that
`m_MIDISpinLock` protects today). No Lua callback is ever invoked from cores 1 to 3.

### 2.5 Kernel size

`build.sh` (used by CI) and `qemu/build.sh` configure Circle with `KERNEL_MAX_SIZE=0x600000`
(6 MB since phase G; it was 4 MB). The image and its static data must fit: `_end - _start`,
checked by the build (`kernelcheck` in `src/Makefile`). The size is recorded at each phase.

**Raising the limit is low risk.** `MEM_KERNEL_END = MEM_KERNEL_START + KERNEL_MAX_SIZE`, and
the stacks, page tables, coherent region and heap are all placed after it, so raising it
costs only that much RAM. The cautions:

- Circle must be rebuilt from clean with the new value (a stale library built with the old
  value would place the stacks wrongly).
- The value must change in both places (`build.sh`, which CI runs, and `qemu/build.sh`, which
  reconfigures Circle when its value differs from the configured one).
- Upstream MiniDexed has already done this once (from Circle's 2 MB default to 4 MB).

**Decision:** built-in modules are embedded as source for now. If space runs short, the
options in order are: compress the embedded sources and inflate at boot (a small inflater
such as `tinf`, about 2 KB of code); stripped bytecode; then raising the limit.

### 2.6 Testing in QEMU (decided: QEMU only until much later)

QEMU (`raspi3b`, 64-bit) has no USB MIDI, GPIO, LCD or encoder. Real-hardware testing comes
much later and will be on a **Pi 4 only**. Until then every phase is tested in QEMU, and the
Pi 4 kernel is only built. Pi 3 and Pi 4 run the same AArch64 code. The differences that
matter are the TG count (8 against 16) and some menu entries, so tests also run with the
Pi 4 TG count forced where possible.

**Injecting events: a command console on the debug UART.** In QEMU the log already goes to
the PL011 UART (`logdev=ttyS1`), and serial MIDI is off. The same UART's receive side becomes
a line-based command console, read by Lua from the main loop. The commands are:

```
midi 90 3c 64          raw MIDI bytes, as if from a MIDI device (umidi1 by default)
midi@serial f0 43 ...  ... from a named device
btn next click         button events: click, dbl, long, down, up
enc cw 3               encoder steps
wait 50                milliseconds (for scripts)
lua <chunk>            run Lua (development only)
```

The same command language is used by scripts on the SD card (`SD:/test/*.cmd`), run at boot
or with `run <file>`. Interactive use is `qemu/run.sh` with stdin; automated tests pipe a
script in.

**Monitoring: tagged trace lines on the same UART.** For example:

```
T synth keydown tg=0 note=60 vel=100
T lcd |TG1          Voice|
T menu select
```

The tracer covers:

- every synth API call (section 3);
- the display output, as the text the LCD would show;
- menu events.

**Equivalence means identical traces.** Two methods are used:

- **On the device:** the same input is run through the C++ path and the Lua path, the two
  call logs are compared, and the result is reported as "N of M match", as in Step 2.
- **On the host:** a script (`tests/run-qemu.sh`) runs a command file against the C++ build
  and the Lua build and diffs the `T` lines.

The audio path is assumed correct. Output is checked only at the synth API boundary.

### 2.7 Other issues

- **Hidden coupling between enums and menu tables.** The `TParameter` and `TTGParameter`
  enums must match the order of the menu tables ("Must match the order in
  CUIMenu::TParameter"). The Lua version uses names, which removes this coupling. The traces
  log names as well, so they can be compared.
- **Divergence from upstream.** Each phase deletes C++ that upstream MiniDexed keeps
  changing, so merging upstream fixes will turn into porting them. It would help to note the
  upstream commit each phase is based on.
- **32-bit equivalence** for Step 2 has not been verified. Testing targets the Pi 4, so this
  has low priority; QEMU `raspi2b` could do it later.

## 3. Target architecture

```
 IRQ / tasks                    core 0 main loop                    cores 1-3
 ───────────                    ────────────────                    ─────────
 USB MIDI ──┐                   ┌─ C++: poll transports,
 serial   ──┤ SPSC event        │        LCD flush, USB PnP
 UDP/Apple──┤ queues ────────▶  ├─ Lua: events.drain()  ──▶ synth API ──▶ Dexed TGs
 encoder  ──┤                   │       timers, menus,      (extern "C",   mixer, reverb
 GPIO poll──┘                   │       performances         FFI)          (audio)
                                └─ Lua: gc step
```

### Synth API (`src/synthapi.h`, `extern "C"`, declared to FFI via `ffi.cdef`)

This is the whole surface that Lua uses to make sound. It is flat, takes numbers only, and
needs no C++ objects:

- **Notes:** `md_keydown(tg, note, vel)`, `md_keyup(tg, note)`, `md_sustain(tg, on)`,
  `md_sostenuto`, `md_hold`, `md_panic(tg)`, `md_notes_off(tg)`.
- **Controllers:** `md_pitchbend(tg, v)`, `md_modwheel`, `md_breath`, `md_foot`,
  `md_aftertouch`, `md_controllers_refresh(tg)`.
- **TG parameters:** `md_tg_set(tg, param_id, value)` and `md_tg_get`, where `param_id` is a
  stable enum. This covers volume, pan, detune, cutoff, resonance, reverb send, pitch bend
  range and step, portamento, mono, and the modulation ranges and targets.
- **Voice:** `md_voice_load(tg, const uint8_t *data156)`, `md_voice_get(tg, uint8_t *out)`,
  `md_voice_param_set(tg, offset, value)` and `md_voice_param_get`, `md_op_mask(tg, mask)`,
  `md_sysex_check(tg, p, n)`.
- **Global:** `md_fx_set(param_id, value)` for the compressor and reverb,
  `md_master_volume(float)`, `md_tg_count()`, and `md_platform()` for limits.

### Hardware shims

Each shim is generic: it is defined by function, not by MiniDexed concepts.

- **Event queue:** `ev_pop(ev *out)` returns 0 or 1, and `ev_sysex_read(buf, n)`.
- **MIDI out:** `midi_send(device_id, const uint8_t *p, n, cable)`, `midi_device_name(id)`.
- **GPIO:** `gpio_read(pin)`, `gpio_write(pin, v)` and `gpio_mode(pin, mode)`. Buttons are
  then polled from Lua; debouncing happens at main-loop rate, as it does today.
- **Display:** `lcd_write(const char *s, n)` and `lcd_info()` for the column and row count.
  The display is still created in C++ from config, because the drivers come from Circle.
- **Files:** Lua `io` already works through FatFs (Step 1). Directory listing needs
  `fs_opendir`/`fs_readdir`/`fs_closedir`, plus `fs_unlink` and `fs_mkdir`.
- **Time:** `clock_us()`, plus timers as a Lua-side scheduler driven from the main loop. This
  removes the IRQ kernel timers in `uimenu`.

### Lua module layout (`src/lua/`)

- **`main.lua`:** boot sequence and main-loop `tick()`.
- **`events.lua`:** drains the queues and dispatches to registered handlers. This is the hook
  system that Step 5 builds on: `events.on("midi", fn, priority)`, `events.on("button", …)`.
- **`synth.lua`:** wraps the synth API and owns the state of each TG (what `m_nVolume[]` and
  the other arrays hold today).
- **`midi.lua`:** parsing, routing, system CCs, SysEx, thru, and `pckeyboard` as data.
- **`perf.lua`:** performance files, banks, load, apply and save. It reuses `properties.lua`
  plus a writer.
- **`voices.lua`:** scans and loads voice banks, keeping them in FFI `uint8_t` buffers, not
  Lua strings.
- **`ui/buttons.lua`, `ui/menu.lua`, `ui/menus.lua`, `ui/display.lua`:** the menu engine;
  menu definitions as plain tables; formatters.
- **`net.lua`:** network start-up and settings.

## 4. Phases

Each phase ends with the C++ and Lua versions running side by side, plus a reported
equivalence result. Then I stop and report. The C++ original is deleted only in Step 4
(cleanup), so every phase can be reverted by switching back to the C++ path.

### Phase A: infrastructure (no behaviour change)

1. **Main-loop hook.** `main.lua` `tick()` is called once per main-loop pass
   (`CKernel::Run`).
2. **Serial console** (2.6). The C++ side reads the debug UART without blocking and hands the
   bytes to Lua. `console.lua` parses commands; scripts are read from `SD:/test/*.cmd`. A
   `boot.cmd` script runs automatically if present.
3. **Trace output.** `trace.lua` writes `T ...` lines, and each category can be switched on
   and off from the console or the config.
4. **Event queue** (2.1), filled from the USB MIDI, serial and network sources and from the
   console. In this phase every event is **also** still dispatched the old way. Lua only
   counts and logs, which proves that no events are lost.
5. **Synth API** (`synthapi.h`/`.cpp`), built on the existing `CMiniDexed` methods. A tracer
   logs every call, so `T synth ...` lines come from the C++ path as well. MIDI injected
   from the console reaches the existing C++ `MIDIMessageHandler` through a virtual device
   named `console`. That gives the C++ reference traces that phase D compares against.
6. **The `lfs` shim and inspect.lua** (section 6).
7. **`tests/run-qemu.sh`:** builds the SD image, pipes a command file into QEMU, collects
   the `T` lines and diffs them against an expected file or against another run.

**Test:** QEMU boots, and an injected MIDI script produces the expected `T synth` lines
through the existing C++ path. The old behaviour is otherwise unchanged.

### Phase B: performance files (`performanceconfig`)

- **Load:** per-TG keys via `properties.lua`. Compared field by field against
  `CPerformanceConfig::Load`, as in Step 2, over a generated set of test performances plus
  the shipped `performance.ini`.
- **Save:** a Lua writer. Compared **byte for byte** with what the C++ `Save` writes.
- **Directories:** listing, banks, naming, new and delete. This uses the directory shims.
  The test compares the bank and performance lists over a generated `performance/` tree.

Phase B has the lowest risk, it is self-contained, and it builds the file shims.

### Phase C: voice banks (`sysexfileloader`)

Directory scan and `.syx` parsing, including headerless banks, subdirectories and the
MSB/LSB bank numbering. Voices are unpacked into FFI buffers.

**Test:** bank names, voice names and a checksum of every unpacked voice match C++ for a
generated `sysex/voice/` tree, including malformed files.

### Phase D: MIDI

1. **D0, latency measurement (the go/no-go for 2.2):** Lua handles note-on/off for one
   transport behind a config switch. Measure the time from the IRQ timestamp to `keydown`
   while idle, during a performance load and during saves.
2. **D1, full dispatch:** channel messages, system CCs, performance-select channel, master
   volume SysEx, TX816 SysEx, voice dump requests, MIDI thru and MIDI buttons. The parsing
   in `serialmididevice` and the SysEx reassembly in `midikeyboard` stay in C++ until D2.
3. **D2, transport parsing in Lua:** the serial running-status parser and the PC keyboard
   map. The transports become just "bytes in, bytes out".

**Test:** replay MIDI files through both paths into the synth API tracer. The two call logs
must be identical. The test files cover every message type, SysEx of every length and
fragmentation, running status, and the thru and channel edge cases.

### Phase E: inputs (`uibuttons`, encoder, event mapping in `userinterface`)

- GPIO buttons are polled from Lua, with the click, double-click and long-press state
  machine.
- Encoder events (still from `CKY040`'s IRQ) go to the queue.
- The mapping from buttons to menu events becomes data in config.

**Test:** replay scripts of button and encoder events through both paths into a trace of
menu events. Real hardware is needed for the encoder.

### Phase F: menus (`uimenu`)

The largest phase. Menu definitions become Lua tables, with one engine for navigation,
editing and shortcuts, and formatters for each parameter. The timers move to the Lua
scheduler.

**Test:** replay the same event scripts and compare the display traces exactly. The scripts
cover:

- every menu;
- edits at the limits of each value;
- TG shortcuts and program, bank and TG up/down;
- performance load, save and delete;
- text entry.

Run with 1, 8 and 16 TGs.

### Phase G: display and user interface glue

`DisplayWrite` formatting and the boot messages move to Lua; display creation stays in C++.

**Test:** display traces, as in phase F.

**Result (done).** `lua/display.lua`: `display.write` (the menus' two-line layout),
`display.boot` (called from C++ by `CLuaAPI::CallHook` once the display exists) and
`display.raw`, all through the generic `md_lcd_write`. `test display` checks the
formatter against C++ on 20,000 generated writes at 1–40 columns, and the menu test
compares the bytes sent to the display (`display` trace). The IP address screen stays in
C++ until phase I.

### Phase H: control layer of `CMiniDexed`

- The parameter state of each TG and the global parameters move to `synth.lua`.
- `LoadPerformanceParameters` and the bank and program selection logic move to Lua.
- The deferred-action flags in `Process()` (`m_bSetNewPerformance` and the rest) become Lua
  coroutines.
- `synthapi.cpp` then calls `CDexedAdapter`, the mixer and the reverb directly, and most of
  `minidexed.cpp` can be deleted.

**Test:** the synth API trace during a scripted session (MIDI plus UI) is identical before
and after, and so is the audio in QEMU: render to the null sound device and compare
checksums.

**H1 result (performances).** `lua/performance.lua` owns the performances when
`LuaPerformance=1` (or `perf on`): CPerformanceConfig's run-time state and the requests
`Process()` deferred, as coroutines in steps between which MIDI is handled. C++ requests
reach it as `MD_EV_PERF` events. The menu and MIDI tests match C++ (traces and the SD
card's performance files), and in QEMU the longest stall during loads and saves fell from
29 and 48 ms to 11 and 21 ms.

**H2 result (TG state, LuaSynth).** `lua/synth.lua` keeps the TG and global
state and is the only way the other modules change or read it; `LuaSynth=1`
(or `synth on`) has Lua run everything. Every state change in the menu and
MIDI tests is checked against C++'s copy, and traces and performance files
still match.

**H3 result (voice banks, start-up).** `synth.lua` owns the voice banks and
does bank select and program change; with `LuaSynth=1`, `main.lua` loads the
banks and applies the start-up performance, with C++ taking over if Lua
fails. The state after a LuaSynth start matches a C++ start for three
start-up performances, and the menu and MIDI tests pass after one.

### Phase I: network bring-up

`InitNetwork`/`UpdateNetwork` and the service settings move to Lua. The protocols stay in
C++ with a start/stop shim.

**Test:** real hardware (Wi-Fi and Ethernet), plus QEMU with user networking if it can be
made to work.

**Done.** With `LuaSynth`, `lua/net.lua` makes the decisions, and C++ takes the steps
(`CMiniDexed::Net*`, `md_net_*`). For seven network setups, QEMU's USB network device gives
the same `net` trace lines and the same last screen after a C++ start and a LuaSynth start.
That includes the link going down and coming back, forced from the console. Stock QEMU does
not deliver received frames to Circle, so the protocols are untested here. Wi-Fi and
Ethernet on hardware are still to check.

### Phase J: boot

`main.lua` runs the whole start-up sequence: config, then synth, then performance, then UI.
`kernel.cpp` constructs the hardware objects and calls Lua.

**Done.** `main.boot` is an ordered list of steps. With `LuaSynth`, `synth.boot` sets the
whole start-up state from `synth.defaults`. After a C++ start and a LuaSynth start, every
parameter, voice and engine setting matches, for three start-up performances. The
configuration is still read by C++ (through `config.lua`) before the hardware is made, as the
hardware needs it.

### Then Step 4 (cleanup)

- Delete each C++ original and its shadow comparison.
- Shrink `CConfig` to what C++ still needs: sample rate, chunk size, sound device, TG count,
  and display and encoder pins.
- Remove `midipin` and the dead enums.

## 5. Order and dependencies

```
A ─┬─ B ── C ──────────────┐
   └─ D0 ─ D1 ─ D2 ─┐      │
                    E ─ F ─ G ─ H ─ I ─ J ─ Step 4
```

- B and C come first because they are low-risk and build the file shims.
- D0 runs early, in parallel with them, because its result decides the MIDI architecture
  (2.2).
- E to G depend on the synth API and the hook system.
- H must come after the UI and MIDI phases, because both of them call into `CMiniDexed`.

## 6. Third-party Lua libraries

LuaJIT is Lua 5.1 with FFI, `bit` and some 5.2 extensions. There is no `string.pack`, no
`utf8`, no `lfs`, and no C modules can be loaded (`package.cpath` is empty; C libraries would
have to be linked into the kernel). What each candidate would give us:

| Library | What it is | Verdict |
|---|---|---|
| **lfs API over FatFs** (written by us, about 100 lines of FFI) | `lfs.dir`, `attributes`, `mkdir`, `rmdir`, plus `os.remove`/`os.rename` | **Include (phase A).** Needed for performance and voice-bank directories anyway. Following the standard `lfs` API means other libraries (Penlight's `pl.path`/`pl.dir`) work unchanged |
| **inspect.lua** (kikito, MIT, one file) | Readable dump of any table | **Include (phase A).** For debugging over serial and the `lua` console command |
| **serpent** (pkulchenko, MIT, one file) | Serialise and deserialise Lua tables, with sandboxed loading | **Include when Step 6 starts.** Lua-format config and performances, and saved state |
| **Penlight** (MIT, about 40 pure-Lua modules) | Classes, lists, `stringx`, `tablex`, path, pretty-printing | **Not yet.** Large, and the modules depend on each other. Most of what we need is a few lines each. With the `lfs` shim it would work unchanged, so individual modules can be added later if a real need appears |
| **LPeg** (C) | PEG parsing | **No.** It would have to be compiled into the kernel. The ini parser must copy Circle's quirks byte for byte (a hand-written state machine is clearer for that), and MIDI and `.syx` files are binary |
| **LPegLJ** (pure LuaJIT) | LPeg reimplemented in pure LuaJIT | **Not now.** Large and slow. The option if grammar parsing is ever needed (for example a text format for patches) |
| **vstruct** (pure Lua) | Binary pack and unpack from format strings | **No.** FFI structs and `bit` cover `.syx` and SysEx parsing, are faster and need no copying |
| **Lua Fun / luafun** (MIT) | Functional iterators tuned for the JIT | **No.** Its speed depends on the JIT (the 32-bit builds have none), the hot paths must not allocate anyway, and plain loops are easier for users to read and modify |

Third-party files go in `src/lua/3rdparty/`. They are embedded under their usual module name
(`require "inspect"`), and each file keeps its licence header and records the upstream
version it came from.

## 7. Decisions taken

1. **MIDI:** all MIDI through Lua. Any C++ fast path is temporary and is removed by the end
   of Step 4.
2. **Kernel size:** embed source for now. If space runs short: compress and inflate at boot,
   then bytecode, then raise the limit.
3. **Testing:** QEMU only (`raspi3b`), with input injected and output monitored over the
   serial console. Real-hardware checks come much later and on a Pi 4 only. The audio path
   is assumed correct.
4. **Libraries:** an `lfs` shim and inspect.lua now, serpent for Step 6, and the rest only
   if a need appears.
