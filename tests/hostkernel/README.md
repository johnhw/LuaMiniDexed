# The host kernel

MiniDexed as a program on this computer: the kernel's own C++, LuaJIT with our patch, Circle's FatFs, logger and display drivers with
ours, and the built-in Lua modules. It runs **the same tests as QEMU, by the same runner, with the same expected output**, in a
minute instead of half an hour, several at a time, and with the memory checked.

```
tests/run-all.sh --host                    # smoke, queue, every in-kernel test, eight suites
tests/run-all.sh --host sched menu         # only these
tests/run-all.sh --host --san              # with the address and undefined-behaviour sanitizers
tests/run-all.sh --host --valgrind         # memory read before it is written: slow, for a release
SYNTH_CORE=sid tests/run-core.sh --host    # what every synth core must do, for this one: 10 s
```

**To type at it,** as at a Pi's serial console: `tests/hostkernel/run.sh -I` (after a `tests/run-all.sh --host`, which makes it and the
card), with `-a trace=4` to see what the display is sent. The terminal, or a pipe, is the console; the clock keeps the wall's; `quit` ends
it.

It is made when it is not up to date; the first time takes half a minute. It needs `g++`, `dosfstools`, `mtools` and the submodules, no Arm
toolchain and no QEMU. Each run has a folder and a card of its own in `out/runs/`, with its log.

| File | What |
|---|---|
| [`Makefile`](Makefile) | what is compiled: the folders of `src/`, and what each core's `core.mk` says. Circle and LuaJIT are copied and patched in `out/`; the submodules are not touched |
| [`host.cpp`](host.cpp) | what stands for Circle's drivers and for `kernel.cpp`: the clock, the card (an image, through FatFs), a framebuffer, a small main loop |
| [`segment-wiring.lua`](segment-wiring.lua) | makes the panel's C++ header in the build directory from [the Lua wiring](../../src/lua/segments/wiring.lua) |
| [`stubs.lua`](stubs.lua) | writes a function that returns 0 for each driver's that is still missing. `STUBS=1` in the environment says which are called |
| [`run.sh`](run.sh) | `qemu/run.sh`'s options, for `tests/run-qemu.sh` |
| [`panel.cpp`](panel.cpp) | the pins (and their interrupts), the I2C bus with an LCD, an OLED and HT16K33 displays, a UART (and its far end, over UDP), the panel's keys, the WAV file |
| [`usbpad.cpp`](usbpad.cpp) | a wired Xbox 360 game pad: Circle's driver for it, given its reports; the console command `pad` |
| [`hostnet.cpp`](hostnet.cpp) | the network: Circle's sockets on this computer's, its tasks on ucontexts |
| [`host.h`](host.h) | what `host.cpp`, `panel.cpp`, `usbpad.cpp` and `hostnet.cpp` share |
| [`sim.sh`](sim.sh) | a Pi to use with no Pi: the release's card, with the panel and the network |
| [`valgrind.supp`](valgrind.supp) | what valgrind says that is harmless |
| [`zeroed.h`](zeroed.h) | the room for a file's or a folder's entries begins as zeros, in the plain build only: valgrind named their unused last bytes everywhere |
| [`util.h`](inc/circle/util.h), [`synchronize.h`](inc/circle/synchronize.h) (in `inc/circle/`) | in place of Circle's: C's string functions, and no barriers |

**Its clock is its own.** Time goes on when the code reads the clock, waits, or ends a pass of the main loop; audio is rendered when it is due.
So a run is the same each time, a wait costs next to nothing, and a busy computer fails no test. A loop that never reads the clock never ends: the
time limit ends it.

**What it cannot show,** and QEMU or a Pi must: two processor cores and interrupts (the watchdog, races), Circle's own drivers (USB, network, the
card), its heap, halts and restarts, Arm's code and floats (three tests need only pass here: `inkernel_arm` in [`lib.sh`](../lib.sh)), and speed. A tagged release always has the
whole QEMU run. A test that passes here and fails there is a fault of `host.cpp`: mend it here.

## A Pi with no Pi

