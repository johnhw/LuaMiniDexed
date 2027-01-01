# What changed, release by release

The latest release is first. Find setup and playing guides in the
[feature map](features.md), or follow the [migration steps](quickstart.md#upgrading-from-an-older-minidexed)
if you are moving from the original MiniDexed.

## lua-1.8 (since lua-1.7)

### Before you update from lua-1.7

Follow the [update steps](quickstart.md#updating-to-a-newer-release). A TG that names no synth is a DX7, as before. What may need a hand:

- **From lua-1.6 or older:** old copies of the kernel's Lua modules on the card have to go, if it has any ([which](quickstart.md#upgrading-from-lua-16-or-before)).
  From lua-1.7 on they are known for what they are.
- **Scripts that you copied to `lua/scripts/`,** as lua-1.7's docs had it for `setlist.lua`, go on as they are: the old one runs, and the new one's items (*Add to Setlist*) are not there. Performance → Scripts says *At start* for these now. Delete the copy there, and set the script to *Always*.
- **Some menu items have moved.** In a TG's menu, Edit Voice is near the top, after Voice, Bank, Library and Synth, and Mute/Solo comes after Volume, so the items below are some steps from where they were. Macros come right after Load. A button's `goto:` still works, with an old name too.
- **A long loop recording may be shorter.** A third of the memory for large blocks is now left for the sampler, the pad and the granular synth, so on a Pi with 512 MB a long loop holds a third less than it did. `record.reserve_mb` says otherwise ([how](configuring.md#recording)).

### New synths

- **Each TG can be another synth than the DX7:** TG menu → Synth ([how](configuring.md#other-synths)). They are all on the release's card. They were played on a Raspberry Pi 4; on other models they are built, but not tried.
  The kernels with the DX7 alone are in a zip of their own.
- **Sampler:** soundfonts, SFZ files and WAV files from the card ([how](../src/cores/sampler/README.md)).
  - A folder of WAV files is a drum kit, or an instrument if their names end in notes (`Cello C2.wav`). *Last Take* plays what was just recorded. Any part of a sample can be played, looped, to its end or backwards.
  - SFZ files play with round robin, layers by chance and velocity, and groups that end one another. What a file asks for and does not get is named in Problems ([what is played](../src/cores/sampler/README.md#sfz-files)).
- **Analogue:** two oscillators (sine, triangle, saw, pulse; up to seven of each at once), a sub-oscillator, sync, ring and noise, and a filter for each note that can be driven until it is dense, and sings. It has the DX7's envelopes, scaling and LFO, and one oscillator can move the other as its operators do. In stereo, with 24 voices ([how](../src/cores/analog/README.md)).
- **Pad:** long, soft waves made from the harmonics of a WAV file, or of a computed sound ([how](../src/cores/pad/README.md)).
- **Granular:** any WAV file on the card held, slowed down, frozen or torn apart, in up to 128 grains at once; or a choir, strings, bells, water and wind that are computed. 15 voices ([how](../src/cores/grain/README.md)).
  It can also play grains of what another TG plays, live, with feedback and a freeze: a cloud of its last ten seconds. This part is on trial, and may still change ([how](../src/cores/grain/README.md#what-another-tg-plays)).
- **Electric Piano:** a physical model of tines, hammers and pickups, so it barks when you dig in and sings when you do not. Four instruments, 16 voices, and knobs for the hammer, the pickup and the felt ([how](../src/cores/epiano/README.md)). It is based on Frodhes by Leonardo Mirabal. A kernel with it is under version 3 of the GPL alone.
- **Drums:** a kit on one TG, up to sixteen computed drums on the General MIDI keys, in 12 kits. Each has a tone that falls, a second sine that moves it, noise or cymbals, a filter, and a decay and a curve each for pitch, filter and volume. Drums can be layers of one another, or have a fixed frequency that no key moves. *Drum by Key* goes to the drum you strike. One drum can also play over the whole keyboard, as a bass ([how](../src/cores/drums/README.md)).
- **SID:** the C64's sound chip, a whole one for each note ([how](../src/cores/sid/README.md)). **Retro:** what the chips of old computers and consoles had in common ([how](../src/cores/retro/README.md)).

### Playing and performances

- **A showcase:** bank 126 has performances that each show one thing (a split, macros, waves, an arpeggio, a band, a frozen choir, an electric piano, an old console). Each plays by itself until you strike a key, and the display says what to try ([what each shows](../examples/performances/README.md)).
- **Five macros in every performance** that has none of its own: Brighter, Longer, Reverb, Echo and Darker, in Performance → Macros. They mean the same in each, whichever synths it plays, and at 0 the sound is as it was. `brighter` and `longer` are targets too, for a knob or a route ([how](configuring.md#modulation)).
- **Mute or solo a TG** while you play: Mute/Solo in its menu, and the actions `tg_mute:N`, `tg_solo:N` and `solo_off` for buttons, keys, pads and CCs. The display says so as long as it lasts. No save keeps it, and a performance loaded has every TG heard ([how](configuring.md#the-menus)).
- **Drone,** in every TG's menu: the notes you play go on until you play them again ([how](playing_together.md#a-drone)).
- **Echoes and reverb ring on** into the next performance, if you like: *Performance → Echoes Go On* (`performance.tails`). Only the notes fade out then ([how](configuring.md#performances)).
- **Init Voice for the DX7:** Edit Voice → Init Voice gives a TG the DX7's INIT VOICE, one plain sine, to build a sound from. Undo has the voice before back.
- **Which key a mono TG plays,** of several held: the last struck, the highest or the lowest (`mono_priority`; Note Limits → Priority, once the TG is in mono). Unless you choose, it is as it was: the DX7 plays the highest ([how](configuring.md#the-format)).
- **The set list from the menus:** Performance → Add to Setlist puts the performance that plays at the end of the list (also the action `song_add`; [how](performances.md#prepare-for-the-stage-or-classroom)).
- **Seven new scripts** in Performance → Scripts ([the list](../examples/scripts/README.md)): a *metronome* with a count-in; *Euclidean* rhythms on four lines; a *scale* that lets no wrong note through; a *round robin* that gives
  the keys to some TGs in turn and makes each note a little different; a phrase *phasing* against itself; a *MIDI map* (an input's channel, notes, loudness and controllers changed, or left out); and a *sound cue* that beeps the number of the performance that has loaded.
- **A script that is always there:** Performance → Scripts has *Always* beside On and Off. The script is there whatever performance plays, and after a restart (`lua.always_load`; [how](../examples/scripts/README.md#loading-a-script)).
- **`transpose` is saved with the performance,** where it was at 0 each time.
- **The arpeggiator can play the chord too:** *Arpeggio → Chord Channel*. The keys held sound as they are on that channel, for a bass or a soft pad under the run.

### Sharing, drives and recording

- **Sounds from a USB drive:** a drive with the card's folders on it (`performance`, `sysex`, `controllers`) has its sounds there as it is plugged in: its banks from number 129 on, its voices in the Library, and the samples that its performances name.
  *Performance → USB Drive → Install* copies them to the card, over nothing that is there. Its scripts run only once you say so. The same folders in a zip are a **pack**, to pass on ([how](performances.md#share-sounds-packs-and-usb-drives)).
- **Voices and banks to a real DX7, and from one:** a TG's menu DX7 Exchange. It asks before it leaves out what a DX7 does not have. Not yet tried with a real one ([how](configuring.md#with-a-real-dx7)).
- **Choose the USB drive to record to:** Record → Drive has the drives that are plugged in. `record.target = "MYTAKES"` is the drive of that name, whichever port it is in; `"USB2:"` or `"USB3:"` a second or third one; `"auto"` the first that is plugged in ([how](configuring.md#recording)).
- **An exFAT drive's free space** is known, so a recording says how long there is room for, as on FAT32.
- **Unlocking a read-only card loses no changes:** they are saved on a USB drive before the restart, or you are asked ([how](configuring.md#getting-back)).

### Controllers, tempo and modulation

- **Controller files:** a small file in `SD:/controllers` says what is on a keyboard ("CC 20 is knob 1"), and is used by itself when that keyboard is plugged in. Knobs 1 to 8 move the macros and faders 1 to 8 the TGs' volumes, or what `midi.controls` says. LED rings and motor faders are kept right, with `feedback = true`. MIDI → Learn → Save as File makes one of what you have learnt ([how](configuring.md#controller-files)).
- **Tap tempo:** the action `tap`, for a button, a key, a pad's button or a CC (`midi.cc[20] = "action:tap"`). Tapped in time, it sets the tempo that the arpeggiator, the LFOs and the delay keep to. While a MIDI clock drives, it changes nothing ([how](configuring.md#controls)).
- **The tempo on a knob:** `midi.cc[21] = "tempo"` moves the tempo that plays, a performance's own too. `tempo.bpm` is the setting, for those that have none.
- **More to modulate:** a route can move an LFO's rate (`mod.lfo1.rate`), a route's depth (`mod.route2.depth`), an operator's pitch in a smooth glide (`op1.pitch`) and the numbers of a script's settings (`script.NAME.KEY`). There are 8 envelopes, where there were 4 ([how](configuring.md#modulation)).

### Menus and screens

- **The menus say more plainly what things are:** a filter's cutoff in Hz (`147 Hz`, `Open`), a pan as `L25`, a transposition with its sign, and a word where a value means none (`Off`, `Smooth`, `None`). A sound that could not be loaded and a USB drive taken out are said on the display. Nothing in a file changes.
- **Line 1 says whose value it is** in every synth's menus: `Depth    TG12 R1`, `Rate 1   TG3 Env`. The mark of a mute stands before it: `M:TG3`, or `X:TG3` if the whole output is muted.
- **What can do nothing now is not in the menus:** *USB Drive* with no drive, *Save as File* with nothing learnt, *Found* with nothing found. Delete passes over the start-up sound, and an empty bank says so: save in it.
- **Ctrl+F searches all the menus** on the HDMI screen, and the settings that only the file has ([keys](quickstart.md#the-menus-on-an-hdmi-screen)).
- **A mute is on the HDMI screen:** `MUTED` in the dashboard's volume and large on the stage display, and M or S at each TG in the dashboard's table.
- **Large fonts of your own on the HDMI screen:** put them in `SD:/fonts`. *Stage Fonts*, in the main menu while the Stage dashboard is on, chooses those of the performance's name and the tempo ([how](hdmi_stage.md#import-a-thedraw-font)).

### Patch editor and live page

- **All the synths are in the patch editor,** to edit and to hear ([how](patch_editor.md#other-synths)). The card's showcase is in its list of performances.
- **The live page connects by the network,** by Bluetooth or by a USB serial cable, where it needed a MIDI port: choose *Connected by* ([how](patch_editor.md#the-ways-to-connect)). The network needs `network.web_midi = true`, and is off until you set it. Bluetooth needs a kernel that you build.
- **Drop files on the page** to import them: voices, banks, zips, performances, a TG; and a WAV or SoundFont for a synth that plays them ([how](patch_editor.md#files)).

### Scripts and the console

- **The console answers:** `menu`, `menu up` and `menu goto` say what the display shows, and `synths` and `script load` what they did. `script load` finds the library's scripts too, and a text in `set` needs no quotes ([the commands](using_lua.md#the-serial-console)).
- **New for scripts:** `click.play` beeps in the output and in no recording. A task in beats can be called `early` and told the delay, so that its note is exact ([both](lua_api.md)). A note's hook can say which TGs do not get it, and how much later it sounds (`msg.skip`, `msg.delay`; [how](using_lua.md#hook-points)).
  A script's settings can be the box's and not a performance's (`box = true`; [how](using_lua.md#saving-a-scripts-settings-in-the-performance)). `synth.grain` plays single grains, exact to the sample ([how](../src/cores/grain/README.md#from-a-script)).
- **Widgets of your own on the HDMI screen:** a script draws in a panel with `panels.widget` ([how](configuring.md#hdmi-screen)).
- **`os.remove` refuses a file over 256 MB,** as it would hold the notes for seconds. `require("jobs").remove_file(path, done)` deletes it while MiniDexed plays.

### Mended

- On a Pi 3 or Zero 2, a message from a USB MIDI keyboard (or a USB serial or network adapter) could be lost when it came at just the wrong moment.
- Storing or keeping a voice no longer holds up the notes while the card writes. The DX7's filter type and output, and its compressor, no longer click as they are switched.
- The plate reverb was up to twice as long at sample rates below 44.1 kHz.
- Two live pages open on one MIDI port took each other's values.
- A save could be refused ("not enough memory") just after a script had taken all the memory. A script that hung just as LuaJIT compiled something could be stopped late. A script that changed a table it had given to `config.set` changed the setting, unchecked.
- A panic left a filter that sings by itself (resonance 97 to 99) singing, in every synth.
- A full reset during an upload could lose what was waiting to be saved, and a restart could cut a write to a third USB drive.
- Settings found by the walkthrough and kept in a `minidexed.lua` of 0 bytes took the place of the last good settings. Now it says that the file is empty.
- What a cut upload left in `samples/`, `soundfonts/` or `sysex/library/` stayed for good. It goes when the folder is next read.
- The pad reads the same WAV files as the sampler and the granular synth.
- With Drone on, a key whose note another had taken, or a drum that had died away, needed two presses to sound again.
- The electric piano's Bell type gave no sound at 192 kHz with the highest oversampling.
- **The patch editor:** a second finger on a slider or an envelope's handle ended saving and Undo until the page was closed, and nothing said so. A TG pasted or imported took the place of the voices that the TG had on other synths: they stay now. Compare after an undo played the voice that was undone. Letters typed in a choice's menu played notes.
- **The live page:** Undo went on past a voice chosen on the Pi itself, and set the old voice's value in the new one. After a Connect that failed, the page seemed to work still. One bad byte on a serial cable ended the connection for good.
- **Install** from a USB drive put a performance beside one of yours with the same number, and only one of the two was listed then: it gets the next free number now. A drum kit of yours with the name of one on the drive keeps its own files, so its keys stay. Performances can be changed while an install runs.
- **Unlock** on a card that is read-only restarted with no question if the file of the performance that plays could not be read (its USB drive taken out): what you had changed was lost. It asks now.
- Undo of a load took away a tuning that had come over MIDI since, played samples of the same name from the wrong drive, and put TG 1 on every channel if no TG had one.
- A script's setting changed just before a System Reset (the metronome's level) went back to its old value.
- A TG that was muted and then soloed by a button left everything silent. All TGs showed "?" for a setting that TG 1's synth has not.
- `dx7eg.lua` saved a DX7 voice over that of a TG with another synth. With `midimap.lua`, All Notes Off on one channel could leave a note of another hanging. With `setlist.lua` and `showcase.lua`, every second click of the knob was lost.
- A loop recording in the background whose save failed half way (the drive pulled, or full) could be saved again only from where that save had ended. Now all that is still held is. A recording asked for just after a reset, while the one before is being finished, begins once that is done.
- A modulation LFO with the shape random or smooth that starts with the key took the same value for every note. A route that moves another's depth goes with it when a route before that one is taken out.
- A performance whose file has a name of its own counted as edited as soon as it was loaded, so the menus asked about changes that there were not.
- While a script's own screen was open, an error was logged each second. `set:` in an action reaches the settings of a script with a hyphen in its name.
- A locked panel whose last button is taken out of the settings is unlocked, as nothing could do it any more.
- In the patch editor, *Compare* and *Match levels* could put the old values on another voice, if that was chosen while they measured; and Tab went on to sliders of a TG that was not shown.

## lua-1.7 (since lua-1.6)

### Before you update

Back up your card and follow the [update steps](quickstart.md#updating-to-a-newer-release).
If you use a custom board file, custom Lua modules, external MIDI control
or a performance tuned by ear, check the changes below before using the
new card in a session.

- **Network access:** by default the Pi accepts connections from its own subnet. A computer on another subnet (a second router, a VPN) no longer reaches it: set `network.local_only = false` for that ([configuring.md](configuring.md#network)). A second program on the same computer is refused an RTP-MIDI session while the first has it.
- **Board settings:** an explicit value in your `minidexed.lua` can override a board preset, even when it equals the built-in default. Check any changes you made to the display, sound device or pins. [Board presets and older files](configuring.md#board-presets)
- **Copies of modules on the card** that you never edited are no longer used once the kernel is updated: the built-in ones are. One you edited is used, as before. `BUILD` and `MANIFEST` need not be copied any more.
- **Knobs and CCs:** a choice under a CC (an LFO's wave, a reverb's type) has equal parts of its travel, so a knob learnt for one may switch a little earlier or later. A TG's note filter now holds for `synth.note_on` too.
- **The plate reverb at 88.2 kHz and up** is as long and as bright as at 48 kHz: a performance set by ear there should be set again.
- **Panic** (a button, a game controller's Start, OSC), All Sound Off and System Reset also stop a latched arpeggio, a MIDI file being played and the effects' tails.
- **Safe boots:** two crashes, early or late, make a safe boot, and the last good settings are those that ran for 10 minutes, not one.
- **Scripts:** a module that a script requires is its own copy, and goes with it: to share one between scripts, require it in `startup.lua` too. GPIO pins are 0 to 27. `midi.note_on`, `midi.note_off` and `midi.control` hold their values to 0-127, and return true, or nil and why.
- **The Pi's green LED** shows MIDI coming in, not the SD card's work (`midi_led.board` turns it off). **`midi.baud_rate`** is 3,000,000 at most, and an odd one is moved to the nearest there is.
- **The box starts at the volume it was left at,** no louder than half way (`sound.start_limit = 64`), where it always started at 27. `sound.start_limit = 0` has the old way:
  always at `sound.master_volume` ([The volume](configuring.md#the-volume)).
- **A game pad's LB and RB** are the performance before and after, and its LT and RT the sustain pedal and aftertouch: what they did (the TG, the program) is there with Y held. X plays a chord, and
  the left stick bends. To have the old ones: `gamepad.bindings = { lb = "tg_down", rb = "tg_up", lt = "program_down", rt = "program_up", x = false, left_x = false, left_y = false }`. A control that a
  performance's modulation uses plays nothing there, so that sounds as before. A trigger bound to a CC follows how far it is pulled, where it gave 127 at once.
- **PC Channel (it was PCCH), Clock, and Record's Mode and Saving stay as you set them in the menus,** in `as-left.lua` on the card; they went back at power off. When you change one of them in
  `minidexed.lua` afterwards, that counts.

- **Performance is the first item of the top menu,** before Tone: whole sounds first. If you know the knob's steps by heart, each item from Tone to Master Volume is one step further on.
- **The arrows go the way they point.** With no HDMI screen, a game pad's D-pad and a PC keyboard's ↑ and ↓ went through the lists as the knob turns, ↑ to the item below. ↑ is the item above now; on a value it is more,
  as before. To have the old way on a pad: `gamepad.bindings = { up = "up", down = "down" }`.

- **On an LCD or a small display, every list but the top one ends with a Back row,** as on the HDMI screen: one step back from the first item is Back, and the last item is the step after. **A click on a value goes
  back to its list;** it did nothing. A long press and a double click do as before. A script that steps through a list by `menu.event` meets the row: `menu.list().on_back` tells.

- **Learn Mode leaves the pedals, wheels, expression and bank select alone,** so that you can play while it is on. To give one of them another job, use *Learn CC*. A control is learnt once it has moved 4 steps of 127 or
  more (or an encoder three clicks), where one message was enough: a program that sends a CC once to have it learnt must send a sweep. What you have learnt stays as it is.

- **A program change after a bank that is not on the card loads nothing,** and the display says `No bank 78`: it loaded that number of the bank before. A keyboard or DAW that always sends some bank needs one that you have.
- **A performance stops the looper's loops as it loads,** if it has none of its own. A sequencer's Stop holds loops, cues and sequences until it goes on.
- **Some menu items have new names** (*Filter* is *Every Nth*, a TG's *Delay* is *Output Delay*). A button's `goto:` with an old one still works; a script that puts an item after another by its name needs the new one.

### Guides for the new features

| If you want to | Start here |
|---|---|
| Play a first sound or try a gamepad | [Quick start](quickstart.md) |
| Save favourites, prepare a live set or recall performances from a DAW | [Play and organise performances](performances.md) |
| Diagnose a problem or get a log | [Troubleshooting](troubleshooting.md) |
| Use the editor, new displays or the looper | [Feature map](features.md) |

### What is new

- **The HDMI screen has a menu, Screen:** the dashboard, the colour theme, the blanking and the margins, kept from one start to the next ([HDMI screen](configuring.md#hdmi-screen)).
- **Ctrl+C on a PC keyboard is a panic,** whatever the screen shows: every note off.
- **On the HDMI screen:** a panel that was stopped because it was too slow says so in its title and goes on by itself, where the Menu could stand still with no word; the log keeps its colours when the theme
  changes to `plain`; a problem is there whole, however long; a name too long for its place is marked `»`, and is smaller on the stage dashboard; the start volume is named so.
- **[Phrases and MIDI files on the beat](using_lua.md#phrases-and-midi-files-on-the-beat), for scripts:** `sequence` loads a MIDI file, or takes notes from a script, and plays them in time with the tempo or the MIDI
  clock: from the next bar, once or looped, with parts muted and transposed, and with what is still to come changed as it plays. Its notes are exactly on the beat however busy the scripts are.
- **[A set from a tablet](tablet_stage.md):** a guide, and a new example script, `cues`: phrases and MIDI files launched over OSC on the next bar of a sequencer's clock, with what plays and what waits shown on the tablet.
- **OSC, for a tablet on stage:** `osc.send` takes an address as text (`"192.0.2.5"`), and says what is wrong with one where it stopped the script. What a script puts in `osc.map` goes when the script is unloaded, and what
  it replaced is back; what its functions start (tasks, notes) goes with it too. `/midi/release` lets go the notes and pedals that OSC holds, and nobody else's.
- **Whose MIDI clock is it?** The console's `tempo` and the log say which device is followed, when its clock is lost and when another takes over; scripts have `tempo.follows()` and the hook `tempo.clock`.
- **A librarian can ask for a whole bank:** the DX7's bank request over MIDI is answered with the 32 voices of the bank selected, where it was ignored ([SysEx](configuring.md#sysex)).
- **More notes at once** on a Pi 4 with the other waves, morphs and a script's algorithms (their operators' work takes about a third to a half less time), and cheaper TG filters. They sound as they did.
- **`getsysex.sh`** (it fetches voice banks to the card) works on a Mac: it uses `curl` where there is no `wget`.
- **The sampler, mono:** a key played legato has its own sample, where the first key's was stretched to it (in a drum kit it was the same drum again).
- **The synth `retro`:** with Key Track off a note still follows the pitch that a script or an MPE controller gives it.
- **Record: Saving and then Mode, changed one after the other, both count at once.** The old loop ran on, and the press that was to start the recording ended it. Saving alone still waits for what a loop holds, and the display now says so ("Save first").
- **Recordings are numbered on from those of earlier sessions,** where each session began at `0001`: copied into one folder, none has another's name.
- **A recording says how long there is room for** as it starts, if that is less than an hour, and one that ends for want of room says so on Rec/Stop (`Full at 6:29`) until the next start. "Saved" is said once the MIDI file and the
  performance beside it are on the card too.
- **Loops keep to their player:** a TG whose Device is one keyboard plays the loops of that keyboard, where it played none. A loop saved before does as it did, on the TGs that hear any input.
- **The inputs have names in the menus:** a USB keyboard's own (*Keystation 49*), *MIDI DIN*. The files have `umidi1` and `ttyS1` as before.
- **`chance`: Keep** puts the number of the piece that plays into Piece. The console's `set script.chance.piece 668` sets a script's setting.
- **A scale's file that has a mistake, or is not there,** is said on the display too (*Bad scale*), not only in Problems. The drone in [playing_together.md](playing_together.md) sounds as it is turned On.
- **A recording keeps the performance as you leave it too:** `0001.lua` is as it was when recording started, as before, and if you changed anything since, `0001-end.lua` is as it is at the save.
- **A power cut while a recording is saved** leaves what was written until then, where it left an empty file. A recording in the background had that already.
- **A press on a performance in Load says "Loaded: play",** where it did nothing: turned to, it plays already.
- **Save > New offers the name of TG 1's voice,** where it offered `Perf000123`, with a number after it if a performance is called that already.
- **The example scripts:** `arpeggio` is on as it is loaded, where Mode began at Off; if you load it at every start (`lua/scripts/`), a performance saved without it, or with it off by an earlier version, has it on now: set Mode
  to Off there and save. It can take the keys of one Channel only, and a sequencer's Stop stops it, where it went on half a second after the clock had gone (a Start, a Continue or the next key has it play again).
  `setlist` keeps its place over a restart, and follows a program change to a song in it.
- **A new example script, `chiptune`:** a C64-style arpeggio (the keys held, or a chord for each key, on one voice at 50 steps a second), quick jumps as a note begins (*Kabloop*, for the notes struck hard), and slides
  up to a note, down to it or off it, by a button or a CC; vibrato that begins late, stutter and echoes, off as it is loaded. [Example scripts](../examples/scripts/README.md)
- **A box for a class:** an example [`startup.lua`](../examples/startup/classroom.lua) takes Overwrite, Use at start and SD Card out of the menus. `layout.remove` can take out one of several items of a screen (`"@save overwrite"`).
- **A program change says what it did:** the display names the voice that came, and undo has the sounds before it, edits and all. One for the performance that plays no longer loads it over changes that are not
  saved (a DAW sends one at each Play); with none, it loads as before.
- **A learnt knob need not jump:** *Knob Pickup* in MIDI, Learn, on for a new card. Yours stays as it is (`midi.learn_pickup`). A knob that waits says so, with the value and where the knob is: `50, knob 78`. A button does not wait.
- **MIDI learn takes the control you turn,** not a worn one beside it that jitters, nor what was moving before you pressed Select. It knows slow and accelerating encoders, those that send 65 for a step down, and
  knobs that send a fine value on a second CC. It says why a control is not learnt (it sends NRPNs, or works the menus). *Learnt CCs* and *Forget CCs* ask before they forget. On the HDMI screen the value that
  listens says *Learn*. A learnt knob that jitters no longer covers the menus with its value.
- **A script that fails while it plays says so,** on the display and in `script status`, which said "loaded".
- **What writes over your work asks first:** Overwrite and Use at start in Performance > Save, and Store where the place has a voice, as Delete did: turn to Yes, and press. An empty
  place is stored in at once. The card has its first sound, First Light, in bank 127 too.
- **One press loses no recording.** Rec/Stop (and `record_toggle` on a button) pressed on a recording that is held and not saved saves it, where it
  threw it away; Mode asks before it lets one go; Save comes first in the Record menu, and says how much there is.
- **A long press of the volume knob is a panic:** a note that hangs, an arpeggio or a loop stops, and the display says so. On a ready-made board with a
  Back button and no volume knob, a long press of Back. (On the release's card and `board = "luaminidexed"`; with `controls.encoders` of your
  own, add `long_press = "panic"`.)
- **The first turn of the volume knob after power on turns the volume,** and a panic or mute is done: the welcome on the display used them up. A turn or a
  press for the menus still only clears it.
- **Problems says what is one.** A performance that names a voice bank you have not, with the voices in its file (nearly all of the card's), is none any more.
  HDMI as the sound of a Pi 5, which is silent, is one, and so is a modulation route that cannot be. The Pi's network address waits until they have been read.
  With none, Select writes the log to the card.
- **Titles that fit 16 columns, with the MIDI mark on:** the TG's number is always there (it was `TG` on every one), and what a line says counts more than
  the name of its menu. **Save as default is now "Use at start"**, and says "Saved" (a `goto:` with the old name still works).
- **Small faults put right:** Split on a second TG at the same key layers it with the first, where it left it that one key; `{ "perf_bank:5", "perf:3" }` on one button loads the
  third of bank 5, not of the bank before; a script's settings in the menus can be learnt, and Learn CC no longer learns the item shown before one that cannot be; with
  `midi.notes_off_by_device`, a visitor's All Notes Off leaves a drone on a TG whose channel is off, and the looper's loops, alone;
  a DAW that jumps to another place in the song leaves no note of the looper's on.
- **The console says what it did:** `perf` names the performance that plays, `perf list` those of the bank; a load and a save say how they ended, and which file was
  written; `set` says that it holds till power off.
- **Two effects on the whole mix:** the **drive** (`drive.gain`, 0 to 60 dB), each TG's overdrive on the TGs' mix, first in the route, so the reverb, the EQ and the compressor come after it; and a **phaser or flanger** (`phaser.type`), after it: notches swept up and down, the two channels apart, with feedback (`phaser.mix = 0.5` turns it on). Both are off by default, so no performance sounds different. A route of your own (`sound.effects_route`) has neither until you add them ([configuring.md](configuring.md#effects)).
- **A tuning for each TG** (Scale in its menu; `tuning` in a performance), saved with the performance. A script's tuning goes when the script does. The real-time MIDI tuning message moves the notes that sound.
- **Several players at one box** ([playing_together.md](playing_together.md)): the panel can be locked (Lock, the action `lock`, `controls.locked`); `midi.notes_off_by_device` keeps one keyboard's All Notes Off to its own TGs.
- **Random is random:** the arpeggiator's Random, Randomize and scripts' `math.random` are new at each start; they were the same every time. `lua.random_seed` has them again.
- **Mute and the volume say what they did** on the display, and the volume turned up is heard again.
- **The looper** has four tracks, each as long as you like in beats, saved with the performance, and only its own channels' All Notes Off stops it; a new example, `chance`. **Performance > Scripts** turns the card's scripts on for a performance; **Record > Mode**. A MIDI clock whose cable is pulled out no longer leaves a loop's note on.
- **Short messages fit a display of 16 columns:** some were cut in the middle of a word (`Not writ SD Card`, `Mu Master Volume`).
- **A PC keyboard's key or an `osc.map` control whose action cannot run** (a script's that has gone, a name spelt wrong) says so, as a button does.
- **A game pad plays as it is plugged in:** X a chord, LB and RB the next sound, the left stick the pitch bend and the mod wheel, the triggers sustain and aftertouch
  ([Play with a game pad](quickstart.md#play-with-a-game-pad)). Its sticks and triggers can be bound to CCs, and a button to a chord. The actions `perf_up` and `perf_down` do as RB and LB, for any button.
- **Game pads,** put right from what is published of them, not yet tried with real ones: a wired Xbox 360 pad was found and did nothing; an Xbox One pad's Xbox button did nothing, nor did a
  whole Series pad with some firmware; a Switch Pro's Plus and Minus were changed over, and are Start and Back now. New: other makers' Xbox pads, a PS5 DualSense, the D-pad of any USB pad
  ([which pads](configuring.md#game-controllers)). On the HDMI screen's menus, Back goes home from
  anywhere: on a value, it set that to its least, a volume to 0. The help page (Guide) says what the pad's buttons do.
- **Every list of the menus goes round at its ends,** as the top menu did: one step back from the first item is the last, so nothing is more than half a list
  away. Values still stop at their ends.
- **Undo on the menu knob:** press and turn it in a list, left to undo the last change made in the menus, right to make it again; the display says which it was
  ([quick start](quickstart.md#3-find-your-way-round)). Pressed and turned on a value it goes to the next TG's, as before.
- **A read-only card says so before the walk, not at its end:** Save, Delete, Store and Keep are marked in their lists and do not open; Venue EQ and the
  learnt CCs say that a change lasts till the power goes, where they said nothing, or "Done".
- **A performance bank chosen over MIDI** is where the menus' next step goes from, also when it is the one they were on before: that step did nothing.
- **Recording in the background** (`record.save = "background"`, or Saving in the Record menu): a recording is written to the card or a USB drive while you play, with no mute and as long as there is room, and a loop is saved while it goes on. If the power goes, all but the last ten seconds are there. The way it was, `"stop"`, stays the default. Not on a Pi 1 or Zero; on a Pi 3 or Zero 2 nobody has tried it yet ([configuring.md](configuring.md#recording-in-the-background)).
- **MIDI over Bluetooth, for who builds a kernel with it** (`bluetooth.midi`): an experiment that is in no release. It has been played from one phone ([configuring.md](configuring.md#midi-over-bluetooth)).
- **On a Pi 3 and Zero 2** the notes no longer wait for the SD card while a file is copied over FTP: its driver gives way now, as the other Pis' does.
- **Sound to a USB audio interface, as an experiment** (`sound.also_usb = true`, on a Pi 4 or 5): a class-compliant one plays beside the DAC or the headphone jack, or alone. It has been tried on no real interface yet: if you have one, please try it and tell us ([configuring.md](configuring.md#a-usb-audio-interface)). Off by default, and then nothing is different.
- **An interface or synth is no longer refused with its MIDI** because one of its settings for sound has longer endpoint descriptors (an Allen & Heath Xone:23C, by its published descriptors).
- **The SD card in RAM** (`boot.sdram = true`): soon after the start all files that matter are in memory, and the card is not used any more. Saves are kept there until
  you ask for a `sync` (the SD Card menu, a button's action, the console, FTP's `SITE SYNC`), which writes them all to the card, or none if the power goes. In `readonly`, `iron` and the lockdowns, which cannot sync, a
  save works now and lasts until the power goes; `iron` and the lockdowns always have the card in RAM ([configuring.md](configuring.md#the-card-in-ram)).
- **A recording can be saved to the card of a Pi 3 and a Zero 2.** By the code, one of more than 512 KB was refused by their card's driver where the free space lay together. It has not been tried on one yet.
- **What your settings file says counts over a board's,** also when it is the default: with `board = "pirate_audio"`, `display.type = "none"` or `sound.device = "pwm"` used to be passed over without a word. `false` takes a pin or an address of the board's away. A file of an earlier release, which lists every setting, works as before ([configuring.md](configuring.md#board-presets)).
- **The settings file on the card is short to read:** each default is a comment, and only what this card sets is not. The release's hardware is the line `board = "luaminidexed"`: change that one line for another board.
- **A setting changed while it plays** (`set` on the console, a CC, a script) is held to what the settings file's is: a host name with a space, more notes than there are. `config.get` and a checkpoint showed values that could not be.
- **A script's settings make their own menu:** `performance.script_settings` takes rows, as the settings file's (a choice by name, a switch, a table), and `menu.settings` the menu items ([using_lua.md](using_lua.md#saving-a-scripts-settings-in-the-performance)). The older form works as before, and performances saved with it load.
- **Scripts add to the menus and controls with less of their own:** a script's setting is a target, `script.NAME.KEY`, so a CC, MIDI learn, OSC and `set:` move it with no action written for it (`midi.cc[20] = "script.arpeggio.gate"` in `minidexed.lua`); `menu.settings` takes the script's own items too, in the order given; `menu.add` puts an item after another by its name; `menu.value_item` takes a list of `choices`; and `midi.release_own()` lets go of every note a script holds, for a stop ([using_lua.md](using_lua.md#saving-a-scripts-settings-in-the-performance)). The looper's Bars is saved with the performance now.
- **A time signature** (`tempo.time_signature`, MIDI > Time Sig, saved with the performance): the looper's bars, cues, sequences and reloads on
  the bar line go by it; they took 4 beats for a bar, always ([configuring.md](configuring.md#midi)).
- **`record.target = "SD:"` and `"USB:"` are taken** in the settings file: they were refused as no choice, and `auto` was used.
- **What went without a word is kept, or said.**
  - A performance loaded by a program change, a button or a pedal can be undone, with the edits that it took.
  - The start-up performance keeps its name (it was always "Default"), and *Use at start* shows which one it is; `perf start` does it on the console.
    A keyboard that always sends such a bank now changes nothing.
  - The menus say more exactly what they do: while the sound is muted or Learn Mode is on, line 1 keeps the TG (`M:TG1`, `L:TG1`); *Undo* names what
    the next press takes back; *Lock* says how to unlock (`Hold any knob 2s`); storing a voice says `Stored in bank`; a press leaves a voice's *Name*; the names that were cut fit. With 8 TGs or fewer, **Tone** lists
    them at once. *Edit Voice* has the pitch envelope and the LFO in menus of their own, and *MIDI* has *Learn*. Amounts are in per cent, and values have their units.
  - **Items with new names,** as each now says what it does: *Filter* and *Filter Pos* in Note Limits are *Every Nth* and *Which Nth*; a TG's *Delay* is *Output Delay*; *PCCH* is
    *PC Channel*; *Enabled* and *Enable* are *On*, first in each effect's menu; *P EG Rate* is *PEG Rate*. A button's `goto:` with the old name still works. What a
    script put after *Delay* by its name (`menu.add(list, item, "Delay")`) needs the new one.
    *Algorithm* ends at 32 unless a script has more. The HDMI screen's dashboards are no longer among a performance's *Scripts*.
  - A save says where it went, `Saved 001:123`. The display says `MUTED` as long as it is, and `Not recording` where it said "Select: record".
  - A MIDI clock that is lost is said, and the beat goes on at the tempo it had, not the performance's.
  - If a board's file has gone from `boards/`, its last settings are used, so that the display and the sound stay.
- **Your work is not lost where two things meet:**
  - Learnt CCs, the venue EQ and a synth's own voices that you send over FTP are taken at once; they were written over by the next change on the box.
    If the performance that plays was sent, a save says so and does not write over it; if it was renamed, the save goes to the new name.
  - Undo of a load leaves the volume, the settings and a recording as they are. A load that failed half way is not saved over the performance.
  - A full reset (`reset`) writes first what waits to be written. A recording saved while a performance loads has the performance it ended with beside it.
  - A performance's own tempo and time signature stay as you change the settings, and a checkpoint saved twice in a row is the second.
  - The volume, and what you set in the menus, are written as you save a performance too: one saved just before the power went off kept its old volume.
  - The arpeggio over a chord script leaves no note on: with a key held as it was switched on, struck again and let go once, the rest of the first chord stayed.
  - The looper's *Clear* asks first. Its action, `loop_clear`, for a pedal or a button, does not.
  - In the patch editor, an export while **Compare** plays the voice as it was has that voice, and says so: it had the edited one.
  - A performance stops the looper's loops as it loads: one with none of its own left them playing, and a save wrote them into it.
  - A locked panel locks a PC keyboard's and a game pad's keys too, but for the notes they play and a panic. Press and turn to a TG that plays another synth
    opens that synth's menu. A list of voices open on the screen is not used on another bank or TG than it was made for.
  - **Keep** goes on from the favourites' file as it is now: a voice that you had added to it on a computer and sent back was written over. **Store** into bank 1 is refused if
    a file for it was sent since the start; it made a second one, which the next start did not take.
  - A sequencer's Stop holds the loops, the cues and the sequences until it goes on, also if its clock stops with it: they began again by themselves
    half a second later. **Loop** plays them on without it. The looper records nothing while it is stopped, and *Chance* waits too. At Start a loop's first note plays, and after Song
    Position it is on the bar.
  - Files that you send over FTP: the performance that plays is loaded by its program change after you sent a new one; its file is found with a new number and name; Delete goes by the file
    that you were asked about; a second start-up file does not push out the first that was put aside; a checkpoint is read again; Keep begins new favourites if you deleted them.
  - The bank that a TG has already, chosen again, no longer loads the bank's voice over the performance's own. On the live page an amount shown in per cent is typed so.
  - A performance loaded over MIDI or by a button ends the welcome on the display, and is named: a set begun from a DAW showed none of its songs.
  - *Auto Chord* Off lets a held chord go, and a MIDI file that is stopped puts the pitch bend back. On a full card, Keep says so.
  - What you overdub is in a save at once. With *Free* on, a busy moment no longer moves the loops off the bar.
  - Overwrite says whose file goes, and looks at what is in it: one that was sent, renamed or replaced since it was loaded is not written over.
  - The looper keeps a loop that is being overdubbed, and the set list the song that is on as you send a new list.
  - What a script asked for (a reboot, the voice library, the venue EQ) is done though the script has gone, and the segment displays go on after a System Reset.
  - A script that the watchdog stops as it loads gives way to the version before. Old `.ini` performances are a Problem only if they were not converted.
- **Undo and Panic are in the main menu,** and a press on the performance that plays asks `Reload it?` if you have changed it.
- **MIDI learn:** two USB controllers that send the same CC are told apart by their names. *Learnt CCs* can say that a control is an
  encoder, or is not. Learn Mode turns itself off after two minutes. The first click or step after the start is used up by the welcome, no more.
- **Scripts:** a file in `lua/scripts/` whose name no script can have (`my script.lua`) is in Problems, and the last good version of a script
  (`.bak`) is one that ran for five seconds. [`sensor.lua`](../examples/scripts/sensor.lua) is new.
- **A script's setting has a CC of its own** with `cc = 20` in its row ([using_lua.md](using_lua.md#saving-a-scripts-settings-in-the-performance)).
- **`sequence.load` takes `tracks = "all"`,** as `smfplay.play` does.
- **Every setting is documented** in one list, with its default and range: [settings.md](settings.md). 27 had been left out.
- **The Pi's own LEDs say something.** Both are lit while it starts, then dark. The green one flashes when MIDI comes in; the red one blinks at a fault. The green one no longer shows the SD card's work ([configuring.md](configuring.md#the-pis-own-leds); `midi_led.board` and `fault_led.board` turn it off).
- **Help with the wiring.** With the demo on (`debug.demo`), MiniDexed looks for wiring faults as it starts, and says what to do about each: on the LCD, on the HDMI screen, in the log and in `WIRING-REPORT.txt` on the card. It finds swapped and loose wires, a display at another address or on other pins, a knob that is not where the settings have it (and uses both where they are, for the time being), mistakes in `wpa_supplicant.conf`, a refused password, a router that gives no address, a monitor it cannot see, and a weak power supply ([wiring.md](wiring.md)).
- **New hardware tried with you, step by step** (`debug.walkthrough = true`): each knob, button, MIDI input, LED, the display and the sound, with the pins each belongs on. What works is ticked off; what is wired otherwise is adapted to where that can be told, and kept in the settings if you like. The Pi's green LED shows that it is alive throughout ([wiring.md](wiring.md#let-it-try-each-part-with-you)). A 16x2 LCD is enough to follow it: a few words at a time, and a [guide](lcd_guide.md) for your phone that explains each.
- **Bad wiring does less harm,** always: a shorted LED's or display's pin is not driven, a chattering button and a knob with a signal on its pin are switched off (*Problems* says whose signal, where it can be told: a knob's GND wire on a DAC's clock, say), and a display that holds the I2C bus after a restart is freed (`controls.guard`; [wiring.md](wiring.md#the-protection-that-is-always-on)).
- **A performance saved where `minidexed.lua` changes an effect** (`reverb.size = 0.9`) now has that value in its file, so it sounds the same on another Pi. It was left out, and the other Pi's own setting was heard. The performance then keeps the value when you change the setting later; files you have load as before.
- **Modulation of a DX7 voice's parameters goes on while a file is written.** An LFO on an operator's level stood still during a save or an export, and dipped for a moment at each step in the menus. The menus now show the setting there, as they do for the cutoff, not where the LFO is. A route to `delay_ms` glides.
- **A choice under a CC has equal parts of its travel everywhere.** For a voice's and an effect's choices (an LFO's wave, the reverb's type) the first and the last had half as much as the others; a knob learnt for one may now switch a little earlier or later. OSC's `/get/.../norm` gives a switch or a choice as 0-1 too.
- **A TG's note filter holds for `synth.note_on` too,** as its note limits do: a script that plays a TG itself gets only the notes that the TG plays.
- **A game controller ends the welcome,** as every other control does, and works the page that is open (B closes the help) and not the menus behind it.
- **The HDMI screen's menu says as much as the LCD:** Learnt CCs says which CC it is, Problems where, All TGs' voice its number.
- **A System Reset while a file is copied over FTP** no longer holds the notes up: up to 4.5 s before, now as long as without (some 30 ms), but for a rare pause of the SD card itself.
- **Copies of the built-in modules that you never edited** (`lua.restore_modules`, or the release's `lua-modules/`) are no longer used after an update of the kernel: each says by its last line whether it was changed, and only then takes the built-in one's place. `BUILD` and `MANIFEST` need not be copied any more ([using_lua.md](using_lua.md)).
- **Sound that stops for good is back sooner:** the Pi restarts 3 seconds after the audio has stopped. It took up to 15 more.
- **Notes wait less for other work.** Now and then a note came 20 to 100 ms late while much was going on (the library read, a script or an editor at work, menus used), as Lua tidied its memory; that is now done a little at a time. And saving a performance or a checkpoint, or MIDI learn, no longer holds notes up while the SD card pauses.
- **Two crashes make a safe boot, early or late.** Those in the first minute and later ones were counted apart, and a boot that ran a minute cleared the early ones; now only ten minutes of running do ([configuring.md](configuring.md#safety)).
- **A restart by a weak power supply is named as one,** at the next start and in `minidexed-crash.log`. It looked like a hang.
- **A panic ends everything.** The action `panic` (a button, a game controller's Start, OSC) stops a latched arpeggio and a MIDI file being played too, as a panic over MIDI does. It, All Sound Off and System Reset now also end the tails of the reverb, the delay and the chorus; All Notes Off lets them ring.
- **A script that goes leaves no note on,** however it played it: with `synth.note_on` or `midi.input` a note, and with any a pedal, stayed on when the script was loaded again or failed. `midi.note_on`, `midi.note_off` and `midi.control` hold a velocity or value to 0-127, and return true, or nil and why.
- **MIDI thru:** a route that changes, with a performance or in the menu, no longer leaves the notes held on at the other synthesizer.
- **MIDI clock:** a DAW that sends its clock to two ports no longer doubles the tempo: the first device is followed until it stops. A keyboard's Play and Stop buttons, which send no clock, no longer hold the beat for half a second. LFOs and the delay keep to a clock that was running before MiniDexed was switched on.
- **OSC:** a fader reaches every choice of a voice's or an effect's parameter (the delay's note values, an LFO's wave); it reached two.
- **The venue EQ's frequencies** follow a learnt encoder, an NRPN and MIDI learn's pickup as they follow a CC; they jumped.
- **An encoder or a step on a value that the modulation matrix moves** goes on from its setting: a macro's was lost, and an NRPN's step too.
- **A mistake in `midi-learn.lua` or `venue-eq.lua`** no longer costs the rest: the file is kept as `midi-learn.lua.bad` before a new one is written, and Problems says so.
- **A System Reset ends learn mode,** and a pedal that is learnt no longer holds notes when it is moved while another control is being learnt.
- **The modulation matrix:** an envelope or a key-synced LFO edited while keys are held goes on from where it is, so that a filter it opened stays open; a controller moved while a performance has no routes is where it is in the next.
- **Lockdown.** Two more modes for `boot.mode`, beyond `iron`. `lockdown` takes only plain MIDI (serial and USB, no SysEx), the buttons and the encoders, and shows its LCD or OLED: no network, HDMI, scripts, recording or other USB devices. `headless-lockdown` turns MIDI into sound and does nothing else. `reboot lockdown 5` on the console tries one for 5 minutes. A SysEx message, or the reset button held as you power on, is the way back from both ([Read-only, iron and lockdown](configuring.md#read-only-iron-and-lockdown)).
- **The reset button held at power on** opens a locked card also when the button and the mode were set at the same time: the button used to be learnt only by a boot with the card open.
- **`iron` keeps off what it turns off** though a board's settings (`board`) turn it on.
- **A library for collections of voices.** Put `.syx` files of any name, folders and whole zips in `sysex/library` on the card. The TG menu's new Library browses them, finds voices by name among tens of thousands at once, and plays each as you turn to it; Select keeps the ones you like in a Favourites bank ([configuring.md](configuring.md#the-library)). Edit Voice → Keep and the action `voice_keep` keep any voice there.
- **A voice stored in a bank is kept whole:** operators that are off and a script's algorithm were lost, and are now in the `.ops.lua` file beside the bank, as the waves are ([configuring.md](configuring.md#operator-waves-in-a-bank)).
- **Soft layers.** The edges of a TG's key range and velocity range can fade, so that TGs that share a channel cross over instead of switching: a width and one of four curves for each (`note_fade`, `velocity_fade`; [configuring.md](configuring.md#soft-layers)). They are in the TG menu's Note Limits, the patch editor and performance files, and a script can give a TG a shape of its own with `synth.layer_gain`.
- **More modulation.** Eight macros a performance, with names: one knob that moves as many things as you like. A route's depth can follow a second source (vibrato by the mod wheel: `by = "mod_wheel"`), and a TG's loudness is a source, so one TG can duck another ([configuring.md](configuring.md#modulation)). The live page has a Matrix tab, where the routes, LFOs, envelopes and macros are edited as they play.
- **The delay in time with the tempo:** each side a note, straight, dotted or a triplet's (`delay.sync_left = "1/8d"`), at the performance's tempo or a MIDI clock's, whose jitter does not reach the echoes ([configuring.md](configuring.md#effects)).
- **Effects can be moved while they sound.** An EQ band whose frequency jumped (a knob that was elsewhere, a script) thumped, at worst far over full scale: the effects' EQ and the venue EQ no longer do. The chorus's delay and depth, the EQ's gains, the compressor's pre-gain and the sizes of the Dattorro reverb no longer click at each step, nor does any effect turned on or off, or another type of reverb.
- **The plate reverb at high sample rates** (88.2 kHz and up) sounds as it does at 48 kHz. It was half as long at 96 kHz, a quarter at 192, and brighter. If you set a performance's reverb by ear there, set it again.
- **MPE and other scripts that bend one note:** a bend, a level or a pressure that came with the note is there from the note's start, also where several TGs play it. Before, such a note began out of tune.
- **All Notes Off (CC 123)** also stops the key ups of a strum or an arpeggio still to come: one of them could end a note struck just afterwards.
- **A key held through a change of performance,** a panic or All Notes Off no longer cuts another key's note as it is let go, where an octave shift had put the two at one pitch.
- **TGs of another performance:** Performance → Take TGs brings a TG's sound, or all of them, from another performance of the bank into TGs here, while the others play on ([configuring.md](configuring.md#performances)).
- **A voice edited while its notes sound:** the notes go on. Any edit (by hand, from an editor, or a route of the matrix on a voice parameter, at every step) used to throw the envelopes of held notes to their sustain: attacks were cut short, decays stopped, some notes died. An operator's level now changes what sounds at once.
- **Portamento in mono glides both ways:** let go of the upper key, and the pitch glides back to the one still held, where it jumped. A key struck in the middle of a glide goes on from the pitch reached, and an edit of the voice no longer ends the glide.
- **No click on the DX7** when a panic, All Notes Off, a change of mono or a new voice ends notes that sound.
- **The DX7's volume and expression act at once** on low notes too. They took up to five seconds on a bass, and the first notes after a change of performance could have the volume of the one before, or be held down by its compressor.
- **Performances with many morph waves** (`pdsaw`, `wsodd` and the others) one after another: the second could play sines until it was loaded again.
- **Storing a voice in a `.syx` file with more than one bank in it** keeps the rest of the file: it was lost.
- **Voices keep more:** a voice stored without the script of its algorithm keeps the algorithm's number; one renamed over MIDI or by a script is still saved as a table you can read, with its waves; a bank sent back over MIDI does not touch the waves of your own copy of it, which stays as it is; and a new bank never takes over an old one's leftover `.ops.lua`.
- **RPN and NRPN:** the pitch bend range and the tuning as DAWs and keyboards send them (fine tuning in cents on every synth), and a map of your own for a controller's NRPNs, in 16384 steps (`midi.nrpn`; [configuring.md](configuring.md#midi)).
- **The patch editor:**
  - a performance sent to the Pi and got back keeps its name, where it came back as "Default"; and one saved there is said to be, for example, number 123 of bank 1,
    as a program change needs it. `tools/lua-sysex.py perf --store` says so too;
  - **DX7 bank…** puts a bank of 32 voices together, from the TGs, the kept voices, any bank and the library, and saves it as a `.syx` file, or opens one; it takes the place of
    Export bank, which had the TGs' eight alone ([The patch editor](patch_editor.md#a-dx7-bank));
  - a voice or bank exported for a DX7 (`.syx`) keeps an operator silent that you switched off, where it came back on; and
    the editor says first what else the file leaves out: the TG's filter, overdrive, detune, note shift and scale, and the modulation, as it did of
    waves ([The patch editor](patch_editor.md#files));
  - a library: add `.syx` files and whole zips, find a voice by part of its name, and hear each in the TG as you step through;
  - Match levels makes the TGs as loud as each other, by measuring them;
  - a file keeps what the editor does not understand: a newer version's settings, a script's waves;
  - the last change before the page is left or reloaded is kept, and with the editor open in two pages, neither
    writes over what the other kept: the one that is behind says **Not saved**;
  - Import takes a `.syx` file of several single voices, or of several banks, as one bank;
  - Compare plays a voice as it was before your edits, at the same loudness ([The patch editor](patch_editor.md#the-library)).
  - It is one file to download and open, `minidexed-editor.html` (1.2 MB), with no installation and no server; its live page is `minidexed-live.html`.
- **A synth for each TG** (a kernel to build: the releases have the DX7 alone): one performance may have a DX7, a SID, a SoundFont and a pad side by side, each chosen in its TG's menu ([configuring.md](configuring.md#other-synths)). Each has the TG's overdrive, as the DX7 has, and a bank for your own voices: Store and Keep in the voice editor write it to the card.
- **In those other synths each note has envelopes and LFOs of its own,** and eight routes from them, from velocity, the key, the wheel or that key's own pressure to its pitch, filter and level. The LFOs can keep to the tempo ([configuring.md](configuring.md#what-moves-each-note)).
- **The pad has the DX7's envelopes** in place of attack, decay, sustain and release: four rates and four levels for the level and the pitch, the level and the rates by the key, velocity sensitivity 0 to 7, and the DX7's LFO, with the DX7's numbers ([its README](../src/cores/pad/README.md#a-voice)).
  No release had the pad. Its factory voices are converted to sound as near as can be to what they did (within 0.2 dB, the same attacks and releases). A voice that you saved with a kernel of your own built before loads without its envelopes, LFO 1 and velocity, and Problems says which fields were dropped: set them again.
- **A CC can work the other way round:** `midi.cc[72] = "-voice.env.rate4"`, a release knob for a rate.
- **The modulation matrix moves four times as many targets smoothly:** 256, enough for eight parameters of 32 TGs. Past 64 they did not move.
- **A venue EQ:** an equalizer for the room, after everything else, which belongs to the unit: no performance changes or saves it, and recordings are without it ([configuring.md](configuring.md#the-venue-eq)).
- **A chord player** ([`examples/scripts/chords.lua`](../examples/scripts/chords.lua), menu: Chords): each key plays one of thirty chords, or the chord its degree has in a key and scale; in any inversion, or Smooth, the one nearest the chord before; voiced close, drop 2, drop 3 or open, with a bass note, struck at once or strummed; Hold. `autochord.lua` stays as the simple example.
- **An example script for controllers with LED rings or motor faders** ([`examples/scripts/feedback.lua`](../examples/scripts/feedback.lua)): values that change elsewhere are sent back to the knobs that have them.
- **A Lua console over the whole HDMI screen** (F11, and F11 again for the dashboard): only what you type and what it prints, no log. Tab completes names in both of the screen's consoles, the synth's settings and OSC addresses too, and shows what a function takes. `send_midi{note_on=64}` and `send_osc("/tg1/cutoff", 70)` play the synth from there ([configuring.md](configuring.md#hdmi-screen)).
- **A crash leaves word.** After a crash or a hang, the next start writes `minidexed-crash.log` to the card: what went wrong before it, with times, and the end of the log. Sound that comes late and input that is lost are in Problems now, and each problem says when it came ([configuring.md](configuring.md#after-a-crash)).
- **A worn-out SD card can still be read.** Once a card took no more writes, the first save that failed made everything on it unreadable until a restart: performances, voices, and the files you wanted to copy off. Now only the save fails.
- **The card taken out while MiniDexed runs,** files copied onto it on a computer, and put back: the next save damaged them. Now MiniDexed sees that the card has changed. (The first save after it may be refused: save again.)
- **Safe boots:**
  - A hang after the first minute counts as a crash does, so MiniDexed no longer restarts for ever. It is told from a switch-off, which never counts then.
  - A script that you try out 20 seconds at a time is run each time you change it. After four short starts it used to be left out.
  - A script that loops as it loads is stopped after 10 seconds, with a word in Problems, instead of restarting the Pi.
  - A safe boot that you have played no longer restarts by itself in a break ([configuring.md](configuring.md#safety)).
  - The last good settings are those that ran for 10 minutes, not one.
- **A restart waits for a save.** A recording being saved was lost if a restart was asked for meanwhile (over FTP, MIDI or by a button). Ask twice for one at once.
- **Read-only, iron and lockdown:** what a mode turns off can no longer be turned on while it runs, nor the mode set by a board's file. The reset button may still be down when the Pi restarts to open the card.
- **GPIO pins in scripts** are those of the header, 0 to 27. The others are the Pi's own: writing to one could take the SD card or the sound away.
- **SH1106 displays:** the 1.3 inch OLEDs that look like an SSD1306 and show it shifted, with `ssd1306.controller = "sh1106"` (tried on a simulated one only).
- **An instrument list for DAWs:** the console's `ins` writes the banks, voices and performances by name (`.ins`: Cakewalk, REAPER).
- **A synth for old game sounds,** in a kernel to build: pulse, triangle and saw, each with a width that can be moved, and three kinds of noise, two at a time, with sync and ring modulation; as coarse in level and in time as the chips of the 1980s, or smooth; and next to no aliasing. 32 voices, from leads and basses to drums, a coin and a zap ([src/cores/retro](../src/cores/retro/README.md)). It is a draft: its voices may still change.
- **A synth for pads,** in a kernel to build: it takes the harmonics of a WAV file on the card, or of a shape, and makes a long, soft, moving wave of them ([src/cores/pad](../src/cores/pad/README.md)).
- **The other synths have the DX7's three filters and its compressor** for each TG, as they have its overdrive, with the same settings, menus, CCs and routes (the plain `square` has not). Off, as they are in every performance you have. A TG changed from one synth to another keeps them, but its compressor is on for the DX7 and off for the others until you turn it yourself. The filter in the voices of the pad, the SID and the sampler, which is each note's, is called Note Filter or Chip Filter now ([configuring.md](configuring.md#other-synths)).
- **A smaller kernel,** by a fifth (1 MB): ARM's signal processing library, of which little was used, gave way to a few loops of our own. Mixing 32 TGs takes a little less time.
- **Large collections of voice banks:** choosing a bank from the list on the screen, or opening the live page, could hold up the notes for seconds with a thousand banks.
- **A save keeps what this version does not understand.** Load a performance made by a newer version, or without the script or the voice bank it needs, and it plays as well as it can. Saving it used to lose the rest. Now a save puts back what the file had: settings, choices and effects it does not know, values past their range, a script's waves, voices it cannot use, and the number of a bank that is not on the card. Anything you change yourself is saved as you set it. Undo, checkpoints and JSON exports keep it too, and so does storing a voice in a bank.
- **A wave whose script is not loaded** is in Problems, with the name of the wave: it plays as a sine until the script is there.
- **MIDI learn** keeps a CC learnt for something that is not there now, until you learn that CC again or forget it.
- **The synth asked over MIDI.** A program can ask MiniDexed what parameters it has, read and set them by name, and be told of each change as it is made ([Using Lua](using_lua.md#asking-the-synth-over-midi)). [`tools/lua-sysex.py`](../tools/lua-sysex.py) does it from the command line.
- **The Pi keeps to its own network.** Nothing goes from it to the Internet, and nothing from there is answered, whatever the router lets through. A computer on another subnet can no longer reach it either, unless you set `network.local_only = false` ([configuring.md](configuring.md#network)).
- **MIDI over the network (RTP-MIDI):**
  - A pedal's release, a pitch bend or a wheel lost on the Wi-Fi is made good with the next packet, as a note's end was before: a lost pedal release left every note after it sounding.
  - A session goes on when its program plays but seldom syncs, and is taken up again when the computer comes back after minutes out of reach.
  - A second program on the same computer is refused while the first is there. It used to take the session, and the first played into nothing.
- **Wi-Fi** finds networks that are on 5 GHz alone, and those that hide their names (with `scan_ssid=1`): it looked at 2.4 GHz only. The line `ieee80211w=1` in `wpa_supplicant.conf`, which some guides give, halted the Pi each time it joined a router with protected management frames. Among very many networks (at a venue, say) yours is found.
- **The network:** a Pi moved to another network finds its address there within a minute or two, also when it has been on for half a day (it could take hours). The first MIDI message to a program that has just been opened is sent (UDP MIDI).
- **A full reset** starts the network services turned on in `minidexed.lua` since the boot (FTP, telnet): they were announced, and refused connections.
- **OSC:** the notes and pedals it holds are let go when the network drops, or OSC is turned off or moved to another port: they hung. A fader in a setting's own units works for the settings that are whole numbers (`/tg/1/volume 80.6` was refused).
- **FTP:** dragging a file from the card to the USB drive is refused, with what to do instead: it said "File renamed" and left the file on the card under another name. A folder that is not there, or cannot be read to its end, is an error and not an empty list, so that a program that mirrors it deletes nothing.
- **Notes no longer wait for the SD card** during an FTP upload: some cards pause for over 2 s in a write, and a performance loaded then, or the note that this start went well (a minute after it), held the notes up for as long.
- **Notes no longer wait** while the patch editor gets a performance from the Pi, or one is exported: with 32 TGs they could wait a tenth of a second.
- **MIDI:** MiniDexed answers the standard Identity Request, so that an editor or a DAW can find which port it is on, and its version ([configuring.md](configuring.md#identity-request)).
- **Nine morph waves that open like a filter,** each on one operator: `pdsaw`, `pdsquare`, `pdpulse`, `pddouble` and `pdsawpulse` (phase distortion, as the CZ-101's), `wsodd`, `wseven` and `wstilt` (waveshaping) and `wtscan`. Move `amount` from the sine and the high harmonics come in last ([configuring.md](configuring.md#operator-waves)). `waves.define_morph` takes up to 8 tables, and `waves.pd` and `waves.shape` make them ([Using Lua](using_lua.md)). The patch editor has the new waves too.
- **USB is hardier.** Each of these could halt the Pi, or keep a device from being found: a key held as a PC keyboard is plugged in and later pulled out; a USB network adapter pulled out (it works again when it goes back in); the Guide button held on an Xbox One pad; a device whose description of itself is wrong; two devices that do not answer as the Pi starts. A device whose set-up fails once, by a poor lead or a plug pushed in slowly, is tried again.
- **A bank dump sent to a USB-to-DIN interface** no longer holds up the notes for a second, nor lets go of notes held when one comes in on DIN from a keyboard with active sensing.
- **`midi.baud_rate`** is 3,000,000 at most. A higher one, and some odd ones below, kept the Pi from starting; an odd one is now moved to the nearest that there is.
- **As a USB MIDI device** (`usb.gadget`): the computer may reset it, sleep, or play before it is ready, without halting the Pi, and a program that opens the port late no longer gets old notes.
- **Pi 5:** a DAC gets the nearest sample rate it can have, where others gave silence, and an ST7789 display no longer halts the Pi when the network is busy (not tried on a Pi 5 yet).
- **Encoders:** steps missed, or made the wrong way, when a contact bounced at the wrong moment. Cheap KY-040s without capacitors gain the most.
- **ANSI art can scroll on the HDMI screen:** a panel's `scroller` moves a picture of any height through a fixed area, at a speed you choose, round and round, to and fro or once ([configuring.md](configuring.md)).
- **The menus:**
  - On the HDMI screen, Performance → Delete asks "Delete NAME? No" where you see it. The question was on the LCD alone, so a performance could go unseen.
  - Save there takes an Enter: → no longer overwrites a performance.
  - Undo brings back every TG that Unison took, also after a load or one voice too many, and the voice a TG had on the synth it left. A value that a route moves goes back to its setting. A step that changed nothing is none.
  - A script that adds a menu item, as it comes or goes with a performance, leaves the menus where they are: they jumped to the top, and the knob no longer loaded performances.
  - With one TG (Pi 1, Zero), `goto:/Effects` and the other paths outside the TG's menu work.
  - Randomize gives algorithms from 1 to 32. Three in four were numbers past them, which play as algorithm 1.
- **Buttons over MIDI** that send their press and release at once are heard. A game pad's A no longer opens a field to type a number in, and on a note limit it waits for the key to play.
- **The tools are in the release:** the image and files zips have a `tools/` folder with what the documentation tells you to run on a computer: `live.py` for live coding, `lua-sysex.py`, `osc.py`, `syslogserver.py` and the others.
- **`tools/deploy.py`** knows which build a kernel is from the file itself, reads back what it put on the card, and counts only an answer from the new boot: `try` could say "installed" of a kernel that had never started.
- **What was on the HDMI screen comes back.** When a script that laid the screen out is unloaded, the layout before it (the dashboard, say) is shown again; it was the plain log. F1 or F11 no longer lose a script's own layout. And one widget that is always slow stops alone, not the whole dashboard.
- **The HDMI screen, smaller things:** the help page (F1) no longer cuts off the ends of lines; what was printed in the dashboard's OSC log is still there after F11 and back; a misspelt field in a layout of panels or in a theme is refused by name, where it was passed over; a colour that a script gave another value has its own again when the script goes.
- **The HDMI dashboard's heartbeat is a heart.** A panel's `indicators` and `channels` take another character than the square: `char = "♥"`.
- **Work that could be lost, and no longer is:**
  - a performance loaded and undone, then saved, lost its scripts, what they keep, and the TGs past those this Pi plays;
  - Save and then a load at once could save the performance just loaded;
  - Save wrote over a performance that could not be read (a bracket missing, say). Now it says no, and the file waits for you to mend it; Save as Default puts such a `performance.lua` aside as `performance.lua.bad`;
  - what a script keeps with a performance went with the next save if the script was loaded after it, or failed as it saved;
  - on a Pi 1 or Zero a save dropped all TGs but the first;
  - Delete could name one performance and delete another, after a turn to a bank whose first one is broken.
- **A performance that does not load** says so on the display, and the knob goes on past it.
- **A performance loaded while the sound was held up** (no audio for the length of its fade) no longer leaves the output silent until the next load; nor does a System Reset then.
- **A TG file** (`perf import FILE TG` on the console) changes that TG alone: the others play on.
- **A DX7 TG's polyphony made smaller while the sostenuto pedal is down,** with the pedal let go at that moment, no longer works on voices that never played (what their memory held was read).
- **The console's `pin` and `encoder`** refuse a pin or slot that is not one, and an encoder count over 1000 (one held the main loop for minutes).
- **More that a save keeps:** a script's wave when its script is loaded, or goes, after the performance; a section of the file that is not a table; a performance with `ops_on` or script data that cannot be written could not be saved at all. Undoing Take TGs takes back the scripts it brought.
- **From the Pi to the editor and back** keeps the effects as `minidexed.lua` sets them: they were left out, and the editor put its own defaults.
- **In a kernel with several synths,** a TG's synth changed after a load had the DX7's cutoff or a SID's chip of the performance before; and a TG whose synth there was no memory for lost its sound with the next save.
- **Send to the Pi, to be saved,** says so only once it is on the card, and says when it is not.
- **Performances sent over FTP** are listed without choosing the bank again, and so is one with letters in its name that the card's short names replace (by its number).
- **A script's name** is the same in capitals and small letters, as on the card: `load_scripts = "Transpose"` loaded a second copy.
- **Scripts:**
  - a module of your own that a script requires goes with the script when it is unloaded, reloaded or put back by a System Reset; its handlers used to run on. Each script has a copy of its own: to share one, require it in `startup.lua` too ([Using Lua](using_lua.md#unloading-cleanly));
  - a script stopped while it was being unloaded can be loaded again (it was "being unloaded" until Lua was reset);
  - a System Reset puts back the functions of Lua's libraries that a script replaced (`table.remove = ...`);
  - `layout.remove(menu, "volume")` takes an item out of a menu.
- **Notes given up for no reason:** with another chunk size or sample rate in the settings than the sound was started with (a file changed over FTP, then a Lua reset), the CPU guard took the notes away.
- **Settings:** more slips are in Problems: a section given twice, whose first is lost; an address (`network.ip_address`) that is not used as `network.dhcp` is true; a control bound to an action that is not there. `sound.master_volume` out of its range is its default, not full volume. The release's settings no longer override an `engine.preset` you set, and a knob on the SPI pins works until the restart that `spi.bus` waits for.
- **The example scripts, mended:**
  - `autochord`: chords played legato keep the notes they share, and with `transpose` loaded too the whole chord moves (its root could sound on);
  - `spread`: Copies turned down gives the TGs their own sound back, a copy can be of any synth, and what you changed in a copy is there after a load. Detune and Width no longer copy the voice again: turn Copies for that;
  - `morph`: A and B of a performance saved with lua-1.5 are read again, and a key curve switches half-way instead of passing through the curves between;
  - `looper`: a DAW's Start while it records begins the recording again from its first beat (it had no end), and `loop_stop` ends a recording;
  - `transpose`: no note hangs when a key is struck twice, or was down as the script loaded;
  - `arpeggio`: a key let go on one channel no longer takes the same note held on another, which then hung; and a key struck before it was on and again since is let go;
  - `autochord`: with another chord script loaded after it (`chords`), the other's notes no longer hang (it takes a key's note on as it takes its note off), and with Chord Off it leaves the keys to it; a key struck before it was on and again since is let go.
- **An OSC packet could crash MiniDexed:** a float or double argument whose bits are a NaN with a payload was taken by LuaJIT for a pointer, and the next look at it crashed the kernel. It is read as an ordinary NaN now (which `/tempo/bpm` and the rest refuse). Found by the API fuzz, now that its seeds replay.
- **A script's hook that breaks a MIDI message** (a velocity of 200) is named in the problem it makes, also when it unloaded its script meanwhile: the report named the other scripts' hooks.
- **A failing SD card:** a script whose file could not be read is refused with a word, where it failed inside Lua; a `startup.lua` that cannot be read is said to be so, not run as empty; and the network check says `wpa_supplicant.conf` cannot be read, not that it is not on the card.
- **The system underneath is newer** (Circle 51.1.1). Wi-Fi joins some routers that it refused before, and a transfer over a bad
  Wi-Fi goes on where packets are lost.

## lua-1.6 (since lua-1.5)

**If you are upgrading:**

- **MIDI:** a System Reset puts the tuning back to the settings'. On the DIN input it takes two within a second, as one alone may be noise on the line; over USB and the network one is enough, as before.
- **The splash is off** at power on, so that a Pi with a monitor plays 1.5 s sooner. For the logo again, set `screen.splash = "SD:/pictures/logo.lua"`.
- **Settings:** a value that lost its quotes, or a line above its section's table, is a problem now, and the file is not kept as the last good one. GPIO pins are 1 to 27: those only a Compute Module has are refused. The least `sound.sample_rate` is 22050, and the least `spi.clock_khz` 1000.
- **Scripts:**
  - Each has globals of its own, kept while it is loaded again and cleared by a System Reset. Scripts that shared something through a global should `require` a module.
  - A MIDI handler that fails takes the script's other MIDI handlers with it, and the notes the script had on end; its tasks and menus go on.
  - A setting changed with `config.set` goes back when the script is unloaded. At hook points that only tell of something, returning `true` no longer stops the later handlers.
  - Those that call `native` directly may need new names: a function that both read and set is now two, `..._get` and `..._set`.
- **Files:** FTP's `QUIT` and `BYE` no longer reboot the Pi, so any FTP client can be used; `SITE REBOOT` does. Your own copy of `menu/layout.lua` on the card has to be made again. Export JSON names its files `BANK_NUMBER_NAME.json`.

**What is new:**

- **Sound.** The [feature map](features.md) gives an overview of sounds and effects. A voice that uses none of them sounds as it did, bit for bit.
  - **An overdrive for each TG** (`overdrive`, 0 to 60 dB): a warm saturation before the volume and the filter, with the level made up again. TG menu: Overdrive.
  - **Oversampling** (`engine.oversampling`, 2 to 32 times; the presets `"16x32x2x48"`, `"32x32x2x48"`, `"16x32x4x48"`, `"8x32x8x48"` and `"8x16x16x48"`): each TG's sound is made at a higher rate and filtered back down, so bright, high notes lose the tones that do not belong to them ([Oversampling](configuring.md#oversampling)).
  - **Two more filters for each TG:** a state-variable filter and a ladder, both with drive.
  - **Morph waves** in the spirit of the CZ-101's: `czsaw`, `czsquare`, `czpulse` and `czdouble`, with `waves.define_morph` for your own.
  - **Algorithms of your own** (33-128): any arrangement, including feedback loops through several operators.
  - **The DX7II's and TX802's voice features:** key curves, the pitch EG's range and velocity switch, and random pitch.
  - **An operator's level as a modulation target** (`op1.gain` to `op6.gain`), and LFOs that start again at each note.
  - **The plate reverb sounds different:** it is modulated now, as it was always meant to be. Its LFOs never moved, so its tail stood still. Performances that use it (the default reverb) have a livelier tail.
- **More notes again:** the engine plays a DX7 voice's notes in about two thirds of the time on a Pi 4, and starts each one in about half, with the same output, bit for bit (24 voices: 1.2 µs a note for each 64 samples, 1.9 µs before). With every effect on and every key struck at once, 64 TGs of 32 notes take about 80% of a Pi 4's time, where they took all of it. It is for notes on the DX7's own algorithms and sine; other waves and algorithms cost what they did.
- **Quicker to start:** a Pi 4 plays about 1.4 s sooner, about 5 s after a reset, with newer Raspberry Pi firmware on the card (`start4*.elf`, `fixup4*.dat` and the `bcm2711` files). If you upgrade by copying only the kernel, copy these too. The other models have the firmware they had. (Boot times given for earlier versions left out the Pi's own first 5.7 s.)
- **Recording:**
  - **The output recorded to memory** as it plays, and saved as a WAV file (32-bit float, or 16-bit) to the card or a USB drive (FAT32 or exFAT, mounted when plugged in). Once (start and stop) or loop (always recording: a save keeps the last minutes). The sound waits while the file is written, about 2 s a minute on a card with large clusters, and the MIDI activity light stays on ([Recording](configuring.md#recording)).
  - **Beside each WAV:** a MIDI file of what came in and what each TG played, timed to fit it, and the performance as it was when the recording started. `record.source = "dry"` records the TGs before the effects.
  - **A MIDI file player:** plays a `.mid` file (a recording's, or a DAW's) as if it came in, through the sound as it is now or the recording's own, and can record it again as it plays ([Using Lua](using_lua.md#playing-a-midi-file)).
- **The release image is ready to play:** on a Pi 4, 16 TGs of 32 notes, oversampled twice; always recording the last 15 minutes; the network on once your Wi-Fi's name and key are in `wpa_supplicant.conf` ([Quick start](quickstart.md)). It is 7.5 GB with 32 KB clusters, for room and speed for recordings, and fits any card sold as 8 GB.
- **Performances:**
  - **The current one again, as saved** (the action `perf_reload`, for a button, a key or a menu; `performance.reload()`): for a TG turned down, muted or put on another channel, which a System Reset leaves as they are.
  - **Save, New with the bank full** goes to the next bank with room, or a new one (`005_User`), and the message says which. Choosing another bank to save in used to load a performance from it, and the unsaved sound went.
- **The HDMI dashboard** shows the recorder, the TGs' oversampling, and in its title the version, its date and its commit. Its squares are orange for a device or network service that is there and green while it is in use, USB MIDI devices, keyboards and game pads among them. Its colours are a setting (`screen.theme`: plain, midnight, neon or ember).
- **Displays:**
  - **Set up without restarting:** the type, pins, address, rotation and size apply half a second after you change them (`set display.type "ssd1306"` on the console), and Problems says if it does not answer. One that is missing at boot is only logged: a card set up for an LCD works without one.
  - **One that lost its power,** or that a restart of the Pi left on, is started again and written whole: an I2C one within two seconds of answering, any of them at a full reset. An SSD1306 of 64 pixels shows all four rows.
  - **Quicker:** an HD44780 is written about 4 times quicker, and an SSD1306 is sent only what changed, so MIDI waits less for the display (checked against simulated displays, not yet on real ones).
- **Game controllers:** up to four USB game pads work the menus, and can play notes, send CCs and run actions.
- **USB gadget mode** (`usb.gadget`: the Pi as a USB MIDI device for a computer): the names the computer shows and the USB ID are settings.
- **The menus are a table** (`layout.Menus`) that `SD:/lua/startup.lua` can reorder, rename and add to ([Using Lua](using_lua.md#a-menu-item)).
- **Examples:** [`dx7eg.lua`](../examples/scripts/dx7eg.lua) works out the DX7's envelopes in Lua with the engine's own arithmetic and moves each operator along them, so an envelope can have more stages, loop or follow MIDI. [`lfos.lua`](../examples/scripts/lfos.lua) runs five LFOs at once on one TG.
- **The patch editor** has a Phone layout for a small touch screen, starts in the layout that suits the window until you pick one, has a Flat theme (navy, cream, orange and coral), and Unison no longer asks first (Undo puts it back). It keeps the key curves, random pitch and pitch EG settings, and a performance's TGs past its eight, which it used to lose without a word.
- **mDNS:** a unit whose name another host already has takes an animal's name of its own, chosen from its serial number (`MiniDexed-Rabbit.local`), and keeps it. A script can announce services of its own (`mdns.publish`).
- **Read-only and iron** (`boot.mode`): the SD card locked from power on to power off, so that a power cut cannot damage it. Iron, for the stage, also turns off what a performance does not need: FTP, live reload, scripts over MIDI, new USB devices. `reboot normal`, a menu, a SysEx message or a button opens the card for one boot ([Read-only, iron and lockdown](configuring.md#read-only-iron-and-lockdown)).
- **More in Problems:** a sound device or USB that did not start, a network that does not come up, a supply voltage too low, a performance file whose name has no number, and an effect that had to be cleared because the sound it was given was damaged.
- **`tools/deploy.py try`** boots a new kernel once on trial (the firmware's tryboot), and installs it only if it comes up; a kernel that hangs is reset and the old one boots.

**Reliability:** two bug hunts and a review of the whole code, by reading, by fuzzing on a Pi 4 and in QEMU, and by failing each part of the hardware in turn. Among the faults fixed:

- **Halts and hangs:** a telnet or FTP client that left just as it was taken; a sample rate HDMI cannot carry, and HDMI at 4K60; a broken Wi-Fi chip, at every boot; a stuck I2C device, which held up every bus; a stream of controller messages, which could lock the menus.
- **Sound:** a halt silences the output at once, where it repeated the last few milliseconds until the restart. A sound interrupt that came late no longer leaves a buzz. A voice whose numbers went wrong silences its own TG for one chunk, not the whole mix. Moving the volume or expression pedal undid a modulation of the other; a voice struck again on the MkI and OPL engines clicked.
- **Notes left hanging** by a full queue, a keyboard whose cable or network went, a changed MIDI channel or map, the pedals, a script that failed, a recording's save, an operator's gain, or a lost, late or repeated RTP-MIDI packet. MIDI panic also stops the demo, and is applied in order after the notes before it.
- **USB:** a keyboard or drive that failed once stayed dead until it was plugged in again (Pi 4). A drive may now fail, fill up or be pulled out while it is written: the recording is whole, or an error says so. Every PC keyboard works, not only the first.
- **Saved work:**
  - A save or upload cut off at any moment, by a power cut too, leaves the old file or the new one, the kernel's and `config.txt`'s as well.
  - Save after an undone load overwrote the other performance. A save dropped the TGs past this Pi's count and the settings of scripts not loaded. An aborted or failed save of a loop recording lost the take.
  - Save, New could replace a file copied over FTP since the bank was listed; a voice stored in a bank that could not be read just then emptied the rest of it; Export JSON replaced another bank's performance of the same name.
- **The network** comes back by itself after the router restarts, the cable moves or the lease goes. A long download survives lost packets. Clients that vanish leave nothing behind. A telnet client that connects and goes no longer takes the console from another, and a service whose port is taken says so.
- **Starting up:** Lua that cannot run at all is silence and a restart, not a dead unit. A safe boot without the network restarts normally once nobody has used it for 10 minutes. Power cuts alone, or a changed settings file, no longer lead to one. A reset pin held low cannot keep it resetting. With USB failing, the network starts all the same.
- **Scripts:** one that holds everything up is unloaded, where the Pi was reset again and again; neither `pcall` in a loop nor a pattern match nor a module on the card can dodge the watchdog; `io.read` returns at once; a file left open is closed.
- **A full reset** puts every TG setting and controller back, so that it always ends with sound, and starts the display again.
- **Encoders:** one that missed a step stayed half a click out from then on.

## lua-1.5 (since lua-1.4.1)

- **The HDMI screen**: plug in a monitor or TV and it shows the dashboard at boot: the performance and tempo, a table of the TGs (idle ones greyed), the output levels, the notes playing on an 88-key strip, the CPU's load and temperature, and whether the encoders, the LCD and the DAC have been found. The menus appear as an outline worked from the PC keyboard, with search, typed values and undo; F1 shows the keys. A Lua console and the system log (paged with Shift+Page Up/Down) share the screen. `screen.dashboard` chooses the layout script, `screen.blank_after_ms` blanks it when idle, and `screen.enabled = false` turns it off at no cost.
- **Sound to HDMI as well:** with the screen on, the sound goes to the monitor's speakers as well as to the DAC or headphone jack (`sound.also_hdmi`), resampled to follow HDMI's own clock.
- **TG presets** (`engine.preset`): one name sets the number of TGs, the sample rate and the chunk size (and, for some, the notes per TG): `"TG16 48kHz"`, `"TG32 96kHz"`, `"TG64 48kHz"` and so on, with the aliases `default`, `super-safe` and `risky`. Anything set in the file itself wins ([Configuring](configuring.md#tg-presets)).
- **Up to 64 TGs, experimentally, on a Pi 4**, and a Pi 4 or 5 now starts with 32. The engine is faster again: the TGs are shared out among the cores, a note's blocks are worked on together, and the compressors run four TGs at once.
- **A welcome message** on the LCD (`display.welcome`) until the first input.
- **The chorus** takes stereo in, with a delay line for each channel.
- **Scripts** can read the build (`require "buildinfo"`), tell when someone is at the controls (the `ui.input` hook) and check the devices found (`require "hardware"`).

## lua-1.4.1 (since lua-1.4)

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

## lua-1.4 (since lua-1.3)

- **Compressors:** each TG's compressor now has its threshold, ratio, attack, release and pre-gain (it had only on and off), and a new compressor on the whole mix comes last in the effects, off until enabled (by default gentle: -12 dBFS at 2:1). An older performance's `compressor = true` still loads.
- **Stereo:** the whole mix's width (0 mono, 1 as it is, 2 twice as wide) and position, as an effect after the EQ. The modulation matrix can move them: an LFO on `stereo.position` pans the whole mix.
- **Phase** (a TG setting): where each note's oscillators start. `random`, the default, starts a new note's silent operators at a random phase, so a unison sounds the same from the first note. Before, its TGs started in phase and the sound changed suddenly after 20-30 notes. `sync` starts them at zero, as key sync does. A note that several TGs play now starts in all of them in the same audio chunk.
- **Pitch bend steps and portamento fixed** (upstream issues #917 and #916): with a bend step, the wheel bends in steps of that many semitones up to the bend range (it always bent an octave, and a 7-bit wheel stopped a step short). Portamento's fingered mode glides only between held keys in mono; it used to turn portamento off. CC 65 is now the portamento switch.
- **Values changed from outside are shown** (#549): a value a CC moves (the CC map, MIDI learn), such as `TG1 Cutoff 64`, is shown for a moment, as SysEx voice edits already were (`display.show_cc_edits`).
- **Envelopes in the modulation matrix** (#576): `eg1`-`eg4`, four-stage envelopes started by the notes, with DX-style rates and levels. They give the DX7II's pan EG (route one to `pan`), or a filter or effect sweep.
- **The Pi over MIDI:** the patch editor (or [`tools/lua-sysex.py`](../tools/lua-sysex.py)) sends a performance to the Pi, where it plays at once and can be saved. It also gets the Pi's current performance back, and sends scripts. A performance can name the scripts it needs (`load_scripts`): they load and unload with it, from `lua/library/` on the card.
- **The patch editor:** copy a TG and paste it over another (Ctrl+C, Ctrl+V); the DX7, Console and Amber themes; a Wide layout (a TG's groups in two rows, the operators in one); Reset opens E.PIANO 1 in unison on every TG, with no effects, and Unison detunes across ±7 cents; each slider's tooltip starts with the name a script, the CC map or MIDI learn uses for it, and its OSC address.
- **Faster boot:** the built-in Lua modules are also kept as bytecode, the card's sectors are cached, and the settings file is read once. On a Pi 4 the start-up performance plays about 0.2 s sooner than in lua-1.3.
- **FTP:** `ls FOLDER` lists that folder (it always listed the current one). An upload replaces a file only once all of it has arrived, so a failed one leaves the file as it was.
- **Reliability:** more faults found in review and by fuzzing are fixed. Among them:
  - RTP-MIDI packets with running status, or cut short, read wrongly or past their end;
  - program changes ignored on every channel once a performance select channel was set;
  - a TG's MIDI channel changing while keys were held left them hanging;
  - a hung FTP transfer holding a session until a reboot.

  System Reset now also cancels scripts' tasks and reloads the performance's scripts. Saves are atomic: a reset or power cut during one leaves the old file.
- **A pin map** of the GPIO header ([Pinout](wiring.md#pinout)): where two encoders, MIDI, an I2C or SPI display and an I2S DAC go, and which pins are left for LEDs and buttons.
- **For script writers:** the natives count slots, voices, encoders, curves and MIDI thru routes from 1, and the console's `encoder` command too. Functions that fail return nil and the reason, not false. `md_safe_mode` is gone: use `require("native").safe`. Upstream's `updater.py` and `miditest.py` are removed, and [`syslogserver.py`](../tools/syslogserver.py) is now in [`tools/`](../tools/).

## lua-1.3 (since lua-1.2)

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
