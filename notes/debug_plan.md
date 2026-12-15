# Hardware debug plan: Raspberry Pi 4

The `lua` branch has run only in QEMU, which emulates a Pi 3 with 8 TGs, no audio output,
and no real USB, GPIO or network hardware. This plan brings it up on a Pi 4 one layer at a
time. Each stage depends on the ones before it, and each has a check that passes or fails.

## The setup

- **Pi 4** with the release build's SD card layout (`kernel8-rpi4.img`, 6 MB layout).
- **Serial debug interface** on GPIO14 (TX, pin 8), GPIO15 (RX, pin 10) and GND (pin 6),
  at 3.3 V and 115200 8N1, seen as a USB serial port on the host.
  - With `logdev=ttyS1` in `cmdline.txt`, the log goes to this UART and the Lua console
    reads commands from it, as in QEMU. Serial MIDI is then off, which is expected:
    "Serial MIDI disabled: UART is used for logging".
- **Headphone jack:** the Pi 4's PWM audio (`sound.device = "pwm"`, the default). Only you
  can listen to it.
- **Wi-Fi:** Circle's WLAN driver needs the firmware files in `SD:/firmware/` and the
  network in `SD:/wpa_supplicant.conf`. Use a WPA2-PSK network; 2.4 GHz is the safest.
- **A USB MIDI device** comes last, because it is awkward to attach. Everything before
  stage 8 uses MIDI injected from the console, and the network.
- **Who does what:**
  - **You:** wiring, the first SD card, power cycles, the Wi-Fi credentials, listening, and
    plugging in MIDI.
  - **The host, by script:** everything over the serial console and FTP: builds, uploads, commands,
    reading logs, and comparing results with QEMU.

### Getting new code onto the Pi

Each method is much faster than the one before it:

1. **SD card swap** (slow): only for the first boot, and to recover if the network is down.
2. **FTP over Wi-Fi** (`network.ftp = true`; user `admin`, password `admin`):
   - `tools/deploy.py kernel` uploads `kernel8-rpi4.img`, brings the card's Lua modules
     up to date with it, and sends `BYE`, which reboots the Pi. A new kernel is running
     in about 30 s. Never upload the kernel alone: see "Refreshing a Pi during
     development" in `notes/build.md`.
3. **A Lua module over FTP plus a console `reset`:**
   - `SD:/lua/NAME.lua` takes the place of the built-in module.
   - `reset` restarts Lua and reads the module and the settings again. It takes a few
     seconds and needs no reboot.
   - `reset safe` starts Lua without the SD card's Lua files, if an upload breaks it.
4. **Typed into the console:** `lua CODE` runs Lua code and prints expressions, for
   inspecting state and trying a fix before it goes into a file.

Most fixes are expected to be in Lua, so method 3 is the normal working loop.

## Stage 0: preparation (done)

Each tool has its usage at the top of the file.

1. **`notes/make-hw-sd.sh`** builds `~/build/MiniDexed/sdcard-rpi4.img` (256 MB, one FAT32
   partition). Write it with Raspberry Pi Imager ("Use custom") or `dd`. Build the kernel
   first with `notes/build-hw-all.sh ~/build/MiniDexed 4`. The image holds:
   - Circle's Pi 4 boot files, `armstub8-rpi4.bin`, `config.txt` and `kernel8-rpi4.img`;
   - `cmdline.txt` set to `logdev=ttyS1 loglevel=4 usbspeed=full`;
   - what `qemu/make-sd.sh` puts on the QEMU card: the settings with
     `sound.device = "pwm"` and Wi-Fi and FTP on, the default performance, the Lua modules,
     `SD:/lua/tests/`, `SD:/test/` with its data, and the Soundplantage performances;
   - the voice banks from `getsysex.sh`, or with `-t` the QEMU test banks, which the MIDI
     and menu tests need;
   - the WLAN firmware and `wpa_supplicant.conf`.

   Downloads are made once, into `~/build/hw-cache/`. Your Wi-Fi network goes in
   `~/build/hw-cache/wpa_supplicant.conf`, outside the repository: the first run leaves
   Circle's template there to fill in. Extra settings can be given as `key=value`, as
   `qemu/make-sd.sh` takes them.
2. **`tools/hwconsole.py`** is the serial console, using pyserial:
   - `log` and `send` read the log and send commands;
   - `term` is for typing;
   - `run FILE` reboots the Pi, waits for Lua, sends a command file and logs until `quit`.
   - It sends one line every 20 ms, so Circle's 2 KB receive buffer cannot overflow
     (open problem 7). Tested with an 11 KB file to QEMU over a pseudo-terminal: all 300
     lines arrived, and the smoke test's trace matched QEMU's.
