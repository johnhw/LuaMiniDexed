# Tests on a real Pi

What the emulator cannot show: the real sound, speed, USB, the network. They reach the Pi over the network.
**Read [`notes/testing.md`](../../notes/testing.md#hardware-tests-a-pi-4) first:** how to set up the Pi, what each tool here measures, and the rules that keep it
reachable, which are binding.

| Files | How they are run |
|---|---|
| [`run-hw.sh`](run-hw.sh) | the in-kernel tests ([`tests/lua/`](../lua/)) on the Pi, against QEMU's results; [`run.sh`](run.sh) runs one command file there, in place of QEMU's script. [`known.txt`](known.txt): the tests that differ on the Pi, and why. `--sim`: on the simulated Pi ([`tests/hostkernel/sim.sh`](../hostkernel/README.md#a-pi-with-no-pi)) over its network, with no Pi: the runner and its tools tried |
| [`synthbench.sh`](synthbench.sh) with [`synthbench.lua`](synthbench.lua) | the engine's sound, to the bit, and its speed: a second |
| [`dx7speed.py`](dx7speed.py) | before and after a change: two kernels built, `synthbench.sh` on each by turns, and compared |
| [`load.sh`](load.sh) with [`load.lua`](load.lua), [`record.sh`](record.sh), [`wavedemo.sh`](wavedemo.sh) with [`wavedemo.lua`](wavedemo.lua) | from a computer: they put what they need on the card, and put the card back after |
| [`endurance.py`](endurance.py) with [`endurance.lua`](endurance.lua) | from a computer, for hours: it plays, counts and judges, and puts all back |
| [`boottime.py`](boottime.py), [`midifuzz.py`](midifuzz.py), [`netstorm.py`](netstorm.py), [`usbport.py`](usbport.py) | from a computer, at the Pi from outside |
| [`chunkbench.lua`](chunkbench.lua), [`filterbench.lua`](filterbench.lua), [`screenbench.lua`](screenbench.lua), [`notelag.lua`](notelag.lua) | on the Pi: copied to the card and started from the console, as each header says |
| [`midibridge.py`](midibridge.py) | a serial MIDI cable for programs on this computer |
| [`lib.sh`](lib.sh) | for the scripts that change the card: fetches its own files, and stops if a test's are still there |
| [`pilock.sh`](pilock.sh) | one job at a time on one Pi, from whatever clone |

- **Put back what you change.** A script that changes the card's files uses `lib.sh`, and marks its settings with the line that `lib.sh` looks for.
- **Compare speeds in one session,** old and new kernel by turns: a Pi differs from day to day. Results go in [`notes/performance.md`](../../notes/performance.md).
- **What `run-hw.sh`'s Pi needs for all of them:** a monitor, or `hdmi_force_hotplug=1`, `hdmi_group=1`, `hdmi_mode=16` in `config.txt`. Without, the tests of the screen are NOT TESTED, and it says so. On a Pi whose display is on I2C two tests leave out the display's pins. Its card has the tests' files on it afterwards: `examples`, `test`, `lua/tests` and others.
- They need `MINIDEXED_IP`. Some are in the medium and full tranches ([`tests/tranches.txt`](../tranches.txt)); none is run by GitHub.
