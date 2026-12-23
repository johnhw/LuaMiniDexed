# Testing

`tests/README.md` says how to run the QEMU suite and the host tests. This file covers
the approach, the hardware tests, and what has and has not been tested.

## The approach

- **Equivalence first.** Every piece moved from C++ to Lua was checked against the C++
  it replaced, with generated test cases (`tests/gen-*-tests.py`), edge cases included.
  The outputs recorded then are the frozen expected outputs in `tests/expected/`: the
  `trace:` lines of a run, or an in-kernel test's hash.
- **A frozen output changes only on purpose.** When a change is meant to alter one,
  check that the difference is that change and nothing else (for a hash, by running the
  test with the change taken out and getting the old hash), then re-freeze it and say why
  in the commit. Adding a setting changes `test config`'s hash, for example.
- **Before each commit, test what it touches:** the host tests, the QEMU tests and the
  hardware tests that cover the change. Run the whole QEMU suite (`qemu/build.sh &&
  qemu/make-sd.sh && tests/run-all.sh`, ends with `ALL PASSED`) and the whole hardware
  suite only before a release, or for a change likely to have wide effects (a bug hunt's
  fixes, a merge of a big branch): they take too long for every commit. The host tests
  run in a Linux build clone (`build.md`): `tests/host/run.sh`, which ends with a summary
  and fails if any failed. A test it reports as skipped did not run (the Synth_Dexed
  submodule is not checked out there).
- **QEMU runs must end.** Each run stops at its `quit`, or is killed at its time limit
  (`qemu/run.sh -t`). Never `pkill -f` a pattern that matches your own shell; never run
  another QEMU, `make-sd.sh` or build in a clone while its suite runs. Run the suite on
  an idle host: QEMU under load can trip the real-time Lua watchdog.

## Host tests (`tests/host/`)

The list, and what each checks, is in `tests/README.md` (Host tests).

## Hardware tests (a Pi 4)

The tools reach the Pi over the network: set `network.ftp = true` and
`network.telnet = true`, and `MINIDEXED_IP`. Three things to know:
- FTP's `SITE REBOOT` reboots the Pi (`tools/deploy.py reboot`); `QUIT` and `BYE` only
  close. **But a kernel from before the review of 23 December 2026 reboots on `QUIT` and
  `BYE`** (such a kernel answers 502 to `SITE X`, a newer one 501). Until a Pi (.233, say)
  is known to run a newer kernel, close the connection without `QUIT`.
- Telnet takes one client at a time: close one session before opening another.
- Never print or overwrite `wpa_supplicant.conf`, and keep Wi-Fi names and keys out of
  logs.

- `tools/deploy.py`: files over FTP. `kernel [--no-lua] [FILE]` puts a kernel on the card
  with the Lua modules that match it and reboots. `try` does the same, but boots the
  kernel once on trial first and keeps the old one if it does not come up: use it for a
  Pi nobody can power-cycle (.233 always). It tells builds apart by `git describe`, so
  commit first. Also `put-dir`, `get`, `put`, `ls`.
- `tools/hwconsole.py send -t SECS CMD...`: the Lua console over telnet
  (`MINIDEXED_SERIAL=tcp:IP`) or a serial adapter on GPIO14/15 (`logdev=ttyS1` in
  `cmdline.txt`).
- `tools/serialmidi.py -p PORT`: MIDI from the host to the serial MIDI input through a
  USB serial adapter.
- `tests/hw/run-hw.sh`: smoke, queue and every in-kernel test on the Pi, with 8 TGs as
  in QEMU, compared with QEMU's expected outputs. It puts the current tests, the example
  scripts and the tests' start-up performance on the card first (`--no-upload`: not), and
  the card's settings and performance back after. On a card refreshed from
  `notes/make-hw-sd.sh -t`'s image (its files over FTP, not its firmware, `config.txt`,
  `cmdline.txt`, `wpa_supplicant.conf` or `minidexed.lua`), eleven differ from QEMU and each
  passes its own checks. Every value each one hashes was compared with QEMU's (December
  2026), and each difference has one of these causes:
  - **the hardware:** a DAC on I2S answers (`hardware`; QEMU has no I2S);
  - **the model:** a Pi 4's defaults are 32 TGs of 32 notes (16 before 2026-12-19), QEMU's Pi 3's 8 of 16
    (`config`, `configlua`, `cpuguard`);
  - **the card's `minidexed.lua`:** the network, FTP and telnet on, the sound device,
    the display, the log level (`config`);
  - **hidden files:** `qemu/make-sd.sh` hides `test/sysex/voice/23_hidden.syx`,
    `performance/013_Hidden` and `005_Edge/000006_Hidden.lua` (`mattrib +h`); FTP
    cannot, so the Pi loads them (`voices`, `perffile`);
  - **directory order:** the test data has banks with the same number (`0001_Normal.syx`
    and `0001_dup.syx`, `005_Edge` and `005_Edge2`), and the first found wins; FTP writes
    the files in another order (`patch`, `voices`, `perffile`; the file order also changes
    `perffile`'s hash, though every file's values match). TG 1's bank voice differs with it,
    and with it what the menu tests hash: the voice names on the screen (`menuview`), an
    edited voice (`menuundo`), an operator's level (`menuvalue`), a note's level (`keys`)
    (lua-1.5, compared value by value with `HASH_TRACE=1`);
  - **empty folders:** an upload of files only leaves out `performance/006_Empty`
    (`perffile`).

  A card left from an older version fails many more: refresh it first.
