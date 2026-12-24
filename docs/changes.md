# What changed, release by release

The newest first. What LuaMiniDexed does as a whole is in the
[README](../README.md); where it differs from the original MiniDexed is
[there too](../README.md#coming-from-minidexed).

## Since lua-1.5

**If you are upgrading:**

- FTP's `QUIT` and `BYE` no longer reboot the Pi, so any FTP client can be used. `SITE REBOOT` reboots it.
- A MIDI System Reset puts the tuning back to the settings'.
- A setting a script changes with `config.set` goes back when the script is unloaded. At hook points that only tell of something, returning `true` no longer stops the later handlers.
- Each script has globals of its own now, kept while it is loaded again and cleared by a System Reset. Scripts that shared something through a global should `require` a module. A MIDI handler that fails takes the script's other MIDI handlers with it, and the notes the script had on end; its tasks and menus go on.
- A setting whose value lost its quotes, or a line above its section's table, is a problem now: the card's file is not taken as the last good one.
- A MIDI System Reset on the DIN input takes two within a second: one alone may be noise on the line. Over USB and the network one is enough, as before.
- GPIO pins are 1 to 27: those only a Compute Module has are refused. The least `sound.sample_rate` is 22050, and the least `spi.clock_khz` 1000.
- Your own copy of `menu/layout.lua` on the card has to be made again. Scripts that call `native` directly may need new names: a function that both read and set is now two, `..._get` and `..._set`.

**What is new:**

- **Sound:**
  - **An overdrive for each TG** (`overdrive`, 0 to 60 dB): a warm saturation before the volume and the filter, with the level made up again. TG menu: Overdrive.
  - **Oversampling** (`engine.oversampling`, 2 to 32 times; the presets `"32x32x2x48"`, `"16x32x4x48"`, `"8x32x8x48"` and `"8x16x16x48"`): each TG's sound is made at a higher rate and filtered back down, so bright, high notes lose the tones that do not belong to them. Off unless you set it ([Oversampling](configuring.md#oversampling)).
  - **Two more filters for each TG:** a state-variable filter and a ladder, both with drive.
  - **Morph waves** in the spirit of the CZ-101's: `czsaw`, `czsquare`, `czpulse` and `czdouble`, with `waves.define_morph` for your own.
  - **Algorithms of your own** (33-128): any arrangement, including feedback loops through several operators.
  - **The DX7II's and TX802's voice features:** key curves, the pitch EG's range and velocity switch, and random pitch.
  - **An operator's level as a modulation target** (`op1.gain` to `op6.gain`), and LFOs that start again at each note.

  All of these are described in the [README](../README.md#features-in-detail). A voice that uses none of them sounds as it did, bit for bit.
- **More notes again:** the engine plays a DX7 voice's notes in about two thirds of the time on a Pi 4, and starts each one in about half, with the same output, bit for bit. (24 voices: 1.2 µs a note for each 64 samples, 1.9 µs before). With every effect on and every key struck at once, 64 TGs of 32 notes take about 80% of a Pi 4's time, where they took all of it. It is for notes on the DX7's own algorithms and sine; other waves and algorithms cost what they did.
- **The plate reverb sounds different:** it is modulated now, as it was always meant to be. Its LFOs never moved, so its tail stood still. Performances that use it (the default reverb) have a livelier tail.
- **Recording:** the output recorded to memory as it plays, and saved as a WAV file (32-bit float, or 16-bit) to the card or a USB drive (FAT32 or exFAT, mounted when plugged in; a light on the HDMI screen). Once (start and stop) or loop (always recording: a save keeps the last minutes). The sound waits while the file is written, about 2 s a minute on a card with large clusters ([Recording](configuring.md#recording)).
  - Beside each WAV: a MIDI file of what came in and what each TG played, timed to fit it, and the performance as it was when the recording started.
  - `record.source = "dry"` records the TGs before the effects.
- **A MIDI file player:** plays a `.mid` file (a recording's, or a DAW's) as if it came in, through the sound as it is now or the recording's own, and can record it again as it plays ([Using Lua](using_lua.md#playing-a-midi-file)).
- **Quicker displays:** an HD44780 is written about 4 times quicker, and an SSD1306 is sent only what changed, so MIDI waits less for the display (checked against simulated displays, not yet on real ones).
- **The release image is 7.5 GB** with 32 KB clusters, for room and speed for recordings; it fits any card sold as 8 GB.
- **Game controllers:** up to four USB game pads work the menus, and can play notes, send CCs and run actions. The HDMI dashboard shows when a USB MIDI device, a PC keyboard or a game pad is plugged in.
- **Examples:** `dx7eg.lua` works out the DX7's envelopes in Lua with the engine's own arithmetic and moves each operator along them, so an envelope can have more stages, loop or follow MIDI. `lfos.lua` runs five LFOs at once on one TG.
- **The dashboard's squares show use as well as presence:** a device or network service is orange when it is there and green while it is in use.
- **The dashboard shows the recorder** (recording, once or loop, how much it holds, a save as it goes, and the next file) and the TGs' oversampling. Recordings are named `0001.wav`, `0002.wav`, ...
- **The dashboard's colours are a setting** (`screen.theme`: plain, midnight, neon or ember).
- **The menus are a table** (`layout.Menus`) that `SD:/lua/startup.lua` can reorder, rename and add to ([Using Lua](using_lua.md#a-menu-item)).
- **The patch editor** has a Phone layout for a small touch screen, starts in the layout that suits the window until you pick one, has a Flat theme (navy, cream, orange and coral), and Unison no longer asks first (Undo puts it back). It now keeps the key curves, random pitch and pitch EG settings, and a performance's TGs past its eight, which it used to lose without a word.
- **mDNS:** a unit whose name another host already has takes an animal's name of its own, chosen from its serial number (`MiniDexed-Rabbit.local`), and keeps it. A script can announce services of its own (`mdns.publish`).
- **Read-only and iron** (`boot.mode`): the SD card locked from power on to power off, so that a power cut cannot damage it. Iron, for the stage, also turns off what a performance does not need: FTP, live reload, scripts over MIDI, new USB devices. `reboot normal`, a menu, a SysEx message or a button opens the card for one boot ([Read-only and iron](configuring.md#read-only-and-iron)).
- **More in Problems:** a sound device or USB that did not start, a performance file whose name has no number, and an effect that had to be cleared because the sound it was given was damaged. With USB failing, the network now starts all the same.
- **A display that lost its power,** or that a restart of the Pi left on, is started again and written whole: an I2C one within two seconds of answering, any of them at a full reset. An SSD1306 of 64 pixels shows all four rows.
- **A display set up without restarting:** its type, pins, address, rotation and size apply half a second after you change them (`set display.type "ssd1306"` on the console), and Problems says if it does not answer. One that is missing at boot is only logged: a card set up for an LCD works without one.
- **`tools/deploy.py try`** boots a new kernel once on trial (the firmware's tryboot), and installs it only if it comes up; a kernel that hangs is reset and the old one boots.
- **The release image is ready to play:** 16 TGs of 32 notes, oversampled twice (the new preset `"16x32x2x48"`), on a Pi 4, always recording the last 15 minutes, with the network on once your Wi-Fi's name and key are in `wpa_supplicant.conf` ([Quick start](quickstart.md)).
- **The current performance again, as saved** (the action `perf_reload`, for a button, a key or a menu; `performance.reload()`): for a TG turned down, muted or put on another channel. A MIDI System Reset leaves those as they are, as it did.
- **Save, New with the bank full** goes to the next bank with room, or a new one (`005_User`), and the message says which. Choosing another bank to save in used to load a performance from it, and the unsaved sound went.
- **The MIDI activity light stays on while a recording is saved** and MIDI waits.
- **The dashboard's title** shows the version, its date and its commit.
- **Reliability:** a sixth bug hunt, by reading, by fuzzing on a Pi 4 and in QEMU, and by failing each part of the hardware in turn. Among the faults fixed:
  - **Halts:** a client that left just as telnet or FTP took its connection; a USB MIDI message on a cable the device does not have; `mdns.publish` before the network was up; a sample rate HDMI cannot carry; a Pi with a broken Wi-Fi chip, which halted at every boot.
  - **Sound:** a halt silences the output at once instead of repeating the last few milliseconds of it for as long as it lasts; a DMA interrupt that came late no longer leaves the sound buzzing; a voice whose numbers went wrong silences its own TG for one chunk instead of the whole mix.
  - **Notes left hanging** by a full queue, a keyboard whose cable or network went, a changed MIDI channel or note map, the pedals, a script that failed, or a recording's save.
  - **USB:** a stick that fails, is pulled out while written, or is full; a recording saved to a stick is whole or an error says so; a device that comes and goes on a bad cable; the Pi 4's USB controller starts again after a transfer it gave up on. A supply voltage too low is a problem.
  - **The card:** an upload or save cut off at any moment leaves the old file or the new one, never neither: the kernel's and `config.txt`'s too. A card that stops answering no longer stops everything. A long file deleted no longer holds up the sound of a save.
  - **The network** comes back by itself: after the router restarts, the cable moves or the lease goes; a long download survives lost packets; Wi-Fi commands have a time limit; clients that vanish leave nothing behind.
  - **Boot:** Lua that cannot run at all is silence and a restart, not a dead unit; a safe boot without the network restarts normally once nobody has used it for 10 minutes; the count of failed boots is no longer lost or raised by the wrong things (power cuts alone, a changed settings file); a pin held low cannot keep it resetting; settings that asked for more memory or a shorter time than works are kept in bounds.
  - **Scripts:** one that holds everything up is unloaded, rather than the Pi reset again and again; `pcall` in a loop cannot dodge the watchdog; `io.read` returns at once; a file left open by a script is closed for it.
  - **Full reset** puts every TG setting and controller back, so that it always ends with sound, and starts the display again.
- **Reliability, before that:** a fifth bug hunt, and a review of the whole code. Among the faults fixed:
  - a USB MIDI keyboard whose endpoint stalled once stayed silent until a reboot (Pi 4), and only the first USB PC keyboard was used;
  - a script that looped in a card module at boot, or in a pattern match, held up the Pi: the Lua watchdog now runs from the start of the boot, and a boot that keeps failing comes up in safe mode;
  - RTP-MIDI ignored its recovery journal, so a lost packet could leave notes hanging; MIDI panic now also stops the demo, and is applied in order after the notes before it;
  - a stream of controller messages could lock the menus;
  - an upload cut short by a reset or a power cut could leave a file half-renamed; open files can no longer be removed or overwritten;
  - a power cut in the instant a save or an upload was put in place could leave two names on one file, which was then lost as other files were saved; Save as new could replace a file copied over FTP since the bank was listed; a voice stored in a bank that could not be read just then emptied the rest of it; and Export JSON replaced another bank's performance of the same name (the files are now `BANK_NUMBER_NAME.json`);
  - any telnet connection took the console over, and some telnet sequences swallowed all input;
  - a network service whose port another had already taken was started anyway;
  - undoing a performance load, then saving, overwrote the other performance; a save dropped the TGs past this Pi's count and the settings of scripts not loaded; and an aborted or failed save of a loop recording lost the take;
  - moving the volume or expression pedal undid a modulation of the other, a voice struck again on the MkI and OPL engines clicked, and an operator's gain could leave a note sounding for ever;
  - an encoder that missed a step stayed half a click out from then on;
  - a late or repeated RTP-MIDI packet could leave a note hanging;
  - HDMI at 4K60 could halt the Pi, some SSD1306 sizes the settings allowed did not work, and a stuck I2C device held up every bus.

## Since lua-1.4.1

- **The HDMI screen**: plug in a monitor or TV and it shows the dashboard at boot: the performance and tempo, a table of the TGs (idle ones greyed), the output levels, the notes playing on an 88-key strip, the CPU's load and temperature, and whether the encoders, the LCD and the DAC have been found. The menus appear as an outline worked from the PC keyboard, with search, typed values and undo; F1 shows the keys. A Lua console and the system log (paged with Shift+Page Up/Down) share the screen. `screen.dashboard` chooses the layout script, `screen.blank_after_ms` blanks it when idle, and `screen.enabled = false` turns it off at no cost.
- **Sound to HDMI as well:** with the screen on, the sound goes to the monitor's speakers as well as to the DAC or headphone jack (`sound.also_hdmi`), resampled to follow HDMI's own clock.
- **TG presets** (`engine.preset`): one name sets the number of TGs, the sample rate and the chunk size (and, for some, the notes per TG): `"TG16 48kHz"`, `"TG32 96kHz"`, `"TG64 48kHz"` and so on, with the aliases `default`, `super-safe` and `risky`. Anything set in the file itself wins ([Configuring](configuring.md#tg-presets)).
- **Up to 64 TGs, experimentally, on a Pi 4**, and a Pi 4 or 5 now starts with 32. The engine is faster again: the TGs are shared out among the cores, a note's blocks are worked on together, and the compressors run four TGs at once.
- **A welcome message** on the LCD (`display.welcome`) until the first input.
- **The chorus** takes stereo in, with a delay line for each channel.
- **Scripts** can read the build (`require "buildinfo"`), tell when someone is at the controls (the `ui.input` hook) and check the devices found (`require "hardware"`).

## Since lua-1.4

- **More notes:** the synth engine plays about a fifth more notes in the same time on a Pi 4 (24 voices from the Soundplantage performances: 2.2 µs a note for each 64 samples, 2.7 µs before), with the same output, bit for bit. Each note's feedback operator is a long chain of dependent steps, so four notes' are now worked on together, and the notes are summed as integers.
- **Reliability:** a third bug hunt, of the card, the hardware inputs, and the engine under hostile settings. Among the faults fixed:
  - an effects route into a bus nothing else used (delay to reverb, with the reverb off) stopped the kernel;
  - an SPI clock under 4 kHz (allowed by the settings) or a long SPI transfer stopped the Pi at every boot;
  - a data file of LuaJIT bytecode (a performance, a checkpoint, the settings) could crash it; a start-up performance whose load failed left every TG silent;
  - unplugging a USB MIDI keyboard with keys or the sustain pedal down left the notes sounding, and a USB device that stopped taking messages held up the main loop for seconds;
  - a chunk size that was not a whole number of 64-frame blocks played out of tune and clicked (it is now rounded, with a warning);
  - mono with fewer voices than keys held kept the first note, and a key transposed below note 0 played a thump;
  - an empty (0-byte) settings file, as a write cut short leaves, replaced the last good copy kept for just that case;
  - the reset button or MIDI LED set on an I2S DAC's pin silenced it;
  - an LFO's start state was left as memory had it, so a voice could sound slightly different from boot to boot.
- **More reliability:** a fourth hunt, of the Lua runtime, the scheduler and tempo, and the curves:
  - a script that set the global `debug` (as a flag: `debug = true`) halted the Pi, at every boot if the script was on the card, and stopped MIDI and the timed tasks;
  - a note played to several TGs, then a fast run of controller messages (a mod wheel), could leave its note off out of the TG's queue: the note hung;
  - after about 95 hours on a Pi 4 the microsecond clock jumped back to 0, and timed tasks (note offs a script scheduled too) stopped for as long again;
  - a note off a script timed with `tempo.after` never came while a DAW looped back before it;
  - a long curve (hours) ran slow and, after about 9 hours, stopped;
  - a timed task at a time of NaN held back every task after it;
  - a script on the card that could not be read was left out, not replaced by its last good copy as an empty one is.

## Since lua-1.3

- **Compressors:** each TG's compressor now has its threshold, ratio, attack, release and pre-gain (it had only on and off), and a new compressor on the whole mix comes last in the effects, off until enabled (by default gentle: -12 dBFS at 2:1). An older performance's `compressor = true` still loads.
- **Stereo:** the whole mix's width (0 mono, 1 as it is, 2 twice as wide) and position, as an effect after the EQ. The modulation matrix can move them: an LFO on `stereo.position` pans the whole mix.
- **Phase** (a TG setting): where each note's oscillators start. `random`, the default, starts a new note's silent operators at a random phase, so a unison sounds the same from the first note. Before, its TGs started in phase and the sound changed suddenly after 20-30 notes. `sync` starts them at zero, as key sync does. A note that several TGs play now starts in all of them in the same audio chunk.
- **Pitch bend steps and portamento fixed** (upstream issues #917 and #916): with a bend step, the wheel bends in steps of that many semitones up to the bend range (it always bent an octave, and a 7-bit wheel stopped a step short). Portamento's fingered mode glides only between held keys in mono; it used to turn portamento off. CC 65 is now the portamento switch.
- **Values changed from outside are shown** (#549): a value a CC moves (the CC map, MIDI learn), such as `TG1 Cutoff 64`, is shown for a moment, as SysEx voice edits already were (`display.show_cc_edits`).
- **Envelopes in the modulation matrix** (#576): `eg1`-`eg4`, four-stage envelopes started by the notes, with DX-style rates and levels. They give the DX7II's pan EG (route one to `pan`), or a filter or effect sweep.
- **The Pi over MIDI:** the patch editor (or `tools/lua-sysex.py`) sends a performance to the Pi, where it plays at once and can be saved. It also gets the Pi's current performance back, and sends scripts. A performance can name the scripts it needs (`load_scripts`): they load and unload with it, from `lua/library/` on the card.
- **The patch editor:** copy a TG and paste it over another (Ctrl+C, Ctrl+V); the DX7, Console and Amber themes; a Wide layout (a TG's groups in two rows, the operators in one); Reset opens E.PIANO 1 in unison on every TG, with no effects, and Unison detunes across ±7 cents; each slider's tooltip starts with the name a script, the CC map or MIDI learn uses for it, and its OSC address.
- **Faster boot:** the built-in Lua modules are also kept as bytecode, the card's sectors are cached, and the settings file is read once. On a Pi 4 the start-up performance plays about 0.2 s sooner than in lua-1.3.
- **FTP:** `ls FOLDER` lists that folder (it always listed the current one). An upload replaces a file only once all of it has arrived, so a failed one leaves the file as it was.
- **Reliability:** more faults found in review and by fuzzing are fixed. Among them:
  - RTP-MIDI packets with running status, or cut short, read wrongly or past their end;
  - program changes ignored on every channel once a performance select channel was set;
  - a TG's MIDI channel changing while keys were held left them hanging;
  - a hung FTP transfer holding a session until a reboot.

  System Reset now also cancels scripts' tasks and reloads the performance's scripts. Saves are atomic: a reset or power cut during one leaves the old file.
- **A pin map** of the GPIO header ([Pinout](../README.md#pinout)): where two encoders, MIDI, an I2C or SPI display and an I2S DAC go, and which pins are left for LEDs and buttons.
- **For script writers:** the natives count slots, voices, encoders, curves and MIDI thru routes from 1, and the console's `encoder` command too. Functions that fail return nil and the reason, not false. `md_safe_mode` is gone: use `require("native").safe`. Upstream's `updater.py` and `miditest.py` are removed, and `syslogserver.py` is now in `tools/`.

## Since lua-1.2

- **The patch editor.**
- **Pan is the right way round:** pan 0 is now left and 127 right, as the performance file says. All earlier versions, including upstream MiniDexed, had the sides swapped, so a performance balanced by ear comes out mirrored.
- **Effects:** a send's gain is now the square of its value, so the default send of 50 is -12 dB, not -24. The reverb's and delay's levels go up to 4 (+12 dB), and the chorus's to 2. **Existing performances sound wetter**: turn their sends down if they are too wet.
- **The CPU guard** now acts before the sound can break up, as the Pi nears its heat limit or an audio chunk nears its time, not only once the Pi has slowed.
- **JSON performances:** a `.json` file in a performance bank loads like a `.lua` one, and the Performance menu can export the current performance for the editor.
- **Reliability:** about 30 faults found in review and by fuzzing are fixed. Among them:
  - notes left hanging when the transpose, note limits or a script's MIDI handler changed while keys were down, and when a voice's own transpose changed (as the editor's slider does);
  - silence after a NaN value (from OSC or a setting);
  - hangs from an empty performance bank or a damaged `.kbm` tuning file;
  - "Save as default" overwriting another bank's first performance;
  - OSC's `/midi/raw` letting the network load scripts even with that turned off.

  Voice banks are now saved safely: a reset during a save no longer leaves a bank cut short. Changing a TG's `delay_ms` while it plays crossfades (about 10 ms) instead of clicking.
