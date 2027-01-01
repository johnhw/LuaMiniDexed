# Tests

The tests run MiniDexed as a program on this computer ([`hostkernel/`](hostkernel/README.md)), and in QEMU, which emulates a Raspberry Pi 3. They check
the Lua side (settings, performances, MIDI, menus, scripts, recovery) against
known good output. The audio effects are tested on the host, where their
output can be measured.

## Quick start

On Linux or WSL2 (x86_64, Debian or Ubuntu), in a clone on a Linux filesystem:

```
sudo apt-get install -y make gcc g++ git wget xz-utils python3 texinfo \
	qemu-system-arm dosfstools mtools
# and node 20 or newer (Ubuntu 22.04's own nodejs is 12: NodeSource's, or nvm; notes/build.md)
git clone <this repository> ~/build/MiniDexed
cd ~/build/MiniDexed
tools/check-setup.sh light    # what is missing, and how to get it (--fetch: the toolchains)
tests/test.sh
```

[`tests/test.sh`](test.sh) checks what it needs (the same check), fetches the submodules and runs the first of its tranches:

| | When | What |
|---|---|---|
| `tests/test.sh` (light) | after every commit | what runs quickly on this computer: 5 minutes, and no Arm toolchain or QEMU needed |
| `tests/test.sh medium` | after a run of commits, or a merge | then the longer host tests, and those on a Pi 4 (`MINIDEXED_IP=...`) |
| `tests/test.sh full` | for a release | then all the rest, the QEMU suite among it: 2 hours |
| `tests/test.sh endurance` | for a release | then the long runs, most of them on the Pi: a day at most |
| `tests/test.sh ui` | when asked for, normally after full | by itself: the menus' graph and the persona review ([`personas/`](personas/README.md)): 2 hours and a half, by agents |

