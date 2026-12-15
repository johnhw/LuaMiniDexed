# Hardware test pass: Pi 4 (2026-12-13/14)

A thorough pass on the real Pi 4 (192.168.1.233), run unattended overnight. What it can
reach: FTP and telnet over Wi-Fi, and the Pi's UART through a Debug Probe on the host's
COM3, carrying serial MIDI (`tools/serialmidi.py`). Nobody can press a button, power-cycle
the Pi or listen, so audio quality is out of scope; what the engine reports (chunk times,
voices, faults) is in.

## Rules for running unattended

The Pi must still be reachable in the morning:

- Never touch `wpa_supplicant.conf`, `firmware/`, `config.txt` or `cmdline.txt`, or the
  network settings in `minidexed.lua`. Settings changed for a test are made from the
  card's own file and put back.
- A kernel goes on the card only after the QEMU suite has passed with it.
- Tests that could stop the boot (broken settings, modules, startup scripts) are tried in
  QEMU first, and run on the Pi only if they come back up there with the network. They
  run last.
- The hardware watchdog (15 s) stays on: a hang outside Lua restarts the Pi.
- Before each risky step, check the Pi answers; after it, wait up to 3 min for it to come
  back. If it does not, stop: nothing else can be done until the morning.
- FTP: `tools/deploy.py` (closes without QUIT); a QUIT reboots the Pi, as it should.
- One telnet client at a time (the console takes one).

## The wishlist

Risk: **L** cannot stop the Pi; **M** can reboot it (watchdog), comes back; **H** could
stop the boot (QEMU first).

### A. Baseline: hardware behaves as QEMU does

| ID | Test | Risk |
|---|---|---|
| A1 | Boot: time to Lua and to the network; the log has no warnings or faults | L |
| A2 | Every in-kernel test (`tests/lua/*`) on the Pi: hashes match QEMU's | L |
| A3 | The smoke and queue command files: traces match QEMU's | L |
| A4 | The JIT on, memory, temperature, clock; `faults` empty after all of it | L |

### B. Serial MIDI in, on the real UART

| ID | Test | Risk |
|---|---|---|
| B1 | Every channel message (note on/off, poly and channel pressure, CC, PC, pitch bend) on all 16 channels: the trace has each one, as sent | L |
| B2 | Running status; real-time bytes (clock, active sensing) inside messages and inside SysEx | L |
| B3 | SysEx: short, a 4104-byte DX7 bank; cut off (F0 ... then a status byte); a stray F7; data bytes with no status | L |
| B4 | A flood at full wire speed (31250 baud) for a minute: no message lost or garbled, no note left sounding | L |
| B5 | A Lua script loaded, answered and unloaded over serial SysEx; bad checksum, too big, wrong order | L |
| B6 | The SysEx reset (and reset safe): Lua comes back, MIDI still works | M |
| B7 | Panic: CC 120/123 and System Reset (FF) with notes held, and with a failing MIDI hook | L |
| B8 | MIDI clock in: tempo follows 24 ppqn; start, stop, continue; the clock stopping | L |
| B9 | Program and bank changes, fast, with notes held; out of range | L |
| B10 | Hot-plugging: nothing to test without hands (noted only) | - |

### C. Lua robustness (Step 8)

| ID | Test | Risk |
|---|---|---|
| C1 | A MIDI hook that raises: notes still pass. One that loops: the watchdog stops it, notes still pass | M |
| C2 | A scheduled task and a tick hook that raise; one that loops | M |
| C3 | Modulation: a source that raises or loops; more targets than curve slots (16) | M |
| C4 | Memory: a script that takes memory fast; Lua's limit reached; the rest goes on | M |
| C5 | `reset` 20 times in a row, `reset safe`: memory back where it was, MIDI works | M |
| C6 | Scripts that fail to load; one that loads, then is unloaded mid-task | L |
| C7 | Console Lua that hangs, that errors, that returns huge output | M |

### D. Console and network