- `tests/hw/load.sh`: the audio load, 16 TGs × 32 notes with every effect, against the
  2666 µs a chunk plays for; options for each engine, wave and a soak with FTP traffic.
- `tests/hw/synthbench.lua`: the synth engine alone (no effects), 24 voices from the
  Soundplantage performances each played as 16 notes, the time and a hash of the output
  (its header says how to run it). A change meant to leave the sound alone keeps every
  hash: the engine's state starts from zero, so the hashes are the same from boot to boot.
  December 2026, Pi 4: 2717 ns a note for each 64 samples, 2208 ns with
  `synth-dexed-perf.diff`. That is an average: the gain varies by voice and note count
  (`load.sh`'s voice at 32 notes: 2282 to 1989 ns, 13%), and only the notes get faster,
  not each TG's own cost or the mixing. `load.sh` gives each step's longest chunk with
  its parts (each core's TGs, then the mixing on core 1); the chunk varies by about
  100 µs from run to run. With `synth-dexed-speed.diff` and newlib built with `-O2`
  (`stdlib-newlib-O2.diff`): synthbench 2231 to 1927 ns (every hash the same), `load.sh`'s
  voice at 32 notes 1989 to 1295 ns (it has amplitude modulation on five operators: an
  `expf` each, about 100 ns at `-O0`), each TG's compressor 9.6 to 4.0 µs a block, and
  `load.sh 32 32` 84-86% to 64-65%. With many TGs a note's state no longer stays in the
  cache between blocks (3 cores × 11 TGs × 32 notes; the Pi 4's L2 is 1 MB, shared):
  measured in the load test, the first code to touch a note each block (its parameters)
  took about 800 ns of its 2000, against 200 in synthbench. With the state read every
  block kept together (10 cache lines a note, from 19), `load.sh 32 32` is 57-59%; with
  the operators' parameters at 20 bytes each (a table wave's table, the noise state and
  the pitch envelope's rates and levels apart too), 52-54%. Each TG's compressor (about
  100 cycles a sample in synthbench) is a third faster: its arrays no longer evict each
  other from the L1 cache, and `expf`/`frexpf` are inline copies of newlib's (the same
  operations, unfused; checked against libm for all 2^32 inputs on the Pi), four samples
  at a time where they can be; in the load test about 1% of the chunk (idle 7% to 6%).
  Then each core's TGs' compressors run four at a time, after their renders
  (`CSynthEngine::RenderTGs`): the high pass, the level and the gain's smoothing each wait
  on the sample before, so four TGs a lane each cost about one; an exp of under 2^-26 is
  1 (the gain below the threshold); four TGs' 128 frames 21.6 to 9.2 µs. Checked on the
  Pi: 80,000 random chunks of four against `doCompression`, and the exp and log blocks
  against libm's `expf` and `log10f_approx` for all 2^32 inputs. `load.sh`'s longest
  chunk moves less than its noise; the mean of each 10 ms's longest (measured with a
  copy of `load.lua`) went 150 to 140 µs idle and 1093 to 1074 µs with every note held.
  Prefetching the next notes instead did not help (the loads only moved).
  Then (2026-12-20) at 64 TGs: each note renders a chunk's two blocks one after the
  other (its state read from memory once a chunk), the notes of a TG sit on whole cache
  lines, and the next group's notes are fetched ahead into the L2 cache (in turn: a
  group's all at once overran the misses the core can wait on); the TGs are no longer
  split among the cores in fixed thirds but taken one at a time by whichever core is
  free (`CSynthEngine::RenderShare`), core 1 mixing each in TG order as it is ready (the
  cores within about 3% of each other; the tail after the last TG 180 to 75 µs); a
  note sets its operators' waves and amounts again only after a change (a count of the
  changes), and the amplitude modulation's remembered `expf` values have a slot each
  by a hash. synthbench 16.6% under the reference, every hash the same. Longest chunk,
  64 × 24 (on, held, struck, released): 79/75/84/67% to 69/62/72/62%; 64 × 32 (on, held,
  struck): 97/90/100% (over) to 90/76/87%. Tried and dropped: the sine kernel's x from a bit select
  (two instructions in 83: the compiler adds moves), the feedback chain without its
  stack traffic (88 to 75 instructions a sample, no faster: it waits on each sample's
  result), and fetching the next TG ahead (slower: 3-5%).
