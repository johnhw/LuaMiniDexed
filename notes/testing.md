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
- **A Pi set to `boot.mode = "readonly"` or `"iron"`** refuses every copy:
  `tools/deploy.py reboot normal` opens its card for one boot (over the console if iron has
  FTP off). To try a mode on a Pi nobody can reach, ask for it for one boot (`reboot iron`
  on the console): any reboot undoes it. Set it in the settings only after `reboot normal`
  has been seen to work there, with Telnet on.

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
  `cmdline.txt`, `wpa_supplicant.conf` or `minidexed.lua`), ten differ from QEMU and each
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
    edited voice (`menuundo`), an operator's level (`menuvalue`)
    (lua-1.5, compared value by value with `HASH_TRACE=1`);
  - **the network up:** `hunt5-net` checks a unit that has none yet: five of its checks fail;
  - **empty folders:** an upload of files only leaves out `performance/006_Empty`
    (`perffile`).

  With a USB keyboard and a gamepad plugged in, four more differ: `smoke` and `queue` (their
  own keyboard's events), `gamepad` (the real pad answers besides the test's) and `hardware`.

  A test that "did not reach 'quit'" may still have passed: the runner knows the end by the
  console's last line, and over the network that can be lost, as the Pi restarts before TCP sends it
  again. Look at the test's log, then at the next test's `> reboot` line: an uptime of about
  96 s means the Pi restarted at once, as after `quit`; some 15 s less, that the hardware watchdog
  did it after a hang.

  Don't run it in a clone where the QEMU suite runs: both write `qemu/out/test-NAME.log`.

  A card left from an older version fails many more: refresh it first. The last whole run
  was on 24 December 2026 with the bug hunt's fixes: only the differences above. Before it
  with the quick path (`performance.md`), three of them, 55 minutes
  each: only the differences above, and one lost end in each of the first two (`live`,
  `themes`; `live` then passed 500 times running and in 25 fresh boots). `screencon` failed
  a check in one of them: the CPU guard's line about the notes, on a Pi just started, came
  among its own (the test stops the guard now).
- `tests/hw/load.sh`: the audio load, 16 TGs × 32 notes with every effect, against the
  2666 µs a chunk plays for; options for each engine, wave and a soak with FTP traffic.
- `tests/hw/synthbench.lua`: the synth engine alone, its time and a hash of its output (its
  header says how to run it). `performance.md` says what both have shown, and how to compare
  two kernels.
- `tests/hw/record.sh`: recording over telnet: a held note recorded, saved as float and
  16-bit (timed), fetched and checked (length, pitch); an abort, loop mode, underruns.
- `tests/hw/netstorm.py`: badly behaved FTP, telnet, OSC and UDP clients for 90 s; it must not
  restart. `tests/hw/usbport.py`: the power of a USB port off and on, as if the plug were pulled.
- `tests/hw/wavedemo.sh`: the operator waves by ear. `tests/hw/midifuzz.py`: random and
  malformed MIDI through the serial parser over telnet.

- **When the network is dead but the Pi is not:** serial MIDI still answers. The reboot SysEx is
  `F0 7D 4D 44 0A 00 F7`, and Lua code can be sent as SysEx too (`docs/using_lua.md`), its answer
  coming back the same way.

**Rules, so the Pi stays reachable:** never write `wpa_supplicant.conf`, `firmware/`,
`cmdline.txt` or the network settings; `config.txt` only with the card's own backed up
and put back after (the HDMI tests: `hdmi.md`); settings changed for a test are
changed from the card's own file and put back. A kernel goes on the card only after the
QEMU suite passed with it. Anything that could stop the boot is tried in QEMU first. FTP
`QUIT` reboots a Pi with an older kernel (above; `deploy.py` closes without it). One telnet client at a time.

## What the Pi 4 has shown (December 2026)

Its speed, latency and boot time are in `performance.md`.

- **By ear** (I2S DAC and the headphone jack): the plate and Dattorro reverbs, the delay
  and the chorus, alone and together, play cleanly. (The plate was not yet modulated then:
  `open.md`.) Settings liked: Dattorro with the performance's reverb size 90, high damp 30,
  low pass 75, level 65, and `reverb.dattorro.size` 1.5, predelay 50; the delay at level
  0.8, tone 10000, feedback 0.5; the chorus at level 0.6. A sustained voice hides the
  effects; an electric piano or a harp shows them.
- **Overnight:** Lua's memory steady, no faults. Every performance of a full card loads.
- **On a real monitor:** the splash, the dashboard and its indicators.
- **`boot.mode`** (24 December 2026), asked for one boot, then in the settings: `readonly` and
  `iron` last through reboots and a crash (its reason kept) with no block written to the
  card; FTP and a save say why they fail. A request over Telnet, FTP and serial MIDI each
  opened the card for one boot. In `iron` a USB keyboard and a gamepad taken away came back
  after `boot.usb_settle`, and the pad was ignored once it was made unknown. (Nobody was at the
  Pi: the hub's port power switched, and Circle's `RemoveDeviceAt` called, from Lua over
  Telnet, at the addresses in the kernel's map.)
- **mDNS from Lua** (24 December 2026), listened to from a PC: the messages and their times
  as the C++ publisher's were; another host's claim answered with the animal's name in a second;
  the name back after a full reset; the services withdrawn before a reboot by FTP, SysEx and
  the console. (Windows' firewall lets the messages in only for a moment after the
  listener has sent one itself.) The boot takes 0.01 s longer.
- **A display changed while running:** only ones that are not there, on I2C and SPI: each said
  so, the sound went on.

- **A hostile network** (the bug hunt of 24 December 2026): clients that connect and go, garbage,
  stalled transfers and shut ports on FTP, telnet, OSC and UDP, at once for three minutes. It
  halted the older kernel twice; now nothing, and no sound lost. 575,000 MIDI messages over
  RTP and UDP, some damaged: no note left on, none lost at 6,500 a second. An RTP client that vanishes
  is let go after its minute, with its notes.
- **USB errors on the Pi 4:** the hub's port power cut under a keyboard and a gamepad, up to
  twice in a second, with MIDI streaming: each was set up again within a second or two.
- **Lua that will not stop** (`while true do pcall(...) end`): ended at 10 s, no restart, the sound
  went on.
- **Sound settings at their edges:** 64 kHz (HDMI cannot carry it: off, and the DAC plays) and
  192 kHz with chunks of 128 boot; there, 213 System Resets in 15 s with chords held lost no buffer
  and left no note on. A new user's settings (`16x32x2x48`, the loop recorder on): 16 TGs of 32
  notes, every effect on, take 36% of a chunk at worst.
- **Recording:** a loop of 14.5 minutes saved as 16-bit in about 45 s (the card's 512-byte
  clusters), the MIDI light on till its end; one too large for the card refused, and kept.
- **A panic with notes held:** the Pi restarted, its reason kept. (Not listened to: `open.md`.)
- **A fault on Wi-Fi only the Pi shows:** QEMU has no Wi-Fi, so a change to its driver is known to
  work only once `deploy.py try` has passed.

What has not been tried, on the Pi or at all, is in `open.md`.