| ID | Test | Risk |
|---|---|---|
| D1 | Telnet: a line over 255 characters (known: cut short silently), control bytes, binary junk, 10 KB at once, a disconnect mid-command, a second client, 100 connections in a row | L |
| D2 | FTP: missing files and folders, `..` in paths, a 10 MB file up and down (checksum), delete, rename, many transfers in a row, transfers while notes play | L |
| D3 | The log level and `log save` while busy | L |

### E. Performances and settings

| ID | Test | Risk |
|---|---|---|
| E1 | Load every performance on the card: no faults; how long each takes | L |
| E2 | Save a performance, load it back, compare | L |
| E3 | Settings changed live from the console, bad values included | L |
| E4 | Every voice bank through bank select and program change | L |

### F. The audio engine under load

| ID | Test | Risk |
|---|---|---|
| F1 | CPU headroom: every TG at full polyphony, every effect on (`tests/hw/load.lua`): the longest audio chunk against its time | M |
| F2 | More notes than voices: stealing, and no note left on afterwards | L |
| F3 | Modulation at 16 targets with notes playing: the chunk times | L |

### G. Soak (overnight)

| ID | Test | Risk |
|---|---|---|
| G1 | Hours of random MIDI over the UART (notes, CC, pitch bend, the odd program change and SysEx) with drift modulation on; every few minutes over telnet: faults, memory, main-loop gaps, voices, temperature. Logged; stopped at the first failure | M |

### H. Boot fallbacks (last, QEMU first)

| ID | Test | Risk |
|---|---|---|
| H1 | A broken module on the card (`SD:/lua/NAME.lua`): the built-in one is used | H |
| H2 | A broken `startup.lua`, and a script in `SD:/lua/scripts/` that fails | H |
| H3 | A broken `minidexed.lua`: the last good copy is used, network included | H |

## Results

Kernel: 22aed9e at first; from 211a4ba for the later tests; f555d26 (all the fixes below)
at the end, with the hardware suite run again on it (as before: 30 of 35).

### Bugs found and fixed

| Found by | Bug | Commit |
|---|---|---|
| B3 | A stray F7 (no SysEx to end) did not cancel running status: the data after it played as the last status | 238a18d |
| D1 | Telnet lines over 255 characters were cut short and run; the console's last lines before a reboot never got out | 569b43f |
| C2 | A tick hook taking 400 ms a pass (under the 1 s watchdog) made every note late, so skipped: silence, and the console stopped answering, until the script went. Now a script's handler too slow (>100 ms) 3 times running is removed, as a failing one is | 44872cb |
| D2 | FTP cut every command 2 bytes short whatever arrived: a 1-byte packet wrote before the buffer | 211a4ba |
| A2 | The hardware tests over telnet all failed: the run looked for serial-only log lines; a Pi that booted just before passed as rebooted; the card's settings were put back while the Pi rebooted (quietly failing) | f397311 |
| A2 | `test perf` (15.4 s of card work with the Lua watchdog off) restarted the Pi when it went past the hardware watchdog's 15 s, as it did soon after boot. Lua's watchdog kick (around each card access) now kicks the hardware one too | 7f2af3b |
| C4 | A script filling Lua's memory (852 MB, within its limit) left C++ 2.6 MB of heap: the kernel stopped, the hardware watchdog restarted the Pi. Freed blocks wait in the heap's size lists, so the limit did not protect C++. Now a block taking the heap's untouched space below 32 MB is refused; and as a Lua reset after that finds little memory (modules failed to load; a first try at the fix made LuaJIT panic in the new state), the full reset restarts the Pi instead | 7f2af3b |
| D2 | FTP uploads written as they came (1.5 KB, partial sectors): 350–560 main-loop stalls over 5 ms for 5 MB. Now 32 KB blocks: 161; a short write (card full) fails the upload | 77ab084 |
| D2 | FTP downloads whose last TCP segment was 1 byte (1 or 1461 bytes, ...) never finished: Circle's TCP took a 1-byte ACK for the SYN's | f555d26 |
| D2 | FTP uploads still stalled the main loop (1.56 s gaps): the SD driver busy-waited. Circle's NO_BUSY_WAIT: gaps 286 µs at most | f555d26 |