3. **`tools/deploy.py`** is the FTP client:
   - `lua FILE...` uploads to `SD:/lua/`, then sends `reset` over serial;
   - `kernel` uploads the kernel, then sends `BYE` to reboot;
   - `put`, `get`, `rm`, `ls` and `reboot`.
   - It sends `BYE` only when it should reboot; closing the connection without it doesn't
     reboot.
   - The address comes from `--ip` or `$MINIDEXED_IP`; the boot log shows it.
   - Tested against a local FTP server.
4. **`quit` and `reboot`:**
   - `quit` stops QEMU only when the kernel command line has `exit=semihost`, which
     `qemu/run.sh` passes. Otherwise it reboots: the semihosting call would fault on real
     hardware. A test run on the Pi therefore ends with a fresh start.
   - The new console command `reboot` reboots.
5. **`tests/hw/run.sh`** stands in for `qemu/run.sh`, so that any test runs on the Pi:
   `RUNNER=tests/hw/run.sh tests/run-qemu.sh -t 120 FILE [EXPECTED]`.
   - **`tests/hw/run-hw.sh`** runs stage 3's set (smoke, queue, every in-kernel test) on the
     Pi and compares the results with QEMU's expected outputs.
   - For the run, it puts a settings file with 8 TGs on the card over FTP, as QEMU has, and
     restores the card's own settings afterwards.
6. **WSL2 serial access with `usbipd-win`:** done once on your side.
   1. On Windows, install it with `winget install usbipd`. Nothing needs installing in WSL.
   2. In an administrator PowerShell, run `usbipd list` and find the adapter's bus ID
      (e.g. `2-3`). Then run `usbipd bind --busid 2-3`, once.
   3. Each time it is plugged in, run `usbipd attach --wsl --busid 2-3` (no administrator
      needed). It then appears in WSL as `/dev/ttyUSB0`. The WSL kernel has the usual
      adapters' drivers (FTDI, CP210x, CH341, PL2303) as modules.
   4. `/dev/ttyUSB0` belongs to the `dialout` group. Run `sudo usermod -aG dialout john`
      once, then restart WSL (`wsl --shutdown`).

   WSL2's NAT networking lets FTP out to the Pi, in passive mode. The syslog and UDP MIDI
   replies need traffic coming in, which needs WSL's mirrored networking. The serial log
   makes syslog unnecessary.

## Stage 1: the first boot (SD card)

**Goal:** the kernel starts on a Pi 4 and the log reaches this machine.

- Boot from the stage 0 card, with Wi-Fi off and `debug.demo = false`.
- **Pass:**
  - Circle's banner, then `lua:` lines: the settings loaded, no warnings, the boot steps.
  - `help` answers over serial.
  - A boot on a Pi 4 with the 6 MB layout also settles open problem 3.
- **If there is no output:**
  1. Check the wiring: TX goes to RX, and ground is connected. Check the baud rate.
  2. Check the ACT LED: a solid light means the firmware never started the kernel. Check the
     boot files, `armstub8-rpi4.bin` and `config.txt`.
  3. Swap in Circle's own serial sample kernel to tell a board or wiring problem from a
     problem in our kernel.
- **If it stops part way:**
  - The last log line names the module that hung.
  - `loglevel=4` shows Circle's own debug lines.
  - A Lua failure at boot should still leave safe mode running. That is the Step 8 design,
    and this is its first real test.

## Stage 2: Wi-Fi and FTP (the working loop)

**Goal:** no more SD card swaps.

- Settings:

  ```lua
  network = { enabled = true, type = "wlan", ftp = true }
  ```

  You fill in `wpa_supplicant.conf`.
- **Pass:**
  - The log shows the link and an IP address. Circle's WLAN can take 10–20 s to connect.
  - `net` shows the link as up.
  - From WSL: `ping`, an FTP listing of `/SD`, and a download of `minidexed.lua`.
- Then check each step of the working loop:
  1. Upload a changed `SD:/lua/demo.lua` that only adds a print, send `reset`, and see the
     line in the log.
  2. Upload the same kernel and send `BYE`; the Pi reboots and comes back up.
  3. Use `reset safe` to get back from a broken module.
- **If the link does not come up:**
  - Check that the log names the firmware files, and look for "Failed to initialize WLAN".
  - Check the country code and the network's security mode.
  - Run `trace net on`. `trace=64` on the kernel command line traces the bring-up from boot.

## Stage 3: Lua on real silicon, without sound or MIDI

**Goal:** the hardware-independent code behaves exactly as it does in QEMU.

