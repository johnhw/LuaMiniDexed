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
- **Run before each commit:** the QEMU suite (`qemu/build.sh && qemu/make-sd.sh &&
  tests/run-all.sh`, about 7 minutes, ends with `ALL PASSED`) and the host tests, in a
  Linux build clone (`build.md`):

  ```
  for t in tests/host/*.sh tests/host/*/*.sh; do bash $t; done
  ```

  `waves`, `tx81z` and `logwaves` build against the patched Synth_Dexed submodule, so
  they need a clone that has built a kernel.
- **QEMU runs must end.** Each run stops at its `quit`, or is killed at its time limit
  (`qemu/run.sh -t`). Never `pkill -f` a pattern that matches your own shell; never run
  another QEMU, `make-sd.sh` or build in a clone while its suite runs. Run the suite on
  an idle host: QEMU under load can trip the real-time Lua watchdog.

## Host tests (`tests/host/`)

| Test | What it checks |
|---|---|
| `reverb/` | Dattorro's impulse response against a reference written from the paper (within 1e-8); the plate's and Dattorro's levels, extremes, cost |
| `delay/`, `chorus/`, `eq/` | measured responses, stability, cost |
| `waves/`, `logwaves/`, `tx81z/` | the operator waves' shapes against the ideal, the log-domain engines, the TX81Z frequency tables |
| `config-defaults.sh` | C++'s fallback defaults agree with the Lua schema |
| `config-equiv.sh`, `perf-equiv.sh` | the ini converter against the old loader: every setting of every test, shipped and hardware file, and 362 Soundplantage performances |
| `schema.sh` | `tools/schema.json` is current |

## Hardware tests (a Pi 4)

The tools reach the Pi over the network: set `network.ftp = true` and
`network.telnet = true`, and `MINIDEXED_IP`.

- `tools/deploy.py`: files over FTP. `kernel [--no-lua] [FILE]` puts a kernel on the card
  with the Lua modules that match it and reboots; `put-dir`, `get`, `put`, `ls`.
- `tools/hwconsole.py send -t SECS CMD...`: the Lua console over telnet
  (`MINIDEXED_SERIAL=tcp:IP`) or a serial adapter on GPIO14/15 (`logdev=ttyS1` in
  `cmdline.txt`).
- `tools/serialmidi.py -p PORT`: MIDI from the host to the serial MIDI input through a
  USB serial adapter.
- `tests/hw/run-hw.sh`: smoke, queue and every in-kernel test on the Pi, with 8 TGs as
  in QEMU, compared with QEMU's expected outputs. Copy the tests first:
  `tools/deploy.py put-dir tests/lua lua/tests`. On a card refreshed from
  `notes/make-hw-sd.sh -t`'s image (its files over FTP, not its firmware, `config.txt`,
  `cmdline.txt`, `wpa_supplicant.conf` or `minidexed.lua`), six differ from QEMU and each
  passes its own checks: five depend on the card's contents (`config`, `configlua`,
  `voices`, `patch`, `perffile`), and `cpuguard` on the model (a Pi 4's 32 notes per TG,
  QEMU's Pi 3's 16). A card left from an older version fails many more: refresh it first.
- `tests/hw/load.sh`: the audio load, 16 TGs × 32 notes with every effect, against the
  2666 µs a chunk plays for; options for each engine, wave and a soak with FTP traffic.
- `tests/hw/wavedemo.sh`: the operator waves by ear. `tests/hw/midifuzz.py`: random and
  malformed MIDI through the serial parser over telnet.

**Rules, so the Pi stays reachable:** never write `wpa_supplicant.conf`, `firmware/`,
`config.txt`, `cmdline.txt` or the network settings; settings changed for a test are
changed from the card's own file and put back. A kernel goes on the card only after the
QEMU suite passed with it. Anything that could stop the boot is tried in QEMU first. FTP
`QUIT` reboots the Pi (`deploy.py` closes without it). One telnet client at a time.

## What the Pi 4 has shown (December 2026)

- Boot: the start-up performance plays about 1 s after power on (0.87 s before the
  operator waves); the network is up at about 10 s.
- Note latency through Lua: mean 23–62 µs, max about 1 ms; 108,418 serial MIDI messages
  in 131 s, none lost.
- Audio load (16 TGs × 32 notes, every effect): the longest chunk 47–52% of its time
  (plate reverb), Dattorro's a little less. Operator waves: 60–87% at the worst (every
  operator on one wave); the mki and opl engines 84–91%.
- By ear (I2S DAC and the headphone jack): the plate and Dattorro reverbs, the delay
  and the chorus, alone and together, play cleanly. Settings liked then: Dattorro with
  the performance's reverb size 90, high damp 30, low pass 75, level 65, and
  `reverb.dattorro.size` 1.5, predelay 50; the delay at level 0.8, tone 10000, feedback
  0.5; the chorus at level 0.6. A sustained voice hides the effects; an electric piano or
  a harp shows them.
- An overnight soak: Lua's memory steady at 2–4 MB, no faults.
- Every performance of a full card (376) loads, the longest in 120 ms.
- The faults the first pass found are fixed and checked there: the SD driver stalling the
  main loop (Circle's busy wait), Lua's memory starving C++'s heap, FTP and telnet edge
  cases. Their records are in git history (`notes/hw-test-pass.md`, before lua-1.1's
  notes were consolidated).

## Not tested

- Any Pi but the Pi 4 on real hardware (`design.md`, open problem 1).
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