All verified on the Pi after deploying 211a4ba: a 1100-character line is refused ("line too
long: not run"); `90 41 5A F7 43 50` plays only the note; the console's `> reboot` line is
seen before the Pi goes; FTP answers a lone LF and a command sent without CR LF.

### By test

- **A1** Lua main at 0.72 s, the performance applied at 0.94 s, USB at 2.16 s. One main-loop
  pass of 1.1 s since boot (USB starting, it seems); not seen again later.
- **A4** JIT on; 64–65 °C at 1500 MHz throughout; faults empty (bar deliberate ones).
- **B1** PASS: 112 messages on 16 channels, exact. **B2** PASS.
- **B3** a 4104-byte bank saved as bank 9; cut-off and unterminated SysEx dropped and the
  next notes play; a 20 KB SysEx dropped quietly. Stray F7: bug, fixed. Minor: `F0 F7` logs
  "vendor not Yamaha" once per TG.
- **B4** PASS: 108,418 messages in 131 s, none lost; note latency mean 54 µs, max 1.2 ms;
  longest audio chunk 568 µs.
- **B5** PASS: every script SysEx case. **B6** PASS: reset, reset safe, SysEx reboot (back in
  about 10 s).
- **B7** CC 120 works; CC 123 is ignored by omni TGs (as the MIDI spec says, deliberate).
  System Reset (FF) clears the voices but leaves a misbehaving script loaded.
- **B8** PASS: tempo follows the clock (120, 89.8, 140.1); start/stop/continue. When the
  clock stops the tempo falls back to the internal 120 bpm.
- **B9** PASS; a burst of 300 program changes delays notes by up to 24 ms.
- **C1–C3** hooks, tasks and sources that raise or loop are stopped and notes go on. A
  `midi.in` hook that mangles every message blocks the notes with nothing logged (it does
  not fail). More modulation targets than curve slots logs 40 "no free curve" lines.
- **C5** PASS: 20 resets: the heap free exactly as before (936,339 bytes); MIDI works.
- **D1** PASS (after the fix): a second client is accepted but gets nothing (the first is
  unaffected); 100 quick connections, 55 refused, fine after; junk, 600 lines at once (all
  run), disconnects mid-command.
- **D2** missing files and folders, `..` above `/`, a 300-character name: refused cleanly.
  10 MB up (340 KB/s) and down (1.4 MB/s), identical. 200 small files up and deleted in 7 s.
  One session at a time (a second gets 421). **Finding:** an upload holds up the main loop:
  gaps up to 660 ms (350–560 gaps over 5 ms for 5 MB); notes during one arrive late
  (mean 4 ms, max 345 ms). Downloads are fine (max gap 8 ms). The SD card write path
  (FatFs, in the main loop's core), not Lua.
- **E1** all 492 performances in 8 banks loaded in 176 s; no faults; longest step 38 ms
  (reading a chunk); main-loop gap 266 µs. The card's deliberately broken files are
  reported, not fatal.
- **E3** 100 settings (network, pins, display and the like left out) each given 15 bad
  values (NaN, ±inf, huge, strings, tables, a 5000-character string): 1177 refused,
  323 accepted (clamped or valid), 0 threw; the network stayed up.
- **A2/A3** (after f397311, 7f2af3b): 30 of 35 tests match QEMU's hashes, smoke and queue
  traces included. The others depend on the card, not the code: `config` and
  `configlua` read the card's own `minidexed.lua`; `voices` and `voiceguard` see
  `23_hidden.syx` (FTP cannot set the hidden attribute make-sd.sh sets); `perf`'s
  listing has the files earlier runs saved (it passes).
- **C4** (after 7f2af3b): Lua filled in 16 MB blocks stops at 835 MB with 36 MB of heap
  left; then (a tick fails) "Lua ran out of memory: the Pi restarts instead": back and
  playing in 10 s, the heap whole.
- **C7** PASS: console Lua that hangs (stopped at 1 s), errors with a table, nil or a
  failing `__tostring`, overflows the stack, yields at the top, returns 2 MB, prints
  100,000 lines: the console answers after each; notes play.
- **F2** PASS: 60 notes on TGs of 32 voices: stolen, none left down after release.
- **F3** 16 curves (8 targets on 2 TGs, smooth LFOs) with 128 voices sounding: longest
  audio chunk 484 µs (466 without); main-loop gap 179 µs.
- **Main-loop profile** (each step timed on the Pi): every Lua step 1.4–2.2 µs a pass
  (timer included), Lua's whole tick about 15 µs of a 113 µs pass; the rest is C++
  (6 scheduler yields a pass for the network tasks). Note latency mean 23–54 µs. Nothing
  worth changing.
- **FTP downloads whose last TCP segment is 1 byte** (files of 1 or 1461 bytes, ...)
  never finished (the client timed out; the server after 60 s). Circle's TCP
  (lib/net/tcpconnection.cpp, Established state) did not count an ACK of exactly 1 byte,
  meant for the SYN's. Fixed (src/patches/circle-tcp-ack.diff): only an ACK covering the
  SYN. On the Pi: 0, 1, 2, 1459–1462, 2920, 2921, 32769, 100000, 1000003 bytes all round
  trip.
- **FTP uploads stalled the main loop** (even with 32 KB writes: longest gap 1.56 s, 162
  over 5 ms for 5 MB; notes up to 6 ms late). Circle's `NO_BUSY_WAIT` (the SD and USB
  drivers yield while a transfer completes; FatFs's lock becomes a scheduler mutex) is now
  on (build.sh, qemu/build.sh). On the Pi, the same 5 MB: longest gap 286 µs, none over
  5 ms, notes max 163 µs late; and 432 KB/s, not 298. QEMU suite: all passed.
- **G1** PASS: 6 h 44 min (stopped early, for the fixes below) of random MIDI over the
  UART (notes, CC, pitch bend, program changes, SysEx) with a drift script loaded by
  SysEx; 77 checks over telnet. 319,081 events, none dropped; no faults, no reboot (uptime
  24,216 s at the end). Lua memory 2.3–4.1 MB, not growing; note latency mean 24–28 µs,
  max 531 µs; longest main-loop gap 2.9 ms, none over 5 ms; longest audio chunk 566 µs;
  63–67 °C at 1500 MHz.
- **H3** (QEMU): a `minidexed.lua` with a syntax error: logged, the last good copy used
  (its own values, not defaults).

### The open findings, afterwards

Fixed after the pass and checked on the Pi (QEMU suite first):

- **B3** A SysEx no TG takes is logged once: `F0 F7` gives "SysEx refused: vendor not
  Yamaha (4 TGs)". Another vendor's 5-byte message (`F0 41 10 00 F7`) was answered with
  a DX7 voice dump, taken for a dump request: now only `F0 43 ...` is one.
- **C3** More modulation targets than curve slots: one line ("no free curve for X and N
  more targets").
- **D1** A second telnet client is told "MiniDexed console: busy (another client has it)"
  and closed; the log says so; the first goes on.
- **C1** A hook (`midi.in` or a per-type one) that leaves bytes that are not a message
  (a data byte over 127, a status without its bytes) is undone and reported as a fault
  (rate limited): the mangling script's notes all play.
- **B7** System Reset (FF) also puts the scripts back as at boot (`scripts.reset`): one
  loaded over SysEx since is unloaded, the card's are loaded again.
- **B9** Not reproduced on f555d26 (three runs: notes at most 163, 133, 505 µs late). The
  24 ms was the first read of each voice bank from the card (banks load when first
  asked for, to keep boot fast); no change.

### The card afterwards

The real voice banks and `test/` files are back where they were. The files the tests put
in `sysex/voice/` and `test/` (and bank 9 saved by B3) are in `/SD/test-files/`. The
suite's `lua/tests/`, `test/` data and the extra `performance/` files are left as they
are (a later hardware run needs them).

## Release check (2026-12-14, dc93a3a, before lua-1.0)

A short pass, not a soak (G1 had just run). Kernel 80FD5C56 on the Pi 4.

- **A1** Boot: Lua main at 0.33 s, the network up at 9.5 s; no warnings beyond the card's
  own test files (`sysex/voice/a`, `40_dir.syx`, duplicate bank numbers).
- **A2/A3** 29 of 35 match QEMU. The six that differ depend on the card: `config`,
  `configlua`, `voices`, `voiceguard`, `perf` (as before) and `patch`, whose hash holds
  bank 1's voice names (the card's real `rom3a`, QEMU's `0001_Normal.syx`). Each passes
  its own checks. (The card's `lua/tests/` had the last pass's copies, calling names
  since renamed: copy `tests/lua/` there first, now in `notes/releasing.md`.)
- **B1/B7** Serial MIDI: notes, CC, pitch bend and PC traced as sent; note latency mean
  62 µs, max 87 µs. System Reset (FF) with 12 voices down: none afterwards.
- **B5** A script over SysEx that adds a console command, a hook and a timed task: all
  three gone when it is unloaded over SysEx.
- New API: `synth.voice_set`/`voice_get` (`op3.level`), `targets.find` (`tg2.detune`,
  `tg1.op3.level`, `sound.master_volume`; an unknown path explained), a modulation route,
  performance loads, the menus by events and encoder (LCD trace as QEMU's).
- **F1** `tests/hw/load.sh`: 16 TGs × 32 notes, every effect: longest chunk 1247 µs of
  2666 (47%); LOAD TEST PASSED. Faults empty throughout.

## Release check (2026-12-15, c8bab37 on main, after merging waveforms)

QEMU suite: ALL PASSED (6 min 43 s). `test config`'s hash changed only by the five
settings added since it was set (checked: without them, the old hash). Host tests: all hold,
the waves, tx81z and logwaves ones run in the build clone (they need Synth_Dexed). Kernel
build 6CC24B65 on the Pi 4.

- **A1** Boot: Lua main at 0.73 s, the performance applied at 0.97 s, the network at 10.0 s.
  The one warning is FTP's default password (intended). JIT on, faults empty.
- **A2/A3** 32 of 38 match QEMU (smoke, queue, learn, waves, wavetables, opstore, opext
  ... included). The six that differ depend on the card, as before (`config`,
  `configlua`, `voices`, `voiceguard`, `patch`, `perffile`, the renamed `perf`); each
  passes its own checks. `settings` matched but was counted as failed: it raises an
  error on purpose, and run-hw.sh's list of such tests lacked it (fixed).
- **F1** `tests/hw/load.sh`, 16 TGs x 32 notes, every effect: longest chunk 1382 us of
  2666 (52%, plate); Dattorro 1234 us, and with its tank modulation at 8 and low cut on
  1232 us: the ambient extras cost nothing measurable. LOAD TEST PASSED. (The new step
  sets them on the `dattorro` effect.)
- **MIDI learn over serial MIDI (COM3):** learn mode on TG1 Cutoff, CC21 learnt; on
  Resonance, CC21 (mapped) and CC22 (free) moved together: CC22 learnt, CC21 left as
  it was; with learn mode off CC21 = 64 set the cutoff to 50, CC22 = 127 the resonance
  to 99. Mappings forgotten and `midi-learn.lua` removed afterwards.
- **B5** A script (transpose.lua) loaded and unloaded by its SysEx messages, given as
  from ttyS1 by the console's `sysex` (COM3 had stopped answering, below): its three
  hooks and menu item there, then gone; faults empty.
- **B7/C5** 12 voices down with sustain: System Reset (FF) leaves none; CC 120 none; a
  full reset is done in 0.34 s and notes play after it.
- **E1** Every performance on the card (376 in 8 banks, the card's broken test files
  skipped) loaded in 30 s, no faults; longest load 120 ms.
- **Host side:** the Debug Probe's COM3 stopped opening (Windows' driver hung in a
  serial bridge's write; the process could not be killed). It needs unplugging; serial
  MIDI had worked before (notes, CCs and learn above).