- **The JIT:**
  - `lua jit.status()` should report the JIT as on, with ARMv8 support.
  - `test jit` should match its QEMU hash. It covers executable memory (`execmem`) on a
    real MMU and caches.
- **The in-kernel tests:**
  - Run `test NAME` for each file in `tests/lua/`.
  - For the hashes to match `tests/expected/test-*.gz`, set `engine.tone_generators = 8`;
    the Pi 4's default is 16.
  - **Pass:** every hash matches, except where the Pi 4 differs from QEMU's Pi 3 by
    design. Its maximum of 32 TGs and 32 voices changes the hashes of `config`,
    `configlua`, `patch`, `perffile` (it saves each performance at both TG counts) and
    `voiceguard`. With the card's own voice banks (not `-t`'s), `voices` differs too.
    These tests should still report no failed checks.
- **MIDI fuzz:** `tests/hw/midifuzz.py -t SECONDS` sends random and malformed MIDI to
  the serial MIDI parser through the telnet console. The mix leans on the operator
  waves' SysEx. It passes if nothing is dropped or caught as a fault, the console
  stays up, and channel 1 sounds after a full reset over MIDI.
- **The trace tests:** run the `tests/cmd/*.cmd` files with `run FILE` (smoke, queue, midi,
  parse, ui, menu, perf) and compare their traces with the expected outputs.
  - Any difference is real-hardware behaviour, such as timing or the SD card, and needs a
    look.
  - MIDI is injected with `midi`, `packet` and `raw`, so no MIDI device is needed.
- **SD card writes on real media:**
  - `perf save`, then download the file over FTP and compare it with QEMU's.
  - The last good settings copy.
  - `lua.restore_modules`.
- **Then at 16 TGs** (the Pi 4 default):
  - `synth dump` should show all 16 TGs.
  - `stats` shows the event counts and memory.
  - `faults` should show none.

## Stage 4: audio (you listen)

**Goal:** clean sound from the jack, and the audio cores keep up with every TG playing.

1. **The demo:** `demo on`, or `debug.demo = true` at boot.
   - You listen for: the scale (C4 up to C5 and back), every note clean, both channels
     working, no clicks between notes.
2. **Master volume:**
   - `lua require("synth").master_volume_step(-32)`, then the same with `+32`.
   - You listen for: smooth changes without clicks, matching the ramp in the code. Mute
     (`lua require("actions").run("mute_on")`) should ramp to silence.
3. **Panning and reverb:**
   - Inject CC 10 with the value 0, then 127, on one TG. You listen for left, then right.
   - Raise a TG's reverb send (CC 91) and turn reverb on and off in the effects menu
     (`menu` events): a tail, then none, without clicks.