Each but `ui` begins with the ones before it, and stops at the first tranche with a failure; what has passed is not run again until a file changes. [`tranches.txt`](tranches.txt)
says what is in which (`tests/test.sh --list`), and [`notes/testing.md`](../notes/testing.md#the-tranches) why. `--host` leaves out what needs a Pi, QEMU or the Arm toolchain;
`--fetch-toolchain` downloads that (into `~/toolchains`).

While you work, one at a time:

- `tests/host/run.sh NAME...`: host tests (`--list` names them).
- `tests/run-all.sh --host [NAME...]`: the in-kernel tests and most suites on this computer, a minute for all; `--san` with the memory checked.
- `qemu/build.sh && tests/run-all.sh NAME...`: in QEMU. The first build takes several minutes (it builds circle-stdlib), later ones about one.

Don't use a checkout made by git on Windows: its scripts have CRLF line
endings and bash can't run them. In WSL, clone into the Linux filesystem
(`~/...`), not under `/mnt/c`.

## What runs

| Part | Script | Checks |
|---|---|---|
| Host tests | [`tests/host/run.sh`](host/run.sh) | the effects, the synth cores, the drivers, the tools and the documents on the host: the table below |
| The host kernel | `tests/run-all.sh --host` | the in-kernel tests and most suites (the next rows) on this computer: [`hostkernel/`](hostkernel/README.md) |
| In-kernel tests | `tests/lua/*.lua` | one per area: config, performances, curves, hooks, effects' controls... `hunt` to `hunt4` and `hunt5-AREA` check the faults each bug hunt found. Each says PASS or FAIL; some have data frozen as well |
| A synth core | `SYNTH_CORE=NAME tests/run-core.sh` | in the full tranche, each core there is and all together, and with `--host` (the host kernel, 10 s a core) in the medium one; not in the suite: builds the kernel with that core, and runs what every core must do ([`tests/lua/core.lua`](lua/core.lua)) and what is the core's own (`tests/core-NAME.sh`), notes, programs, a save and a reset with it, then [`run-remote.sh`](run-remote.sh) ([`src/cores/README.md`](../src/cores/README.md)). With several names (`SYNTH_CORE="dexed pad sid"`) the first, and then all together, a synth for each TG ([`tests/lua/synths.lua`](lua/synths.lua)), and those of the [showcase](../examples/performances/README.md) that they can play ([`core-showcase.sh`](core-showcase.sh)) |
| MIDI over Bluetooth | [`tests/run-bluetooth.sh`](run-bluetooth.sh) | in the full tranche, not in the suite: the kernel with `BLE=1`, and [`fakebluetooth.py`](fakebluetooth.py) as its chip and a phone: played, sent to, gone with a note held; off; a chip that is deaf or sends nonsense; no firmware |
| Suites | `tests/run-*.sh`: a new one is run by [`run-all.sh`](run-all.sh) as it is there; a line `# Suite: ...` at its top says otherwise ([`lib.sh`](lib.sh)) | MIDI, parsing, UI, menus, boot, the boot's modes ([`run-readonly.sh`](run-readonly.sh): a card nothing writes to, byte for byte, each way back, and the lockdowns, which take notes and little else), network bring-up, the welcome, scripts, faults, the host kernel's panel of knobs, LCD, serial MIDI and game pad ([`run-panel.sh`](run-panel.sh): the host only), the patch editor's page joined to it, in a headless Chromium ([`run-editor.sh`](run-editor.sh): the host only; skipped, and said, with no Chromium), watchdog, the HDMI screen after resets and floods, SD Lua files, GPIO, whole boots on a made-up header that is wired wrongly ([`run-pinsafe.sh`](run-pinsafe.sh)), debug, the boot-loop guard, USB drives, a USB MIDI keyboard ([`run-usbmidi.sh`](run-usbmidi.sh): [`usbmididev.py`](usbmididev.py) is the keyboard, over QEMU's usb-redir; transfer errors, plugged in and out, MIDI to one that hangs), a program at the other end of the MIDI ([`run-remote.sh`](run-remote.sh): [`tools/lua-sysex.py`](../tools/lua-sysex.py) asks, sets and watches, over the same USB device) |
| Fuzz (in the full tranche, not in the suite) | `tests/run-fuzz.sh [SECONDS [SEED [PER_TICK]]]` | random menu keys, MIDI and actions ([`tests/fuzz.lua`](fuzz.lua)), then: no errors, no note left down, the console still answers. After a change to the menus, MIDI or actions |
| API fuzz (not in the suite) | `tests/run-fuzz.sh api [SECONDS [SEED [PER_TICK]]]` | hostile input where text and values come from outside ([`tests/fuzzapi.lua`](fuzzapi.lua)): console commands with odd arguments, every setting given every kind of value, target names, OSC packets random and damaged, damaged voices, SysEx and JSON files, the HDMI screen's calls ([`screen.lua`](../src/lua/screen.lua) and the natives) with odd places, sizes and text, scripts made at random (hooks and tasks that throw, return odd values, break the message, unload their script; their own errors are as meant); then: nothing threw, no error caught or logged, no note left down, every screen cell drawn right. After a change to the console, settings, OSC, file formats or the screen |
| UI fuzz (not in the suite) | `tests/run-fuzz.sh ui [SECONDS [SEED [PER_TICK]]]` | the HDMI screen's UI ([`tests/fuzzui.lua`](fuzzui.lua)): a PC keyboard's reports at random (keys held and let go, modifiers, F12 to the console and back, typing), MIDI notes, and the layout turned over under it (the examples' layouts, panels off and on, themes, the frame rate, the margins, splashes, a panel of hostile widgets); then: nothing threw, no error caught but the hostile panel's, one widget's faults stopped only it, the keys not trapped (they play notes, the menus are at Home), no note left down. After a change to the screen, panels, menus or keyboard |
| Notes fuzz (not in the suite) | `tests/run-fuzz.sh notes [SECONDS [SEED [STEPS]]]` | notes from two inputs while everything under them changes: channels, mono, polyphony, key ranges, the input a TG plays from, voices, performances, pedals, the example scripts that play notes, a sequence ([`tests/fuzznotes.lua`](fuzznotes.lua)); then every key and pedal let go, with no panic: nothing may be held. One that hangs is made as short as it can be and printed, to make a test of. After a change to how notes find their TG, or end |

A fuzz is random and slow, and may change the card: run [`qemu/make-sd.sh`](../qemu/make-sd.sh) after it.

**In the host kernel:** `tests/run-fuzz.sh --host [--san] [--cardfail "R W"] [NAME|all] [SECONDS [SEED]]` runs the same fuzz in [`hostkernel`](hostkernel/README.md), some
15 to 40 times as fast (SECONDS are its own clock's), on a card of its own (`tests/hostkernel/out/NAME/`); `--san` with the sanitizers, whose reports fail it;
`all` the four at once. The medium tranche has `all 120 7` (half a minute: a regression of what the seeds found), full `--seeds 3 all 1100 random` (three seeds of each at once:
a seed of its own each time, said first), beside QEMU's 60 s. `--cardfail "R W"` (after `--san`) has the card fail one read in R
and one write in W after the boot, so that what follows a failure is fuzzed: medium has `"50 10" all 120 11`, full `"20 5" all 1200 random`. `--seeds K` runs K seeds at once (SEED to SEED+K-1), each on a card of its own: full's long row has three.
`--coverage` (not with `--san`) measures instead: the JIT off, each Lua function the fuzz calls noted, and
[`fuzz-coverage.py`](fuzz-coverage.py) says each file's share and what no fuzz reached (`all 30 1`: 48% of the
functions, three minutes; most of the rest is the Pi's hardware and network, and the boot): to weight a fuzz toward
what it misses. `fuzz+api+ui` runs those three in one kernel, how
they meet fuzzed, what each makes on purpose left out of the others' faults: medium for 60 s, full 1200 s. What the host cannot show (interrupts, two cores, the drivers) only QEMU's and the Pi's can.

**A failure, again:** a seed plays the same steps again ([`fuzzlib.lua`](fuzzlib.lua): each step from a seed of its own, drawn from the fuzz's). At the first
failure of `fuzz`, `api` or `ui` its last 200 steps are kept, and the report makes them short, played again from where the fuzz ended, and gives a
line such as `fuzzapi.replay({ 373611533 })`: a test of it. When they do not fail again alone (a state from before them is needed), run the seed again with
FROM, the step from which each is logged (`run-fuzz.sh api 600 7 nil 56800`). `notes` makes its episodes short in its own way. The host kernel has no Lua
watchdog: a command that never ends is ended by the run's time limit.

**What fails a fuzz** besides its own checks: a TG's peak that is not a number, or over 1000 times full scale; Lua's memory grown by over 4 MB in the
second half of a long run; a kind of step never played; on the host, fewer than nine in ten of its ticks (held up); a Lua error in the log that is not in
the fuzz's `M.Expected` (what it makes go wrong on purpose). Under `--san` the host kernel's allocations are garbage up to 1 MB (ASan's
`max_malloc_fill_size`), so a read of what was never written is seen in big buffers too.

### Host tests

[`tests/host/run.sh`](host/run.sh) runs each of them (NAME: its folder or file), with a
line per test and a summary. A test that cannot run here (a
submodule not checked out) exits with 77 and is counted as skipped. The
tests that run Lua find the host LuaJIT through [`tests/host/luajit.sh`](host/luajit.sh)
(`$LUAJIT`, else the one the build makes in `src/luajit-host/`).

| Test | What it checks |
|---|---|
| `reverb` | Dattorro's impulse response against a reference written from the paper (within 1e-8); the plate's and Dattorro's levels, extremes, cost; the plate as long, loud and bright at 88.2 to 192 kHz; Dattorro's size moved with no click |
| `dsp` | the loops over samples ([`src/audio/dsp`](../src/audio/dsp/)): the plain ones against what they should give, at any length and place, and the mixer's pan. Those by hand for a 64-bit Pi: the in-kernel test `dsp` |
| `delay`, `chorus`, `eq`, `stereo`, `compressor`, `drive`, `phaser` | the effects' measured responses, stability, cost; the master compressor against a TG's; the phaser's notches where its stages put them, the flanger's comb, the sweep with no clicks, any settings bounded |
| `waves`, `logwaves`, `tx81z`, `dx7ii`, `phase`, `controls` | the DX7's engine ([`synth_dexed`](../src/cores/dexed/synth_dexed/README.md)): the operator waves' shapes against the ideal, the log-domain engines, the TX81Z frequency tables, the DX7II's key curves and pitch EG range and the TX802's random pitch, the operators' phase (on each engine), the pitch bend's steps and portamento's modes, its glides in mono |
| `voiceedit` | a voice edited while its notes sound: envelopes of six kinds go on as they were through edits that do not concern them, a level acts at once, a glide goes on |
| `arena` | the memory for large blocks ([`src/support/arena.h`](../src/support/arena.h)): a million blocks taken and given back against a map of the memory; its list written over: nothing is given then |
| `cores` | the seam between the host and the synth cores ([`src/cores/README.md`](../src/cores/README.md)): the host names nothing of a core's, each core has the files and gives the functions the host uses, and its description's names are its C++'s; the core `square`'s pitch, envelope, pedals, mono; and, with the other cores' own tests ([`everycore.h`](host/cores/everycore.h)), which notes are given up when there may be fewer, that nothing clicks, and that tunings, the bend, detune, a note's own pitch and glides are right to 5 cents, and what the pedals, mono, a note's own gain and pressure and the four controllers do |
| `effects` | the effects in the engine: none clicks as it is turned on or off, nor the reverb's type; a panic ends every tail and a late TG, and leaves another TG's sound alone; a TG far too loud is held to +40 dB |
| `synths` | several synth cores in one engine (`CSynthEngine::SetCore`), with the sanitisers: TGs that change their synths at random leave the others' sound the same to the bit; the notes of the one before end in one chunk; the new one has the TG's settings |
| `quickstart` | the quickstart of a synth core ([`src/cores/quickstart.md`](../src/cores/quickstart.md)), followed to the letter: the core made, heard, given a parameter by the code that is there |
| `sampler` | the core `sampler` ([`src/cores/sampler`](../src/cores/sampler/)) and our changes to TinySoundFont: each preset of two fonts as loud as upstream plays it, pitch, tunings, no clicks, a cutoff that an LFO moves, stereo, a hi-hat that closes the other, a file read in steps and its memory given back, those refused and why, damaged ones (`DAMAGED=N`: how many; 6000 when the loader changes), under the sanitizers; WAV files of each form, kits, instruments, loops, backwards, a part of one (`waves.py` makes them, `waves.lua` asks `wavfont.lua`); an SFZ file's turns, chances, layers, groups and loops, and damaged ones. `RENDER=FILE.wav` writes the factory voices, or `FONT=FILE.sf2`'s, to listen to |
| `pad` | the core `pad` ([`src/cores/pad`](../src/cores/pad/)): the harmonics of its waves at every pitch, and what is between them; a file's pitch and harmonics in each form a WAV has; damaged files; no memory; no click or gap as a wave, a table or a voice changes; any value of its parameters; its quick loops against plain ones, to the bit ([`loops-test.cpp`](host/pad/loops-test.cpp)) |
| `analog` | the core `analog` ([`src/cores/analog`](../src/cores/analog/)): what is beside each wave's harmonics, in sync and moved by the other oscillator; the pitch; the sidebands of one sine on another against the Bessel functions; the filter's slopes, and where it sings; a note the same alone and among others; ends; wild values, under the sanitizers |
| `epiano` | the core `epiano` ([`src/cores/epiano`](../src/cores/epiano/)) against the original that its `engine/` is from: every strike's numbers, and 14 notes (made by [`reference.sh`](host/epiano/reference.sh)); its knobs; that a key has one tine; oversampling; loudness by key and velocity; ends; wild values, under the sanitizers |
| `piano` | the core `piano` ([`src/cores/piano`](../src/cores/piano/)): in tune from 44.1 to 192 kHz, every key as loud as it is to be (else its `voicing.h` is out of date), softer and duller by velocity, its parameters, its damper, many notes given up at once, wild values, under the sanitizers |
| `grain` | the core `grain` ([`src/cores/grain`](../src/cores/grain/)): every form of WAV file, a card that fails, no memory; when grains begin, evenly to the sample or by chance, from where, at what pitch at 44.1 to 192 kHz, how loud, to which side, a script's own; any values, under the sanitizers |
| `drums` | the core `drums` ([`src/cores/drums`](../src/cores/drums/)): which drum a key plays, its pitch at 44.1 to 192 kHz, its bend, how fast tone and noise die away, a second sine's sidebands, the noise's filter, chokes, claps, pans, one drum over the keyboard; any values, under the sanitizers |
| `retro` | the core `retro` ([`src/cores/retro`](../src/cores/retro/)): what is beside the harmonics of each wave, linked, in steps and with its width moved (below -65 to -80 dB at the plain rate); the pitch to a tenth of a cent; 16 levels, and 50 changes a second; the noises; ends; wild values, under the sanitizers |
| `sid` | the core `sid` ([`src/cores/sid`](../src/cores/sid/)) and our changes to reSID: each wave, sync, ring modulation and the filter against the chip clocked every cycle (each harmonic within 2.5 dB, mostly 1; what is not a harmonic below -40 dB); pitch, attacks in time, no thump at a start, both chips, wild values, under the sanitizers |
| `library` | the library of voices ([`src/lua/library.lua`](../src/lua/library.lua), [`zipfile.lua`](../src/lua/zipfile.lua), the DX7's part): folders and zips made for it, damaged ones among them; which voices there are, each found, played and kept; a change; with `library-test.sh COLLECTION.zip`, a real collection counted as Python counts it |
| `menus` | the menus over the whole Lua, with four synth cores and stand-in natives ([`world.lua`](host/menus/world.lua); what it shares with `perfs`' and `saves`': [`host/world`](host/world/natives.lua)): what the HDMI screen shows as something is asked, scripts that turn the menus or add to them, the PC keyboard, a game pad and MIDI buttons on them, one TG; and changes at random, each undone and redone, against the whole performance ([`undo-fuzz.lua`](host/menus/undo-fuzz.lua); more seeds: `menus-test.sh 1 50 40`) |
| `corecode` | [`tools/corecode.sh`](../tools/corecode.sh): each synth core's scavenged `engine/` stands alone (no state, no memory taken, nothing of ours included), and no two cores define the same thing; each fault planted, and found |
| `corepatches` | our diffs on a synth core's submodule: put on once, again after a checkout that took them off, and where a submodule has moved; and [`tools/sync-to-build-clone.sh`](../tools/sync-to-build-clone.sh) stops at a clone without the tree's submodules |
| `corespec` | a synth core's description: a right one, and each mistake found and named; voices of a newer version, and the user's own ways (`synth.params`); the performance files of the core `square`: its own, the DX7's and another core's, there after a save |
| `dx7eg` | [`examples/scripts/dx7eg.lua`](../examples/scripts/dx7eg.lua)'s DX7 EG in Lua against the engine's (`env.cpp`): the same level at every block for random EGs, sample rates and key ups; its jumps over straight runs as block by block; its gain curves exact on the levels |
| `dx7notes` | a DX7's envelopes, scaling and LFO for another core's notes ([`dx7notes.h`](../src/audio/dx7notes.h)) against the DX7's own code: random voices, keys, edits and key ups, every block of the levels, the rates and the pitch envelope the same; the LFO's effect within 0.004 dB and 0.0001 semitone; when a note is over |
| `extalg` | A script's algorithms (`FmCore::set_extended`, [`src/cores/dexed/lua/algorithms.lua`](../src/cores/dexed/lua/algorithms.lua)): the DX7's 32 ([`tests/lua/dx7algs.lua`](lua/dx7algs.lua)) defined as a script's, sample for sample as the classic engine; a slot not defined, or taken back, as algorithm 1 on each engine; a loop of one operator as the classic feedback kernel, of three against a reference; a loop with its feedback off as algorithm 4 at feedback 0; shapes the DX7 has not (pairs, upward) sound; `compute_loop_many` as `compute_loop` one by one; the loops done ahead (four notes at once) as note by note, sample for sample; several loops (each alone with the other at 0 as that loop by itself; both at 0 as algorithm 4 at 0; operators on themselves; all six); the refusals; the carriers (`get_carrier_operators`), and which voice a new note then takes |
| `filters` | the TG filter's modes (`PluginFx`, `PluginFxNL`): the classic mode at its defaults as Dexed's own filter; back to the classic from another mode, the classic's state cleared; each mode's response against its analogue (level and phase at each frequency); at full resonance it rings on at a level and never runs away; random settings stay bounded; the cost of each mode |
| `overdrive` | the TG's overdrive (`COverdrive`, `src/audio/overdrive.*`): off, no sample changed; its harmonics and aliasing on sines from 110 Hz to 4 kHz; the level made up on the built-in voices (K-weighted); no click as it comes, moves and goes; silence after silence; chunks of any size alike; random settings at each rate stay bounded |
| `tone` | the TG's filter and compressor for any other core than the DX7 (`CTGTone`, `src/audio/tgtone.*`): one side, and two alike, come out bit for bit as the DX7's; off, no sample changed; the picture stays; no click from one filter to another or at the compressor's switch; everything moved at once stays within bounds; a panic |
| `oversample` | the TGs oversampled (`engine.oversampling`) 2 to 32 times: the way down passes 0-20 kHz and what folds onto it is 95 dB down or more; pitch, level and envelopes as at 1x; the aliasing of a bright high note at each factor; the feedback's harmonics as at 1x; random voices, engines, waves, algorithms and changes (with the address sanitizer) play and fall silent. And every other core: pitch, level and envelopes as with the least; the square's, the sampler's and the SID's aliasing falls; silence at the end |
| `tgsafe` | the whole engine: the classic filter at 22050 to 32000 Hz at every cutoff; a NaN put in a TG's filter, drive or compressor: that TG from silence after one chunk, the other plays on; a key curve above note 127; the controllers set while a TG renders; an extension's frequency on a held note; the compressor on 4096 samples; the compressor, the filter and its output switched under a sine: no click |
| `helddevice` | what a MIDI input holds ([`src/midi/mididevice.cpp`](../src/midi/mididevice.cpp)): notes, pedals and controllers let go when it is unplugged, or its active sensing stops; one that sends none is left alone; a bank dump half way is no silence. What is sent to a USB device ([`midikeyboard.cpp`](../src/midi/midikeyboard.cpp)): whole and in order, a long SysEx in pieces, a slow DIN interface holding a pass up 8 ms at most; and the serial port: as much as its UART takes, whole messages lost when there are too many |
| `baudrate` | the serial MIDI's baud rate ([`src/midi/baudrate.h`](../src/midi/baudrate.h)): each rate from 300 to 4,000,000, on each model's clock, gives one that Circle's UART driver takes, and the nearest |
| `pinsafe` | wiring faults: a made-up circuit ([`circuit.lua`](host/pinsafe/circuit.lua): resistors, capacitors, wires, I2C devices) wired rightly and in the ways that go wrong, and what [`pinsafe`](../src/lua/pinsafe.lua) finds and says of each; that no pin is driven against a short for more than a few us; `wpa_supplicant.conf` files with people's slips; monitors' EDIDs; the report; the walkthrough, with users who do as they are told, turn the wrong way, answer with what they have, or are not there; and single users who do as a script says ([`pinsafe/users`](host/pinsafe/users/), on [`simusers`](simusers/)'s made-up Pi) |
| `endurance` | the verdict of [`tests/hw/endurance.py`](hw/endurance.py), with no Pi: only a whole run with everything counted passes; what was not seen makes it "incomplete" |
| `encoder` | the rotary encoders ([`src/core/encoder.cpp`](../src/core/encoder.cpp)) with Circle's own GPIO interrupt code, on pins whose contacts bounce: each detent of 3000, either way, slow and fast, is one step the right way, at each resolution; it fails with the interrupts acknowledged as Circle does it, after the pins are read; a signal without a pause on a pin as the knob is set up |
| `xhci` | [`circle-usb-errors.diff`](../src/patches/circle-usb-errors.diff)'s part for a Pi 4 and 5, whose USB controller QEMU does not have: Circle's endpoint, ring and command code against a controller made up from the xHCI specification (rings, an endpoint's states, data toggles), under the sanitizers: after an error, a transfer or a command that hangs, the next ones work, nothing is lost by the toggle, no request is left behind. And Circle's whole USB stack (`plug-test.cpp`) with devices that can be pulled out, knocked, fail or hang at each transfer in turn: a MIDI keyboard, a PC keyboard, a pad, a drive that another task uses, hubs, a network adapter: found again, nothing left behind, no halt; thousands of plug cycles at random; 1600 devices with a few bytes of their descriptors wrong; the longest the main loop waits. And each kind of game pad (`pad-test.cpp`), its reports and what starts it as Linux's and SDL's drivers and published descriptions have them, **not from a pad**: every button alone, sticks, triggers, let go, pulled out |
| `personas` | the notes on the personas and their walks have the form that the persona review reads ([`tests/personas`](personas/README.md)), and it finds them all |
| `uigraph` | the menus as a graph ([`tools/uigraph`](../tools/uigraph/README.md)): its measures on small graphs, against the plainest way to work each out; the menus walked with two TGs, with every way in and out there; and faults planted in them, which it must name (a screen with no way out, or only by Home, a command that writes over a file unasked, a refusal at the end of a walk, a railroad, a control that does not do the same each time) |
| `usbaudio` | sound to a USB audio interface ([`src/audio/usbsound.cpp`](../src/audio/usbsound.cpp)): our driver through Circle's whole USB stack on `xhci`'s made-up controller, to made-up interfaces with real ones' [descriptors](host/usbaudio/devices/): the setting, rate and volume chosen, every frame once and in order, its MIDI; each transfer failing or the plug pulled in turn, bytes changed, feedback that lies ([`notes/usb-audio.md`](../notes/usb-audio.md#what-was-tested-and-how)) |
| `usbaudio-long` | the same for longer: an hour of sound counted at four rates, for adaptive, synchronous and asynchronous interfaces on slow and fast USB; 10,000 damaged descriptors |
| `gadget` | the Pi as a USB MIDI device (`usb.gadget`; [`circle-usb-gadget.diff`](../src/patches/circle-usb-gadget.diff)), which QEMU cannot be: Circle's gadget code against a made-up controller and a computer that resets the bus, configures it again, plays early, sleeps and does not read: a note goes both ways after each |
| `spi5` | a Pi 5's SPI ([`circle-spi-rp1.diff`](../src/patches/circle-spi-rp1.diff)) on a made-up controller: long writes while other tasks take the CPU, a transfer's own clock and mode |
| `tgqueue` | a TG's event queue keeps room for what ends sound: key ups, notes off, panic, a pedal let go, behind a flood of controls; its lock on Dexed's setters, from two threads; what each pedal holds, and that a panic, notes off, mono and a voice load do not click; a new volume is there in 5 ms; a panic leaves no gain reduction |
| `races` | the engine with five synth cores, the recorder, the venue EQ and the USB output's queue, with a thread for each core, under ThreadSanitizer: what two cores touch at once with nothing that says so. The kernel's `volatile` words and barriers are told to it as they are ([`model.cpp`](host/races/model.cpp)), so a missing barrier is found, which this computer would never show. No note hangs after it, and what was recorded is in order. 4 seconds of random work with a seed of its own, which it prints: `races-test.sh 60 SEED` for longer, or the same again (random threads: not quite the same) |
| `licence` | a kernel and a patch editor without the synths under the GPL version 3 only (`tools/synths.sh -o`) have nothing of them, and nothing else in the sources is under one version only |
| `marks` | what is shared between contexts says so: the form of each `SHARED:` and `STEPS:` mark, that its guard is there, and no `volatile`, lock, atomic or critical section without one (`tools/shared.py --check`); the form and the number of the `CRITICAL` ones; and that it finds each of those, put into a copy |
| `hd44780` | [`circle-hd44780-fast.diff`](../src/patches/circle-hd44780-fast.diff): Circle's HD44780 driver as released and as patched, driven through `CCharDevice` with the same random writes (runs, clears, line clears, newlines, font definitions) at eight sizes, into a simulated PCF8574 and HD44780 decoding the I2C bytes: the display the same after every step, at least 3 times quicker, the HD44780's times between instructions kept; a transfer lost puts no character in another's place, and is told; a display left in any state (a restart that leaves it its power, a transfer cut) shows what a driver new to it writes |
| `ssd1306` | [`circle-ssd1306-changes.diff`](../src/patches/circle-ssd1306-changes.diff): Circle's SSD1306 driver as released and as patched, driven through `CCharDevice` with the same random writes at 128x32, 128x64 and 132x32, into a simulated SSD1306 decoding commands, window and data from the I2C bytes: the display the same after every step, at least 4 times fewer bytes; at 132x64 the patched one against itself sending the whole frame, under the sanitizers; a transfer lost is put right by the next write, and is told; every row and character code; on and right again after its power went |
| `recorder` | recording ([`audio/recorder.cpp`](../src/audio/recorder.cpp), [`audio/wavsave.cpp`](../src/audio/wavsave.cpp), [`support/runwriter.h`](../src/support/runwriter.h)): once and loop modes, a counter recorded so the order is checked across the wrap, the stereo swap undone, 1, 2 and 8 channels, clips; the float and 16-bit WAV headers by a strict parser (and Python's wave), the dither unbiased, white and at TPDF's level; whole-sector writes spread over runs of every size; a looped recording saved through scattered runs and read back |
| `recordlua` | the recorder's Lua over made-up natives: a loop's save that a pulled or full drive ends half way is saved again whole; a start asked for after a reset in the middle of a take; and that a synth gets the memory of sounds that no other uses |
| `fatfs` | our changes to Circle's FatFs, on a disk in memory: a power cut after every sector of a save (`f_replace`), in folders of many lengths, leaves the old file or the new, and no two names on one file's clusters; what a cut rename left is removed without its file; a card error leaves no file locked, and one that costs a file a part is said to who writes that file, though another was read then; a large file's removal lets go of the volume's lock; a card that takes no more writes can be read; a torn exFAT entry hides no other. And with [`support/diskio.cpp`](../src/support/diskio.cpp): the card written to on a PC meanwhile, and the next saves; a USB drive read while the card is looked at after an error |
| `bulkfile` | a recording's file ([`support/bulkfile.cpp`](../src/support/bulkfile.cpp)) on Circle's FatFs, a disk in memory (FAT32 of 512-byte and 32 KB clusters, exFAT): finding a contiguous run allocates nothing, no step of reserving makes more than 1 MB of chain, one run on an empty volume and several on a fragmented one, read back as written; an abort part way and a volume that fills up give every cluster back |
| `filework` | the files that Lua's jobs read and write beside the main loop ([`src/support/filework.cpp`](../src/support/filework.cpp)) on Circle's FatFs, with two tasks that take turns: a disk that pauses in each operation, one that fails at any, a power cut after any sector, a full one, Lua started again at any moment |
| `takes` | recordings written while they are played ([`core/takewriter.cpp`](../src/core/takewriter.cpp), [`support/growfile.cpp`](../src/support/growfile.cpp), the recorder) on Circle's FatFs, with the sanitizers: the power cut after sectors of all kinds (`long`: after each), the mend at the next start (the header's sizes in every format; cut itself, or its card failing at each command), no take without its note, a volume that fills up, WAV's 4 GB, a card slower than the sound, one that fails, is read-only or goes; and saves with the sound muted ([`core/savewriter.cpp`](../src/core/savewriter.cpp)), cut and failing in the same ways. 25 s; `long`, some minutes, is in `medium` |
| `sound` | HDMI's second output: the drift resampler ([`core/driftresampler.h`](../src/core/driftresampler.h)) against simulated clocks, ±150 ppm, and a main device up to 768 ppm slower or faster than HDMI; chunks of 64-2048 frames: never dry once settled, the correction on the rate, a sine's purity, a stall recovered |
| `dmasound` | [`circle-sound-unstuck.diff`](../src/patches/circle-sound-unstuck.diff): Circle's sound DMA code against a simulated DMA, as PWM, I2S and HDMI use it: in step with the control block read late or not; in step again after 1 to 4 missed chunk ends, and counted; both buffers silent at a halt (PWM's half way, HDMI's status bits kept) and at a hang of core 0, after which it plays on; a sample rate HDMI has no code for |
| `ansi` | [`tools/ansi2lua.py`](../tools/ansi2lua.py): colours, cursor moves, the wrap, SAUCE and iCE, erasing, UTF-8 and 256 colours, cell by cell, and each picture read back by LuaJIT; [`examples/pictures/make.sh`](../examples/pictures/make.sh) makes the committed pictures |
| `ini2lua` | the ini converter's output for every settings and performance test case and the last shipped ini files, against `tests/expected/ini2lua-*.gz` (`FREEZE=1` accepts it); each converted performance as MiniDexed writes it; each board preset loads with no warning |
| `pysyntax` | every Python file parses as Python 3.10, the CI's: no f-string that only 3.12 takes |
| `hostnet` | the simulated Pi's sockets ([`tests/hostkernel/hostnet.cpp`](hostkernel/hostnet.cpp)) wait as Circle's do: a receive and a send end after their timeouts with Circle's errors, `MSG_DONTWAIT` never waits, other tasks go on meanwhile |
| `mdx` | [`docker/mdx.py`](../docker/mdx.py), the Docker image's commands, with no Docker ([`docker/test-mdx.py`](../docker/test-mdx.py)): `--no-src` leaves nothing of a source synced before, and keeps what was built; which Pi `test --pi` means; an mDNS answer whose names go round in a ring or out of the packet is refused, at once |
| `luasyntax` | every Lua file in the repository parses as LuaJIT's Lua 5.1 (no `//` or bitwise operators): the tests, examples and card files the build does not compile |
| `lualint` | mistakes in Lua that show only when their line runs, found without running it: globals by accident (a local function used above its definition, a misspelling), natives, members of a module and fields of a C type that are not there, format strings and natives with too few or too many values, arguments and results that are lost, `x and false or y`, a native's 0 taken for false, locals never read, a failure not looked at (its header has the list). A file that means a global says so in a comment. And that the settings, the cores and the display need nothing of the synth above them ([why](../notes/architecture.md#how-the-lua-modules-hang-together)) |
| `perfs` | performances loaded, saved, undone and taken from, with the menus and scripts, in the real Lua over made-up natives and a folder as the card: nothing is lost, whatever is asked meanwhile, and requests end as if done one by one; a start-up performance that cannot be read; a Pi that plays one TG |
| `saves` | what a save leaves when the card fails, once or for good, or the power goes, at each thing it does to the card: voices and what is beside them, performances, scripts, checkpoints, the settings added to. It says so, the files are the old ones or the new, and the same save again does all of it. And what a card that cannot be read for a while may cost: it is never taken for one without the file (MIDI learn's, a performance, a voice's extension) |
| `kept` | what a performance's file has that this version does not understand (settings, choices, values past their range, waves, whole voices) is there after a save, as Lua and as JSON, unless it was set since |
| `released` | nothing the releases' performances may have is gone, or has another kind, default or narrower range, for every synth core that is no draft ([`tools/released.lua`](../tools/released.lua), the record in [`tests/host/released/record.lua`](host/released/record.lua)) |
| `generated` | every file made from another and committed is as [`tools/generate.lua`](../tools/generate.lua) makes it now, which also makes them; and it stops at a row that it does not understand |
| `segments` | HT16K33 layouts, commands, numbers, timed views, ownership, retries and walkthrough confirmation. The host panel suite checks the real bus calls against simulated backpacks. |
| `i2c` | [`lua/i2c.lua`](../src/lua/i2c.lua) and [`lua/spi.lua`](../src/lua/spi.lua): what they send from a string and a table, the buffer long enough, a transfer too long refused |
| `net` | [`lua/net.lua`](../src/lua/net.lua): each service's ports (moved, a script's own), one refused or failed not published, a link that drops while a new mDNS name is chosen |
| `ble` | Bluetooth LE MIDI ([`src/ble`](../src/ble/README.md)): what its Lua says and does; NimBLE with our port and services, on a made-up controller: found, connected, played, sent to; hundreds of links of bad packets and bad controllers under the sanitizers. Skipped without `BLE=1 tools/submod.sh`, but for the Lua |
| `ble-long` | the same with 10,000 hostile links |
| `applemidi` | the RTP-MIDI packet parser: packets late, repeated, lost or from a new count, a SysEx in segments (some lost), mutated packets under the sanitizers |
| `tgpresets` | each TG preset and alias as [`config.lua`](../src/lua/config.lua) resolves it, the file's own settings replacing a preset's; the sample rates that HDMI and a Pi 5's DAC have |
| `hooks` | every hook point that a module runs is in `hooks.Builtin`, which the table in [`docs/using_lua.md`](../docs/using_lua.md) is made of |
| `submodules` | the circle-stdlib that git records (and GitHub shows) is the one that [`tools/submod.sh`](../tools/submod.sh) checks out |
| `sysex` | the script and performance SysEx's command numbers and statuses in [`tools/lua-sysex.py`](../tools/lua-sysex.py) are [`upload.lua`](../src/lua/upload.lua)'s (by the patch editor's schema, which `generated` checks) |
| `doclists` | the lists the docs keep by hand are the code's: the actions and the settings that apply at once ([`docs/configuring.md`](../docs/configuring.md)), the modules ([`src/lua/README.md`](../src/lua/README.md)), the patches ([`notes/upstream_patches.md`](../notes/upstream_patches.md)), the notes ([`notes/README.md`](../notes/README.md)), each with its summary at the top, these host tests; and that each folder has a `README.md` which names the files it answers for |
| `docsamples` | the examples in the documentation ([`docs/`](../docs/), the top-level README): each piece of Lua parses, and each that sets settings is taken by [`config.lua`](../src/lua/config.lua) without a word; and every item of the menus is in [`docs/configuring.md`](../docs/configuring.md#the-menus) |
| `doclinks` | each relative link in the Markdown files leads to a file or folder in the repository, and to a heading that is there; so do the paths in the notes' diagrams |
| `deploy` | [`tools/deploy.py`](../tools/deploy.py) against a small fake FTP server: a server still busy tried again, a file that is not there told apart from one that could not be fetched, and what the hardware scripts do then; a kernel on trial (`try`) on a made-up Pi: one that comes up, one that hangs, a copy that is not whole, a reboot that is not taken; `lua-sync` |
| `release` | what a release's zips have beside the card ([`tools/stage-extras.sh`](../tools/stage-extras.sh)): every tool that the docs tell users to run is there, and starts |
| `prform` | [`tools/pr-form.py`](../tools/pr-form.py), which CI runs on each pull request: a complete form passes; one with any heading or field missing or empty, no model version or effort, nobody named, or opened by a bot does not |
| `bootguard` | the boot-loop guard and the boot's modes ([`support/bootguard.cpp`](../src/support/bootguard.cpp), [`bootmode.cpp`](../src/support/bootmode.cpp), [`keptram.cpp`](../src/support/keptram.cpp)), each boot a process: the levels after halts, power cuts, halts after the first minute and quick reboots on purpose; a count left on a card that is then locked; the reset button's pin, also one set together with a mode that locks the card; a mode asked for with minutes; hangs, told from switch-offs by their mark; every row of four boots that each end in one of nine ways, and longer ones, against the guard's table; then 10,000 boots, of every kind of fault and of 400 users with none |
| `blackbox` | the black box ([`support/blackbox.cpp`](../src/support/blackbox.cpp)) with a 64-bit Pi's page and a 32-bit one's: read back after a reset, its rings and its log going round, repeats counted, and bits changed in it, under the sanitizers; a hang's mark; a crash before boots that cannot write it down |
| `safeboot` | the settings of each safe-boot level ([`config.lua`](../src/lua/config.lua)): the file's, the last good ones, those without the network and the screen, the defaults; and `boot.mode` through each, asked for and refused; the reset button's pin; values that stopped a boot held to what is safe |
| `bootmodes` | the table of the boot's modes ([`bootmodes.lua`](../src/lua/bootmodes.lua)): the same names in C++, the schema and the tools; the settings it holds; the docs' table; and what each mode comes to, at each safe-boot level, from a file and a board that ask for everything |
| `card` | a reboot asked for while a recording or a performance is saved ([`card.lua`](../src/lua/card.lua)): it waits, not for ever, and at once if asked again; when settings become the last good ones, and when a safe boot restarts by itself ([`main.lua`](../src/lua/main.lua)) |
| `inflate` | the decoder of the built-in Lua modules ([`support/inflate.c`](../src/support/inflate.c)): every module and generated data at every zlib level and strategy; damaged and cut-short streams under the sanitizers |
| `mdns` | [`lua/mdns.lua`](../src/lua/mdns.lua): the messages sent (as the C++ publisher it replaced sent them, byte for byte), what a message says about a name, 60000 damaged messages, when it probes, announces, answers and says goodbye |
| `tcpip` | the network: Circle's TCP/IP stack as patched (`circle-tcp*.diff`), the FTP server, the telnet console and RTP-MIDI, against simulated hosts on a clock of its own, under the address sanitizer: damaged packets, clients that vanish, reset or are killed at any moment, lost packets, absent hosts, a new address, hosts beyond the subnet; 4 rounds of random clients (`tcpip-test.sh fuzz SEED...` for more) |
| `wpa` | Wi-Fi: the supplicant (hostap) and its driver for Circle, as patched (`hostap-*.diff`), against a made-up chip and an access point that does the whole WPA2 handshake, on a clock of its own: what is joined and what is not; damaged beacons and handshakes, and commands that fail (`wpa-test.sh fuzz SEED...` for more). The chip itself is only on a Pi |
| `rtpjournal` | the notes off, pedals and wheels an RTP-MIDI recovery journal gives ([`net/rtpjournal.cpp`](../src/net/rtpjournal.cpp)), and 200000 damaged ones under the sanitizers |

[`tests/run-all.sh`](run-all.sh) runs the QEMU part: it makes the test SD card
([`qemu/make-sd.sh`](../qemu/make-sd.sh)), then each test in turn. Each QEMU run is killed if it
passes its time limit. A fuzz's report ends with `NAME: verdict PASS` or `FAIL (why)`;
[`run-fuzz.sh`](run-fuzz.sh) also fails on a Lua error in the log the fuzz did not make on purpose, or
the watchdog stopping Lua.

The folders: [`host/`](host/README.md), [`lua/`](lua/README.md) (the in-kernel tests), [`hw/`](hw/README.md) (a real Pi),
[`simusers/`](simusers/) (made-up users for the walkthrough, 200 of them in the full tranche: [`notes/simulated-users.md`](../notes/simulated-users.md)),
[`personas/`](personas/README.md) (the personas' review, by agents), [`expected/`](expected/README.md), [`cmd/`](cmd/) (the console commands that the suites send) and [`data/`](data/) (the tests' start-up
performance, and the last ini files of the C++ version). The `gen-*-tests.py` make test cases for the card.

## Results

Output is compared with the expected output in [`tests/expected/`](expected/) (gzipped).
A difference prints the first lines of the diff and marks the test FAILED.

- Logs: `qemu/out/NAME.log` (the serial log) and `qemu/out/NAME.trace`
  (the trace lines compared).
- What [`tests/test.sh`](test.sh) ran: `qemu/out/tranche/NAME.log`, by the names in `tranches.txt`.

When a change is meant to alter the output, check each difference, then
accept the new output:

```
FREEZE=1 tests/run-all.sh      # re-freeze everything
```

or copy one result in by hand, e.g. for an in-kernel test:

```
gzip -9n < qemu/out/test-NAME.hash > tests/expected/test-NAME.gz
```

## Running one thing

After a build ([`qemu/build.sh`](../qemu/build.sh)) and an SD card ([`qemu/make-sd.sh`](../qemu/make-sd.sh)):

```
tests/run-all.sh eq menu smoke          # some tests or suites, compared as the suite does
tests/run-menu.sh                       # one suite
printf 'test eq\nquit 0\n' > /tmp/t.cmd && tests/run-qemu.sh /tmp/t.cmd   # one in-kernel test, by hand
qemu/run.sh -t 30                       # boot for 30 s, log on the terminal
qemu/run.sh                             # interactive console: Ctrl-A X quits
```

The console takes the commands in [`src/lua/console.lua`](../src/lua/console.lua) (`help` lists them):
`lua CODE`, `test NAME`, `menu up`, `midi ...` and more.

## Adding a test

- **In-kernel:** add `tests/lua/NAME.lua` with `M.run(log)` returning true on success (copy
  [`tests/lua/eq.lua`](lua/eq.lua)). `tests/run-all.sh --host NAME` runs it here. Its checks go through [`tests.check`](lua/check.lua); only
  data that is too much to write as checks is logged and frozen (`log("= ...")` lines, `FREEZE=1`).
  If it makes Lua errors on purpose, or needs a longer time limit, say so in [`tests/lib.sh`](lib.sh)
  (`inkernel_errors_ok`, `inkernel_limit`): [`tests/run-all.sh`](run-all.sh) and [`tests/hw/run-hw.sh`](hw/run-hw.sh) both
  read it. A test of the HDMI screen uses [`tests/lua/screentest.lua`](lua/screentest.lua) (the no-screen guard,
  `settled`, `held`: the screen put back after it even if it fails, the key that types a
  character). [`tests/lua/smf.lua`](lua/smf.lua) reads a MIDI file back.
- **Host:** a `tests/host/NAME/NAME-test.sh` (or `tests/host/NAME.sh`);
  [`tests/host/run.sh`](host/run.sh) finds it. [`tests/host/lib.sh`](host/lib.sh), sourced first, gives a work
  folder and the paths, and skips the test without the submodule it needs
  (`need_upstream`, `need_circle`). Something that may hang goes through [`tests/limit.sh`](limit.sh),
  which counts processor time: a plain `timeout` ended sound tests on a busy computer. Exit 0 if it passes, 77 if it cannot run
  here (say why on the last line), anything else if it fails. Add it to the
  table above.

## Limits

- QEMU emulates a Pi 3 only, with no audio output: the sound is tested on
  the host, and Pi 4/5 specifics only on hardware.
- QEMU 8.2 carries little of the network ([`notes/build.md`](../notes/build.md)): the QEMU tests check its bring-up,
  and the host test `tcpip` the protocols.

More detail: [`notes/build.md`](../notes/build.md) (building, QEMU options, debugging).