- Latency (`sound.chunk_size`, 2026-12-20): 64 frames a chunk (`chunk_size = 128`, half
  the default) costs 3-10% more a frame than 128. 32 × 24 takes at most 40% (38% at 128
  frames), so it is safe to 32 TGs; 64 × 24 takes 94% at the worst (72% at 128), too
  close. `tests/hw/load.sh -x 'sound.chunk_size = 128'` measures it.
- `tests/hw/record.sh`: recording on the Pi over telnet: a held note recorded, saved as float and 16-bit (timed), fetched and checked (length, pitch); an abort, loop mode, underruns.
- `tests/hw/wavedemo.sh`: the operator waves by ear. `tests/hw/midifuzz.py`: random and
  malformed MIDI through the serial parser over telnet.

**Rules, so the Pi stays reachable:** never write `wpa_supplicant.conf`, `firmware/`,
`cmdline.txt` or the network settings; `config.txt` only with the card's own backed up
and put back after (the HDMI tests: `notes/hdmi-progress.md`); settings changed for a test are
changed from the card's own file and put back. A kernel goes on the card only after the
QEMU suite passed with it. Anything that could stop the boot is tried in QEMU first. FTP
`QUIT` reboots a Pi with an older kernel (above; `deploy.py` closes without it). One telnet client at a time.

## What the Pi 4 has shown (December 2026)

- Boot: the start-up performance plays about 1 s after power on (0.87 s before the
  operator waves); the network is up at about 10 s.
- Note latency through Lua: mean 23–62 µs, max about 1 ms; 108,418 serial MIDI messages
  in 131 s, none lost. (Measured with the console's `run cmd/latency.cmd`,
  `tests/cmd/latency.cmd`: on the test card; idle, and during performance loads and
  saves.)
- Audio load (16 TGs × 32 notes, every effect): the longest chunk 47–52% of its time
  (plate reverb), Dattorro's a little less. Operator waves: 60–87% at the worst (every
  operator on one wave); the mki and opl engines 84–91%.
- Audio load at the most TGs (2026-12-19, 64 slots): 32 TGs × 32 notes 53% at the
  worst, 64 × 20 (then the default for 64) 72%, 64 × 24 86%. 64 TGs idle take about
  twice the time of 32 (300 µs: each TG's compressor, delay and mixing). 2026-12-20,
  the TGs shared among the cores: 64 × 24 72% (now the default for 64: 1536 notes),
  64 × 32 90%, 32 × 32 48%, 16 × 32 24%.
- By ear (I2S DAC and the headphone jack): the plate and Dattorro reverbs, the delay
  and the chorus, alone and together, play cleanly. Settings liked then: Dattorro with
  the performance's reverb size 90, high damp 30, low pass 75, level 65, and
  `reverb.dattorro.size` 1.5, predelay 50; the delay at level 0.8, tone 10000, feedback
  0.5; the chorus at level 0.6. A sustained voice hides the effects; an electric piano or
  a harp shows them.
- After the review of 2026-12-23 (57a51c8 against 21cffd1, the same Pi in turn): synthbench's 24 hashes the
  same, 1878-1890 ns a note a block (1864-1868); `load.sh 32 32` 54-55% at the worst (56%), its step
  "effects on" 536-558 us where one chunk clears the delay's line as it is switched on (0.3 ms, each time);
  the start-up performance at 1.02-1.03 s (1.01); a 30 s recording saved at 4.0 MB/s, always in small steps
  (3.6 before), no underruns.
- An overnight soak: Lua's memory steady at 2–4 MB, no faults.
- Every performance of a full card (376) loads, the longest in 120 ms.
- The faults the first pass found are fixed and checked there: the SD driver stalling the
  main loop (Circle's busy wait), Lua's memory starving C++'s heap, FTP and telnet edge
  cases. Their records are in git history (`notes/hw-test-pass.md`, before lua-1.1's
  notes were consolidated).

## Not tested

- Any Pi but the Pi 4 on real hardware (`design.md`, open problem 1).
- The HDMI screen on the Pi with a PC keyboard (the menus, console and paging on the
  screen) and HDMI sound through a monitor's speakers: QEMU only so far. The
  dashboard, splash and indicators were seen on a real monitor (December 2026).
- USB MIDI input (not in the recorded passes: they used serial MIDI and the console),
  network MIDI input (RTP-MIDI and UDP), the I2C and
  SPI displays, the SSD1306's timing, the reset button.
- Audio quality is by ear only: the effects' responses are measured on the host, the
  chain on the Pi is heard.
- The CPU guard's heat and load caps (December 2026) on a hot or overloaded Pi:
  `test cpuguard` gives them made-up readings, and on the Pi they were only seen to
  start. Still to do, with `tests/hw/load.sh`: a load heavy enough that a chunk passes
  90% of its time (the load cap: notes taken away, no chunk over its time, notes back
  after 30 s easy, no flapping), and a Pi in a warm case or without a heatsink taken
  past 72 °C (the heat cap: it cools before 78 °C and the clock never drops).