4. **Dattorro's reverb:**
   - `lua require("synth").reverb_type("dattorro")` while the demo plays, then `"plate"`.
     You listen for: a level set by ear on the Pi (OutputGain, devplan.md), a smooth
     dense tail, a gentle chorus in the tail, no clicks at the switch, and no old tail
     coming back.
   - Try `size` (0.5, 2), `modulation` (0, 3) and `predelay` (100) with
     `lua require("synth").dattorro("NAME", VALUE)`.
   - The ambient settings, with `size` 0.95 on the reverb and a slow pad:
     `tank_modulation` 2 (less ringing than at 0, and no audible pitch wobble; try 8),
     `low_cut` 120 (a lighter low end in the tail), and `freeze` 1 then 0 (the tail
     holds without a click, new notes stay dry, and it dies away once let go). Leave
     it frozen for a few minutes at `modulation` 4 and `modulation_rate` 10: it must
     not grow. Note the longest audio chunk with `tank_modulation` and `low_cut` on.
   - Note the longest audio chunk with each reverb under the load test below.
   - The delay: `lua require("synth").delay("level", 0.5)` while the demo plays. Listen
     for each echo darker than the last; try `time_left` (100, 1000) while it plays (a
     short pitch bend, no click), `ping_pong` 1, `feedback` 0.9, and `reverb_send` 0.5
     with the reverb on. Level 0, then 0.5 again: the old echoes must not return.
   - The chorus: `lua require("synth").chorus("level", 1)` with a pad. Listen for a wide,
     gently moving sound with no zipper noise; try `rate` 3 and `depth` 5 (vibrato-like
     but clean), and level 0 then 1 again (no click, nothing old).
   - Performance changes (#828): change performances while holding a chord with reverb and
     delay on. **Pass:** a short clean fade, no crack, and no wheel modulation carried
     over. Try `performance.fade_ms` 0 (the old behaviour) for comparison.
5. **Load:**
   - `gen umidi1 20 2000` plays notes from a timer interrupt, as the device the console's
     `midi` command uses. It plays on every TG listening on the notes' channel; set all
     16 TGs to that channel for the full load.
   - `perf stats` reports the longest audio chunk. **Pass:** below the chunk's time budget
     (`GetChunkMax` against the chunk length), with margin.
   - You listen for dropouts.
6. **Main-loop stalls (open problem 1):**
   - `perf load` and `perf save` while notes play; `perf stats` gives the time of each step.
   - Decide here whether the 21 ms sector write needs to be split.
7. **NOLOG:**
   - Build with `NOLOG=1`, upload it and run the same load test.
   - Compare the longest chunk and the note latency with the normal build. Only `perf stats`
     output is visible there, so run it from a boot command file (`SD:/test/boot.cmd`) and
     read the results over FTP.

## Stage 5: timing and latency (internal)

**Goal:** a figure for MIDI-to-engine latency on the Pi 4 (open problem 4), still without
a MIDI device.

- `latency reset`, `gen` at several rates, then `latency`. This times each note from its
  timer interrupt to the engine call.
- Measure at 8 and at 16 TGs, with and without `trace synth on`.
- **Pass:** a median well under 1 ms and no long tail; notes skipped as late
  (`lua.late_note`) should be 0. Record the figures in `devplan.md`.

## Stage 6: robustness

**Goal:** a Lua failure never stops the sound (Step 8), now on hardware.

- **A loop that never ends:** `lua while true do end`. The watchdog should stop it within
  `lua.watchdog_stop`. Audio and the console carry on, and notes play again after
  `reset`.
- **An error in a hook:** load a script that raises an error in `midi.note_on`. `faults`
  counts it, and notes still play.
- **Panic:** `midi FF` (System Reset) and CC 120/123 with notes held: silence, and normal
  playing again afterwards.
- **Full reset:** `reset`; the sound returns within the expected delay.
- **`lua.watchdog_reboot = 5`:** a hang reboots the Pi without you. Leave this on for
  unattended sessions.
- **Wi-Fi:**
  - Turn the access point off and on: the services come back, with no services listed
    twice.
  - Send FTP uploads while notes play, and listen for glitches.

## Stage 7: network MIDI (the first real MIDI input, still no cable)

- **UDP MIDI** (port 1999, open problem 5): a host script sends note on/off datagrams over
  Wi-Fi. The demo should stop on the first note, and the notes should play.
- **RTP-MIDI (optional):** use rtpMIDI on Windows, found over mDNS on Windows' side rather
  than WSL's. Notes from a DAW should play.
- **Pass:** the same `trace midi` lines as the console injection gives for the same
  messages.

## Stage 8: USB MIDI (one session, everything at once)

Attaching the device is awkward, so all of these are done in one sitting:

1. **Hot plug:** the log shows `umidi1`. Unplug and plug in again: it comes back, with no
   errors and no hung notes.
2. **Notes and controllers:** with `trace midi on`, playing should give note, velocity and
   CC lines. The demo stops on the first note.
3. **SysEx from the device**, if it can send it: a voice dump, and a script upload
   (`tools/lua-sysex.py` through the device, or a DAW).
4. **Real latency:** `latency` with your playing, for comparison with stage 5.
5. **MIDI thru:** if a second port is available, check that thru with its filters works;
   change it from the MIDI menu while playing.
6. **MIDI learn:** MIDI menu, Learn CC after showing a TG's cutoff; turn a knob. Reboot:
   it is still learnt.
7. **PC keyboard** (if one is to hand): the arrows, Enter and Esc work the menus.
8. **Panic:** the device's all-notes-off, while notes are held.

Capture the whole session's log over serial, so anything odd can be analysed afterwards
without attaching the device again.

## Not covered unless the kit has it

- I2S DACs and the quad DAC (Pi 5 only), and HDMI audio, including whether the HDMI channel
  swap is still needed.
- The displays: HD44780 (direct or over I2C), SSD1306, ST7789.
- GPIO buttons and encoders, the reset button, the fault LED.
  - `pin` and `encoder` already simulate them, so the logic is tested; only the wiring
    would be new.
- USB gadget mode, and serial MIDI at 31250 baud. Serial MIDI needs the debug log moved off
  the UART, with the log then going to syslog over Wi-Fi.
- Pi 1, 2, 3, Zero and 5: the same plan, with the interpreter-only builds (Pi 1, 2, Zero)
  measured at stage 5.

## Recording results

- Each stage ends with a short note in `devplan.md` (pass, what failed, the figures).
- Each fix is committed with its test, as in QEMU.
- Hardware logs are kept under `notes/hw-logs/`, cut down to the relevant lines. They must
  not contain IP addresses or the Wi-Fi name.