[`sim.sh`](sim.sh) boots a card as the release's (`tools/stage-card.sh`, kept in `out/sim/`; `-c IMG`: a copy of one that
`docker/mdx card` made) with the **panel** ([`panel.cpp`](panel.cpp), `HOST_PANEL=1`): the release's two knobs on their pins, whose
interrupts and pulls the kernel's own encoder and button code reads; an I2C bus with an HD44780 LCD on its backpack and an SSD1306 OLED,
each decoded from the bytes Circle's driver sends and drawn on the terminal as it changes; a UART for serial MIDI; and the sound, written
to a WAV file (`-w`; every `sound.device` is the null one here). Ctrl-T goes between the console and the panel's keys (← → turn the menu
knob, Enter clicks, Backspace is a long press, ↑ ↓ the second knob (Space its click, `p` its long press), with Shift each is turned while pressed, `awsedftgyhujk` play notes, `.` waits half a second: keys from a
file arrive all at once). [`docker/mdx sim`](../../docker/README.md#a-pi-with-no-pi) runs it in the Docker image. The suite
[`run-panel.sh`](../run-panel.sh) tests the panel, with the other suites.

**Segment displays.** Set `HOST_I2C="lcd:27 seven:70 alpha:71"` to fit a seven-segment and
a 14-segment HT16K33 board beside the LCD ([example](../../docs/segments.md)).
Each address 70–77 (hex) has its own oscillator, display enable, brightness, pointer
and 16 bytes of RAM. The terminal shows the brightness number and draws four positions
from the segment bits, including custom glyphs. It does not simulate electrical faults,
blink timing, key scanning or light levels. The panel suite reads back the RAM too.

A **game pad** can be plugged in with it ([`usbpad.cpp`](usbpad.cpp)), worked by a command of the simulator's console, which a pipe, telnet and a test's `.cmd` file have too:

```
pad on                      # plugged in; "pad off": pulled out, whatever is held
pad up up a                 # each button in turn, pressed and let go
pad +y up -y                # Y held meanwhile
pad right_y=0.5 lt=1        # a stick (-1 to 1, right and up +), a trigger (0 to 1)
```

The names are those of [`gamepad.lua`](../../src/lua/gamepad.lua). It is an Xbox 360 pad's 20-byte reports, read by Circle's own driver and
[`midi/gamepad.cpp`](../../src/midi/gamepad.cpp); its rumble and its light are said on the terminal. There is one, and of one kind: for a generic pad, or two, a
test has `md_test_pad_push` ([`tests/lua/gamepad.lua`](../lua/gamepad.lua)). `HOST_PAD=1`: plugged in at the start.

Its **serial MIDI** has another end, both ways, on two UDP ports of 127.0.0.1 (`HOST_MIDI`: 10001 in and 10002 out, a message a datagram), as a
computer's MIDI interface with both cables: `tools/lua-sysex.py get --port udp:127.0.0.1:10001:10002`, and the **patch editor's page** in a headless
browser, worked from a script ([`patch_editor/tests/hands.mjs`](../../patch_editor/tests/hands.mjs), by [`tests/personas/box.py`](../personas/box.py)). Not the kernel's own
UDP MIDI: that sends to the port that it listens on, so the two could not be on one computer, and it takes scripts and performances only if two settings of the card say so.
The suite [`run-editor.sh`](../run-editor.sh) goes that way, there and back.

It is on the **network** too ([`hostnet.cpp`](hostnet.cpp), `HOST_NET`): Circle's sockets are this computer's, and its tasks
run on ucontexts, so the kernel's own telnet console, FTP server, mDNS, UDP and RTP MIDI and OSC answer as a Pi's do: telnet
on port 10023 and FTP on 10021 (a port below 1024 plus `HOST_PORTS`, 10000), on 127.0.0.1 only (`-l`: on the network, as a Pi;
its console has no password). The card has Ethernet, FTP and the console on. A reboot comes back (`HOST_REBOOT`). The tasks run while the card is read or
written, as on a Pi built with `NO_BUSY_WAIT`, and there the clock catches the wall's up, as time goes on while Lua runs on a Pi (the console sleeps between its sends): a long run of Lua lets the console send its log meanwhile, where its 16 KB ran over. Circle's own
TCP/IP stack is not in it: [`tests/host/tcpip`](../host/tcpip/tcpip-test.sh) tests that. So the Pi's tools work on it with no Pi:
`tools/deploy.py --ip 127.0.0.1 --port 10021`, `tools/hwconsole.py -p tcp:127.0.0.1:10023`, and
[`tests/hw/run-hw.sh --sim`](../hw/run-hw.sh), the Pi lane's tests, run by its own runner on a simulated Pi it starts.
