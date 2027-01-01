# What is open

> **Read it** before you begin something (it may be known, or waiting for the user), and when you look for something to do.
> **State:** the one list of everything unfinished, untried or undecided. Take an item out when it is done; the commit says how. What was done is in [`history.md`](history.md).
> **In short:** first what is under way, then what is to be judged by ear, tried on hardware, known to be wrong, measured, taken out in time or decided, and last the ideas. A paused or undecided item waits for the user's word.

## Under way: fewer ideas, the same features (from 27 December 2026)

A review for complexity found the design sound, and its weight in five patterns: one fact in several forms, one fact in several languages, others' code as stacks of diffs, small
mechanisms written again in each module, and the price of the checks. **No feature goes.** The steps, with the reports' numbers (`notes-local/complexity-review-2026-12-27/`, not in the repository):

| Step | What | State |
|---|---|---|
| 1 | tests on this computer ([`tests/hostkernel`](../tests/hostkernel/README.md)), hashes only where data is frozen, one generator ([`tools/generate.lua`](../tools/generate.lua)) | done |
| 2 | the DX7's engine our own code: done. Circle 51.1.1, its diffs worked on as a branch, `diskio.cpp` our own: runs on a Pi 4, not all of it tried ([below](#circle-51-on-a-pi-what-is-left-to-see)) | under way |
| 3 | one form for each fact in the synth's Lua: a TG's settings in one table, a setting and its moved value apart, every target a row, a TG's sound one value, a file's table built once: done, and to be timed on the Pi (a note's way: [`notelag.lua`](../tests/hw/notelag.lua); 32 TGs with a route to a DX7 operator's level each: `modmatrix.run`; a capture and a save of 32 TGs). Then the cores' parameters | under way |
| 4 | settings: one ordered list of layers, cross-checks as fields of the rows, the shipped file's defaults as comments, a script's settings as rows | done |
| 5 | a menu item described once for both screens; undo noted by one function; one door for all controls; the wiring's help as rules and rows; the screen's layouts, splash and cells in one place each | done. Left: settings on trial in a module of their own (INTERFACE-13, cut 4), after step 4. Looked at and left alone: one overlay for messages, the welcome and pages in turn, as each ends and is passed over in its own way (INTERFACE-6); shared checks for panes' and panels' options, until a script can make a widget (SCREEN-3) |
| 6 | the boot guard's count as a table; one owner each for the kept RAM and the watchdog; one table of deadlines | done; runs on a Pi 4, its faults not tried there ([below](#not-tried-on-real-hardware)) |

**Decided by the user (27 December 2026):** a save of the effects writes what differs from the setting or from the built-in default (files there are load as before); two crashes, early or late, make a safe boot;
choices under a CC have equal slices everywhere; the note filter holds for `synth.note_on` too; a card's copies of modules are known by their MANIFEST for two more releases after lua-1.6;
a tagged release always has QEMU's whole run, whatever the host kernel said.

## For lua-1.8: nine known faults

Chosen by the user on 1 January 2027; not begun. More on each is under [Known problems](#known-problems). To look at first, as it is not known what they are:

1. **The made-up users' nine faults** past 200 runs, before all others: seven say that a file was changed without a yes. Ours, or the harness's?
2. **TCP to the kernel in QEMU** closes at once.
3. **exFAT after a write error:** the next save is refused once more.

Then the small mends:

4. **Notes wait while a voice is stored or kept:** the files written by a job (`files.beside`), and the menu says "Stored" when it is so.
5. **The DX7 TG's compressor, filter mode and output click as they are switched:** a short fade there; all else the same to the bit.
6. **The plate reverb is too long below 44.1 kHz** (at 88.2 and up it was mended in lua-1.7).
7. **Two live pages at once on one MIDI port:** a watch for each page, by the `watcher` that it sends, and a few at the most.
8. **`debug.profile` repeats an old peak:** a window of its own, as the CPU guard has.
9. **The watchdog's stop may be lost once:** interrupts off in `lj_dispatch_update`, a diff to LuaJIT.

## For lua-1.8: tidying

Put in by the user on 1 January 2027; not begun. No feature goes, and nothing that one sees or hears changes.

- **Large pieces taken apart:** `synthcore.lua`'s one function of 800 lines; `scripts.lua`'s SysEx half, `config.lua`'s pins and `console.lua`'s commands in files of their own; undo out of the menus;
  the kept values put back by two walks (`perffile.lua`, `perfjson.lua`); a core's constructor with five arguments of which it uses two; `panels.lua` in two, with a widget that a script may add.
- **And:** [`menu.lua`](../src/lua/menu.lua) split into modules (MENUS-21); the
  stacked Synth_Dexed and Circle diffs folded (ENGINE-13, net-11).
- **Copies of modules without a mark** (lua-1.6 and before), known by the card's `BUILD` and `MANIFEST`: to go in lua-1.8 (the user, 1 January 2027; it was to be 1.9). What goes:
  the marked part of [`luaengine.cpp`](../src/lua_support/luaengine.cpp) (`CheckBuild`, `IsOldCopy`), [`support/sha1`](../src/support/sha1.h), `BUILD` and `MANIFEST` in [`embed.py`](../src/lua/embed.py)
  (the stamp stays in the kernel: `deploy.py` looks for it), `manifest` in [`deploy.py`](../tools/deploy.py), and the cases `stale` in [`run-sdlua.sh`](../tests/run-sdlua.sh).
  **Before it goes:** a card from lua-1.6 or older still has such copies. Without the reading each is taken for one that its owner edited, and is used in place of the kernel's. So the upgrade has to be thought of first:
  a word in the steps, or the old copies taken out by the last release that knows them.

- **The tools,** what their review of 1 January 2027 left (read, not reproduced): `tests/hw/record.sh` leaves the Pi's recorder, reverb and a held note as they are if it is cut short; the budget of `full` is 120 minutes, its rows add up to some 176, and three texts say 2 hours or 2 and a half (with stage A);
  `tools/fetch_toolchain` checks no sum, and a damaged archive is never fetched again; `tests/hw/netstorm.py` has FTP's user and password fixed, where `deploy.py` reads them; `osc.py`'s `/ping` with no answer ends with 0; `new-core.sh` blames the name when there is no `g++`.
  And a lock in the repository that keeps two agents from using one Pi at once, as the one on the user's computer does.

## For lua-1.8: the user interface

From a review against [`ui-design.md`](ui-design.md) on 1 January 2027; all of it put in by the user that day, not begun. Played in the real Lua at 16 columns, on the HDMI screen in QEMU, or read; no real display. What was decided then is in it.

1. **DX7 Exchange > Send Bank asks first** (`Replace all 32?`): it wipes a real DX7's voices at one press ([`dx7menus.lua`](../src/cores/dexed/lua/dx7menus.lua)).
2. **Progress eats no turns:** `Wave /strings 45%` comes over the value every 0.4 s, and the next detent only ends it ([`prepare.lua`](../src/lua/prepare.lua)). Passive, and only when no knob was turned for a second.
3. **Line 1 always has the TG and the part's number.** Now `Rate 1  Envelope` in analog, pad and grain, and `Strike Rate Drum` with no number. `display.is_part` ([`display.lua`](../src/lua/display.lua)) goes by a pattern that knows only `OP1` and `TG1`:
   the menu is to say that its title is a part; short titles (`D8`, `Env`, `PEG`).
4. **A mark never takes the place of a name:** with TG3 muted, TG1's oscillator shows `TG Mute` ([`mutesolo.lua`](../src/lua/mutesolo.lua)). And `M:` is both a muted TG and the muted output: one letter for one state. After 3.
5. **Mutes on the HDMI screen:** `MUTED` in the volume's bar and large on the stage layout; M or S in the TGs' table.
6. **Mute/Solo is `Solo`, `Heard`, `Muted`,** standing on Heard (the user's yes): one detent either way. Now it says On for a TG that another's solo silences. In All TGs an item that ends them all.
7. **DX7 Exchange says which TG,** and `Press: send`, `Press: get`; a port that is not there `No MIDI DIN`.
8. **No reason is cut:** `Not saved / the USB drive i`. The display's own short words (`Drive not here`, `No free bank`, `12 new, 3 kept`, `No MYTAKES`), and a check that logs what a message cuts.
9. **What could not be loaded is said on the display too** (`Not loaded / Cello C2`), and a USB drive taken out.
10. **A cutoff in Hz** (the user's yes) in analog, the pad and the drums: `147 Hz`, `Open` at the top; a drum's Pitch and Key as notes. Key Track and the routes still count semitones, and so do the files.
11. **None is a word:** `Off` for -48 dB, `Smooth` for Frames 0 and Bits 0, `None` for a choke group. A field of the description.
12. **One thing, one word, in all synths:** LFO 2 gets Wave and Delay, its Sync is `Beat`, Rate stays (it is in Hz); the routes' sources have the menus' names (Aftertouch, Foot Control, Breath Control, Mod. Wheel); their target `Note Cutoff`; `Lowpass 24`, `Bandpass`; a grain's Shape `Fade`.
   **Labels only, with `was`; no name in a file changes.** The pad's, the SID's and the sampler's too, once, now (the user's yes). Before any synth stops being a draft.
13. **`Press:`, not `Select:`,** in Learn CC, and "press" in the docs.
14. **Brighter is to be heard on every voice.** The user, of Thin Lead and Night Organ: "subtle if present at all". By the descriptions it cannot do much on 19: analog's 4 and the pad's 5 whose cutoff is open or off (Sub Bass, Two Operators, Metal Bell, Analogue Kick; Choir Ah, Choir Oo, Glass Bells, Night Organ, Scoop and Fall),
    the SID's Ring Bell and Chip Organ, retro's 7 and the square's 1 whose pulse goes to 1%. So a second way where the first has no room (a level of the brighter part, a lift of the top), and a floor for a pulse's width. Stage 29 opens more of analog's filters, which makes more such.
15. **Performance: Macros right after Load, Randomize after Scripts.** One detent short of the macros is now a random voice for every TG.

**The guide itself** gets: at most 12 characters beside a TG and 10 in a menu of numbered parts; the TG and the number are never cut, whatever the part is; a mark never takes a name's place; a value that means none is a word, a place is shown as a place and a distance with its sign;
each word of an item has a capital, of a value only the first; progress is passive; what is lost on another instrument counts as lost; and a part *Several synths*: what two have has the same name, unit, range and order, listed in [`api.md`](../src/cores/api.md).

**Small slips:**

| Place | Now | Should be |
|---|---|---|
| Venue EQ | `Enabled`, last in the list | `On`, first, as in Effects > EQ |
| Effects, all | `High damp`, `Time left`, `Reverb send`, `Low freq` | each word with a capital; old names as `was` |
| analog, Envelope > Break Point | `39` | `C3`, as the pad and grain have it |
| LFO 1 > Wave | `Sample hold` | `Sample/Hold`, as the DX7's |
| Pitch EG > Range | `0.5 Oct` | `1/2 Oct`, as the DX7's |
| sampler > Coarse | `12` | `12 semitones` |
| Coarse, Fine, Level, Tilt | `7 semitones`, `6 dB` | `+7`, `+6`, as Detune and Overdrive |
| drums > Play | `Drum8` | `Drum 8`, as its menu |
| drums > Pan | `-25` | `L25`, as the TG's |
| Synth | `Pulse wave` | `Pulse Wave` |
| a route with no target > Depth | turns from -2 to 2, moves nothing | `No target` |
| a load of the pad or grain | `/strings 45%` | `Strings 45%` |
| a load of a WAV kit | `samples/808/` | `808` |
| USB Drive (message) | `Its sounds: her` | `Sounds ready` |
| USB Drive > Install (running) | `GIG / Keep it in` | `Installing / Keep it in` |
| USB Drive > Scripts | `May run`, `Off` | `On`, `Off` |
| DX7 Exchange | `Got it`, `Nothing` | `Received`, `Not received` |
| Save as File (message) | `Saved Controller` | `Saved` and the file, no title |
| Round Robin, Phasing, MIDI Map | `50 %`, `1 cents` | `50%`, `1 cent` |
| MIDI Map > Transpose | `+48` | `+48 semitones`, or the same as the script transpose |
| Euclid, Chance > Note, Low, High | `48`, `72` | `C2`, `C4` |
| Sound Cue > Try, Showcase > Next, Previous | empty line 2 | `Press: play`, `Press: next`, `Press: back` |
| Phasing, Chance > Play (on) | `Stop (+..)`, `Stop 12` | `Press: stop` |
| Metronome | `Count in` | `Count In` |
| HDMI, Audio panel | `Master volume 21%` beside the menu's `27` | `27` |
| HDMI, Configuration | `Learn pickup`, `Start volume` | `Knob Pickup`, ... |
| HDMI, stage layout | `STOPPED INTERNAL`, very large, with no clock there | nothing, unless a clock drives |
| Editor, Output | `Delay` above `Delay (ms)` | `Delay Send`, `Output Delay` |
| Editor, Keys | `Every`, `Offset`, `Key curve` | `Every Nth`, `Which Nth`, `Fade Curve` |
| Editor, Playing, Controllers | `Mono plays`, `Touch` | `Priority`, `Aftertouch` |
| Editor, other synths | `0 st`, `20 ct`, `50 %`, `low24` | the menus' text |
| `configuring.md:1874` | the display says `No drive` | so as a button starts a recording; Record > Save gives a sentence that is cut (8) |

## For lua-1.8: USB drives

Tried on 31 December 2026 on two Pi 4s, with a FAT32 stick and an exFAT one. Recording to both works, at a stop and in the background, and 50 MB came back whole each time ([`recording.md`](recording.md#usb-drives)).

**Known limits, which stay:**

- **USB devices found at the start hold the main loop once:** up to some 1.5 s with nothing plugged in, 2.8 s with a drive; notes of the DIN input wait. It is over some 3 s after power-on.
- **A drive cannot be formatted** by MiniDexed.

Mended on 31 December 2026: a second drive can be chosen (`USB2:`), exFAT's free room is counted as the drive is mounted, a file over 256 MB is deleted by a job (`jobs.remove_file`) and not by `os.remove`.
The last two of these were tried in QEMU only. `blackbox last` said "a power cut" after what was taken for an ordinary reboot; tried again on the test Pi it says "well", so most likely the weak supply had really failed.

**Not tried on a Pi:** a drive pulled out in a save or an FTP upload (only in QEMU), an empty card reader, a write to a drive while the SD card is locked, a cheap or slow stick.

**Not explained for certain:** on the test Pi the FAT32 stick dropped out, finished files read back as garbage, and the Pi restarted. The same files were whole on the other Pi, so they had been written right: most likely the
test Pi's weak supply ("power dip" in its log). To be sure: the same stick there, with a better supply.

## For lua-1.8: what the made-up users met

Stage 31 of the [plan](plan-1.8.md): a light persona review of 1 January 2027, eight people on the simulated Pi, in QEMU and in the editor; no real Pi, nothing heard. 1, 3, 5, 6 and 7 were looked up in the code as well. The four answers are the user's.

1. **Installing a pack leaves out its WAV files,** and performances saved as `.json`, and says "Installed". [`stick.lua`](../src/lua/stick.lua)'s `Folders` has no `samples`, and banks are copied by `%.lua$`. Both in, what is left out counted, and a test with a WAV in the pack.
   A file is in memory as it is copied, 8 MB at the most, which is 80 s of a WAV: in pieces, or said.
2. **A pack's samples play from the stick too** (the user: yes), as its performances do: looked for on the drive that the performance came from, then on the card. Now only on the card, and Problems says that there is no WAV file.
3. **Memory is left for the synths:** the recorder takes all it can get (900 s are 345 MB), and on a Pi with 512 MB the pad and the granular synth then had none, in the simulator. The user: a third stays free on Pis with little memory; one with 4 GB has enough anyway. So at least a third of the memory for large blocks,
   if the kernel has more than the DX7; `record.reserve_mb` changes it. To be tried on a Zero 2 W or a 3A+. And a synth with no memory for its sound says so on the display ([the user interface](#for-lua-18-the-user-interface), 9: the review would have it before 6 to 8).
4. **An update says that old copies of examples go on** (the user: yes). lua-1.7's docs had `setlist.lua` copied to `lua/scripts/`: that copy runs, the menu says Off, and Add to Setlist is not there. A part "Before you update" in the docs, and `At start` in the Scripts menu for a script loaded from there. Nothing is deleted.
5. **Record > Drive offers ports with no drive,** and keeps one chosen by a detent too many, over a restart too. Only what is plugged in, and the one that is set.
6. **Send Bank looks for nothing that a DX7 would lose,** as Send Voice does. With the question of the user interface's 1, one for both.
7. **`menu` on the console answers** with what the display shows (the user: yes): `menu goto` and `menu up` say nothing now, and `trace lcd on`, which does, is in no doc. One answer, the item and its value. Then `synths 1 drums` says what it did, `script load` looks in the library too, and a text needs no quotes.
8. **Last Take gives no answer:** `Taken`, the voice named after the file, and a word if the take is on a stick, which the saved performance then needs.
9. **Docs:** [`configuring.md`](../docs/configuring.md) says that an exFAT drive does not know its free space (it does now); [`patch_editor.md`](../docs/patch_editor.md) does not name the new synths; the update steps in [`quickstart.md`](../docs/quickstart.md) leave out the showcase bank;
   and a showcase performance in a set list begins again 40 s after the last key (its script's Again can be Off).

## For lua-1.9

Put in by the user on 1 January 2027. Nothing here is begun before lua-1.8 is out.

### Mutation and breeding

To find sounds by chance: of a TG, of the effects, and of a performance (all its TGs, without the effects). Worked out by reading, nothing tried.

- **Mutation,** 0 to 100: 0 changes nothing, 100 is what *Randomize* does. How many parameters change and how far both grow with it, the distance as the square or the cube of the amount, so that 10 is a shade and 50 a relative.
  A choice (an algorithm, a wave, a filter's type) cannot change a little: it turns only from 30 or 40 on. Level, tuning and key tracking are left alone unless one asks, or most results are out of tune, silent or too loud.
- **Breeding:** a hard crossover of two parents, with a weight as the odds of each. **Whole groups go over** (an operator, an envelope, a filter, an LFO), not single values (the user's choice). The other parent is another TG or a favourite. Only between TGs with the same synth.
  Two performances: TG 1 with TG 1 and so on; where the synths differ, that TG is whole from one parent, by the same odds.
- **In the menus** *Explore*, with Mutate, Breed, Amount and Weight; each an action too, so that a button does it while a chord is held. Each result has a seed, to have it again, and is one step of undo.
- **What there is:** a DX7 voice's ranges for Randomize ([`voices.lua`](../src/cores/dexed/lua/voices.lua)); the other synths' Randomize, which mixes two of their voices value by value ([`synthcore.lua`](../src/lua/synthcore.lua)); the seeded *Vary* of `morph.lua`, for the DX7 alone;
  each synth's description, whose ranges and groups serve any of them; the effects' own.
- **The risk:** many results dull or silent. Some hundreds rendered on this computer first, for silence and loudness; the scale itself is judged by ear.

## For the user to decide: tests between releases (28 December 2026)

Of what lua-1.7's `full` found, four were days old: the made-up users broken by a rename (184a40ab), two tests never run in QEMU, and the
kernel with all five synths grown past `KERNEL_MAX_SIZE`. Light and medium do not run them, and `full` is for releases only (the rule of
27 December 2026). Proposed: `full` (or its QEMU rows) also after a day of merges, at night; or the made-up users (1 minute) in medium.

## The menus, from their graph: more to do later (28 December 2026)

Done, as the user decided: every list goes round, undo on the menu knob, a read-only card that says so before the walk. **More of [`ui-graph.md`](ui-graph.md#recommendations)'s recommendations remain,** for later, with their
figures and reasons there:

- Found only when there is something in it, empty banks passed over, Delete not asking about the first performance;
- the performance kept over the restart that unlocks a read-only card, or a word that it is lost;
- Home that remembers where one was;
- scripts by proper names in Performance > Scripts (they are the files' now); Cutoff and Resonance, which are in a TG's menu and in Filter, once in a search;
- for the tools: an item's record that says that it asks or waits, `menu.state()`.

## From the persona review (29 December 2026)

The ten things to do first are [done](design/priorities.md#done), and the volume is remembered. Fourteen more, of 30 December 2026, are done too. Of the last five, four are in [the plan for 1.8](plan-1.8.md#what-is-left-in-order), the converter's is left for now ([`design/priorities.md`](design/priorities.md#worth-doing)). 64 is well as the limit for the volume at the start (the user, 1 January 2027). For the user to judge, on a real Pi: whether a long press of the volume knob (0.4 s) is met as a panic by one who only mutes slowly. To be played, as the simulator
could not: `readonly` and `iron` on a real Pi as P3 and P16 would, a real game pad and a TV (P11; [which pads](#game-pads-to-try-on-a-pi)), a real sequencer's Stop (P3, P8), the converter on a real old card (P15).

## From Grey's persona review (30 December 2026)

The five findings of [the P25 walks](design/scenarios.md#p25-grey-30-december-2026) are mended: [A set from a tablet](../docs/tablet_stage.md),
the example `cues`, `osc.send` with an address as text, `osc.map`'s owners, `tempo.follows` and the hook `tempo.clock`, `/midi/release`. Left:

- **On the rig:** TouchOSC itself has not been seen: its labels, whether a control sends a value that it has received, what it sends as it
  comes back to the Wi-Fi. Nor the sequencer, the other instruments and the lights beside a cue.
- **A Stop outlives the device that sent it.** One device sends Stop and falls silent, and another's clock takes over: the beat stands until
  that one sends Start or Continue. `tempo` says "the beat waits (stopped)". Met in the test `examples`; left as it is.
- **An OSC sender that vanishes is not noticed** while the network stays up. No timeout, on purpose: a fader or a held key is silent too.

## Sound with only a game pad: what is left (29 December 2026)

A pad plays as it is plugged in ([`design.md`](design.md#decisions-taken), 17); [`P11.S1`](design/scenarios.md#p11s1-sound-with-only-a-game-pad) was played on the simulated Pi. Not yet:

- **With a real pad and a TV:** whether she finds X, whether the message is read on a TV, how the stick bends under a thumb, and whether `gamepad.dead_zone` (0.12) is enough for a worn one.

## Game pads to try on a Pi

None was ever tried with a real one; the drivers were read against Linux's and SDL's, and mended ([`circle-usb-pads.diff`](../src/patches/circle-usb-pads.diff)). For each: found (the log's `upad1`), every button by name
(`lua print(require("gamepad").value(1, "a"))`), both sticks to their ends, pulled out with a button down, and in again after a `reboot` with the pad left in.

- **Xbox 360, wired:** its reports were dropped until 29 December.
- **Xbox 360's wireless receiver:** a pad switched on after the start, and off with a button down. LED 1 to 4 (`gamepad.led`) blink there where a wired pad's stay lit: left so.
- **Xbox One, One S, Elite; Series X or S:** the Xbox button; which length its reports have; a One S that was on Bluetooth before.
- **Another maker's Xbox pad** (PDP, PowerA, Hori, Logitech F310): does it start? Some PowerA want a rumble first, some Hori and PDP one more answer, and some PowerA their sound interface off for the Guide button (Linux's `xpad.c` alone, a pad each): left out.
- **PS3:** does it start by Circle's one command (0xF4)? Linux and SDL ask for two reports instead (0xF2, 0xF5); USB Host Shield does as Circle. Copies ("ShanWan") may differ.
- **PS4, both kinds.** Sony's wireless adapter (054c:0ba0) is not taken by the driver: with no pad in it, it may send what reads as a stick held up.
- **PS5 DualSense:** the names in `M.Maps` (`gamepad.lua`). The DualSense Edge (054c:0df2) is `b1`, `b2`, ...: its descriptor was not found.
- **Switch Pro:** Plus and Minus; how far the sticks go (the ends are Linux's defaults, 500 to 3500 of 4096; its own are in its flash); an 8BitDo in its Switch mode may hold the main loop 3 s as it is plugged in.
  Its rumble (`gamepad.rumble`, only by a script) sends an amplitude over what dekuNukem calls safe for the motors, and is not switched on first (subcommand 0x48): read there only, and left. **Look at it before a script rumbles one.**

## The simulator: what is next (29 December 2026)

The [simulated Pi](../tests/hostkernel/README.md#a-pi-with-no-pi) has a panel, the network, a game pad and the patch editor's page. The rule for it: no thing of its own to look after, but built on the test framework, used by the tests and tested as an ordinary suite. Next:

1. **The walks with the patch editor, by puppets:** P2.S1, P2.S3, P11.S2 and P8.S1's part were played by hand on 29 December, and what they found is in [`design/priorities.md`](design/priorities.md#worth-doing). No puppet has had the page in its hands
   yet (`tests/personas/run.py P2 P11`), and no walk was played on the Phone layout (P13.S3). The page in the Docker image: written, on the branch `w-simeditor-docker`, not built.
2. **A Docker tranche:** written, on the branch `w-testdocker`, and waiting for a faster network.
3. **The Docker image has no Chromium,** so its `light` skips one test, the patch editor worked in a browser on the simulated Pi (`tests/run-editor.sh`), and says so (31 December 2026: the image, a Pi 4 card and the
   other 134 kernel tests are right). To add to `docker/Dockerfile`, or to leave and say so in its README.
4. **What the TV shows, as text:** cheap, and not built. Pane 0 is the whole screen, so `md_pane_read` (0, 0, row, ...) for each row prints it, in any layout, with one line of Lua on the console
   (tried: the dashboard, the menus and the help page can be read). As a `./box tv` for P2, P6, P9, P11, P12, P18 and P21 it is ten lines, with the code page and the highlight to put into words. It shows no picture: colours, fonts, what flickers.

## Found by walking as P24 Harry (28 and 30 December 2026)

All that the walks found is mended, but for one: 0.17 s of silence in the puppet's recording (F10), not seen since. [What was done](design/scenarios.md#p24-harry-again-30-december-2026). It has not been walked again since.

Not on a Pi yet. To try there: the lock with real knobs, a drone retuned as it sounds, by ear, an hour on a stick, an evening with real players and a visitor's clock; the names of real USB keyboards in Device; and
the first `File` in the Record menu a few seconds after the start, on a card with many sessions' recordings.

## Circle 51 on a Pi: what is left to see

The move ([`upstream_patches.md`](upstream_patches.md#the-move-to-circle-51)) has passed the host tests and QEMU, and on 27 December 2026 the Pi 4 (6a31f2cd): it comes up by `tools/deploy.py try`, with Wi-Fi, telnet and FTP (850 files read whole), the medium tranche's 109 tests and its load. Not yet:

1. **Wi-Fi:** whether it joins as soon as before (the scan and the key handshake are both changed). A note over serial MIDI, whatever the network does.
2. **The network under load:** a large upload and download by FTP, compared byte for byte, with their speed before and after; [`netstorm.py`](../tests/hw/netstorm.py); RTP-MIDI, mDNS, OSC; a telnet client stopped (Ctrl-Z) and gone.
3. **The pitch.** Circle asks the firmware for the clock rate measured, and divides in fractions: a tuner on an A, over I2S and PWM, and `sound.sample_rate` other than 48000.
4. **USB on the Pi 4's xHCI:** a keyboard and a pad, plugged, pulled with a key down, knocked; a hub; a stick (every buffer goes a new way if it lies across 64 KB). An adapter for the network.
5. **The card:** a save, a recording and a card swapped on a PC (`support/diskio.cpp`); `sdfast=1`.
6. **A Pi 1 to 3:** the first USB device is tried again later, from the main loop. With nothing plugged in, no half second without MIDI at the start.
7. **Speed:** the length of the boot, against the kernel before. (`synthbench`: 1215 ns a note, the hash the same; an older kernel an hour before, c5d15f93: 1200. Not by turns.)

Circle's own `boot/Makefile` names a newer firmware since (20 August 2025). Ours was not changed.

## First: to finish the round of 27 December 2026

The fixes of the review and the hunt of the 26th are in main, tested on the host, in QEMU and by the hardware suite on the Pi 4. What was left when other work came first, in this order:

1. **An endurance run that passes.** The last (0.8 hours, 27 December 2026) failed twice. The Pi 4 restarted once: the power dipped, by the state of its RAM ([`design.md`](design.md#robustness), Robustness), on a supply that it had called too weak; **it needs a better supply
   before a long run says anything.** And a System Reset took 1.3 s as a file came over FTP: mended. What is left of that is the card's own: with resets every 2 s and uploads without a pause, 2 of 120 took 0.6 and 1.9 s, in one read of a folder that nothing else held up.
2. **The whole QEMU suite once more,** on an idle computer: [`tests/run-all.sh`](../tests/run-all.sh). Since the last whole run only the tests of what changed were run (the boot guard's wait, three tests, the MIDI suite's comparison).
3. **Speed on the Pi 4, against the kernel from before** (`c6819e04`, to be built), by turns in one session: [`synthbench.lua`](../tests/hw/synthbench.lua) for the DX7 (nothing should differ), and [`load.sh`](../tests/hw/load.sh) at 48 and at
   192 kHz. New and never timed there: the equalizer's filters (both EQs with every band on), the plate at 96 and 192 kHz, 32 filtered notes of the sampler. [`notelag.lua`](../tests/hw/notelag.lua) with 32 TGs while turning through performances, as a load
   begins a few passes later now. The figures go in [`performance.md`](performance.md).
4. **The network on the Pi 4:** [`netstorm.py`](../tests/hw/netstorm.py) for some minutes, [`midifuzz.py`](../tests/hw/midifuzz.py); then whether Wi-Fi hears 5 GHz: a frequency above 4900 in the list of networks heard (`md_net_heard`, the walkthrough's report). If there is
   none beside a 5 GHz router, [`circle-wlan-scan.diff`](../src/patches/circle-wlan-scan.diff) does not work and the line in [`quickstart.md`](../docs/quickstart.md) is wrong. The access point off for a minute, several times: the Pi must come back.
5. **With somebody at the Pi:** a USB MIDI keyboard's first message, after a cold start and after plugging in; the card pulled out, changed on a PC and put back; a recording saved while a reboot is asked for; a game controller's Guide held; and
   the rest of "Of the fixes of 27 December 2026" [below](#not-tried-on-real-hardware).
6. **By ear, the user's:** what is under "What the fixes of 27 December 2026 changed" below. Recordings of the DX7 before and after, the same names in both: `~/build/hunt-2026-12-26/fix/scratch-dx7/hear/`. Number 4 first: a held chord as its levels are turned.
7. **Tidied** on 31 December 2026, as the user asked. The hunt's harnesses (`~/build/hunt-2026-12-26/work/`) are kept for the next hunt, without what a build makes.

## To judge by ear

- **The plate reverb**, now that it is modulated (it never was before 23 December 2026). It
  is the default sound.
- **The new filters:** the drive and resonance mappings (`NL_*` in [`tgfilter.cpp`](../src/audio/tgfilter.cpp)), and
  whether the ladder's drive should keep the loudness (it now raises it). Oversampling only
  if the aliasing is objectionable.
- **The morph waves**, on the Pi: the two-table ones, and the long ones ([`waves.md`](waves.md#27-long-morphs-up-to-8-tables-p1-the-place-among-them-p2-the-tables-parameter) §2.7): whether 8 steps are enough, and how
  the drives of `wsodd`, `wseven` and `wstilt` are spread.
- **The overdrive**, on the Pi: chosen from samples made on the host, then in the editor.
- **Oversampling:** 1x against 2x and 4x; and the feedback, kept a 48 kHz sample late so that
  voices keep their sound (one high-rate sample would lose the DX7's fizz near 16 kHz at
  feedback 7, if that is ever wanted).
- **The waves' amount against velocity:** a straight line now, or a curve (one line to change).
- **The SID core:** its 16 voices, on both chips (`RENDER=FILE.wav tests/host/sid/sid-test.sh` writes them); the 6581's filter without its distortion.
- **The sampler core:** its 16 built-in voices, and soundfonts you know from elsewhere: their levels, the velocity's depth, the 0.4 of the attenuation ([`tsf-level.diff`](../src/cores/sampler/patches/tsf-level.diff)).
  `RENDER=FILE.wav [FONT=FILE.sf2] tests/host/sampler/sampler-test.sh` writes a phrase of each voice.
- **The pad core:** its 16 voices (`RENDER=FILE.wav tests/host/pad/pad-test.sh`): their levels, the formants of its choirs, how wide 40 cents
  sounds; and pads from samples of your own, with the pitch it finds in them.
- **HDMI sound** through a monitor's speakers.
- **What the fixes of 27 December 2026 changed:** the held notes of a DX7 voice as its levels are turned; its volume pedal on a bass (5 ms now); how
  its notes end at a panic (1.3 ms), and the sampler's (one block); the equalizer's and the sampler's new filters; the plate at 96 and 192 kHz, as at 48; an example's sound with
  [`spread.lua`](../examples/scripts/spread.lua) and [`morph.lua`](../examples/scripts/morph.lua).

## Not tried on real hardware

- **MIDI over Bluetooth** (`bluetooth.midi`): works on a Pi 4 with an iPhone or iPad, both ways, since 1 January 2027. [Not tried](ble.md#the-trial-on-a-real-pi): a Mac, Android, Windows, other Pis, and the setting on from the boot.
- **Sound to a USB audio interface** (`sound.also_usb`, built on 27 December 2026): on no real controller and no real interface. A C-Media dongle first, then a class 2.0 interface, then one
  with MIDI; the steps, in order, are in [`usb-audio.md`](usb-audio.md#the-day-that-one-is-plugged-in). What decides is what its interrupts take from the notes under load.
- **Recordings in the background** (`record.save = "background"`; why and how: [`background-saving.md`](background-saving.md)): on no Pi yet. On the Pi 4, in this order:
  1. `test rectake` on the console, then [`tests/hw/record.sh`](../tests/hw/record.sh) as ever (`"stop"` is to be as it was).
  2. `set record.mode once`, `set record.save background`, and play for 10 minutes to the SD card (.233's has room for 5, with `record.format 16`): no gap by ear in what is heard, nor in the file; Problems empty; `perf stats` for the longest pass. Then with
     [`notelag.lua`](../tests/hw/notelag.lua) while it records, and an FTP upload at the same time.
  3. A loop saved three times while playing: the three files, end to end in a DAW, have no seam.
  4. The plug pulled in the middle: the next start's Problems, and the file on a PC.
  5. The same to a USB stick, a cheap one too; one pulled out in the middle, with notes held; a USB keyboard on the same hub.
  6. If all is well: is `"background"` to be the default, and the release's (which records a loop)?
  7. A Pi 3 or Zero 2, whose card driver gives way since [`circle-sdhost-yield.diff`](../src/patches/circle-sdhost-yield.diff): first that it starts and saves a performance, then the above.
- **The card in RAM** (`boot.sdram`): tried on a Pi 4 on 27 December 2026 ([`performance.md`](performance.md#the-card-in-ram)). Not yet: a card with 200 MB to load; a sync with a new kernel in it, and
  `deploy.py try` with it on; the card really pulled out while it plays, put back, and a sync then (the driver takes it up again after one error: is that so for a card that was not asked anything for hours?);
  another card in, and a sync (refused?); the power cut in a sync. And undecided: whether the card's clock should be stopped as well.
- **The recovery as it is counted now** (27 December 2026): safe boots after two crashes, the hardware watchdog under its one owner, the restart at once when the audio stops (seen in QEMU, on a kernel made to stop it),
  the RAM page's new layout. The first start of a new kernel finds nothing of the last boot there, as after a power cut. And the serial port's sending through the devices' common queue, a note through thru to it timed.
- **Mono (a Pi 1) and eight channels (a Pi 5)** on the common audio path: the same to the bit on a computer.
- **What Lua had at most is never given back** to the rest: Circle's heap keeps freed blocks in lists by size, and joins none. Seen on a Pi 4 (`test buttons` makes so much garbage in one pass that 87 MB of 230 go there for good,
  the first time; the next Lua uses them again). It takes such work, of several kinds, to come near the limit, and then the Pi restarts. If it is ever met in playing: free blocks at the heap's end given back, or LuaJIT's large blocks from the arena.
- **An endurance run** of a night (`tests/test.sh endurance`; the longest so far, 0.8 hours, is [above](#first-to-finish-the-round-of-27-december-2026)): what is late in "busy",
  and whether its limits for a leak (`LuaGrowth`, `HeapLoss`) are right, only that shows.
- **The black box** ([`support/blackbox.h`](../src/support/blackbox.h)) on any Pi but the 4, where a crash and a hang were both told of after the restart. A 32-bit Pi's
  page is small (some 100 events, 1 KB of the log); it is known to compile only.
- **The static checks in GitHub's CI:** the step is there, and has not run yet.
- **Any Pi but the Pi 4.** The Pi 3 runs in QEMU only. The Pi 5's kernel, with its own I2C,
  has never booted. The Pi 1, 2 and Zero builds, which have no JIT, have never run. The wave
  table slots were sized on a Pi 4 only.
- **The pad core on any Pi but the 4:** how long a wave takes on a Pi 1 (perhaps some seconds: it has no NEON, and one core), and how many notes fit.
- **The screen with a PC keyboard:** the menus, the console and paging.
- **HT16K33 backpacks.** Tested on the host panel and simulated wiring only. Check the
  segment shapes, brightness, power cycling and responsiveness with a real pair and an LCD.
- **Any display on this version:** every display's start sequence was left out until 24 December
  2026, and since has run on simulated ones only. To see: an I2C LCD at power on, after a
  `reboot`, and with its power pulled and put back (it shows again within about 2 s of the
  next change); one changed while running; the quicker drivers. And an SH1106 (`ssd1306.controller`): is the
  picture in the middle, and are all 128 columns there?
- **The library** (the TG menu's) with an LCD and an encoder: how it reads on two lines, and what a real
  collection is like to go through by hand.
- **The walkthrough** (`debug.walkthrough`) with real hands. Played over telnet on the Pi 4 it found a made-up knob on free pins (the Pi's own pulls
  flipped them) and kept it, raised the volume and saved the settings. Not tried there: a real knob, button, LED or display, MIDI through the
  socket, the green LED by eye. To judge, with only a real LCD and [`docs/lcd_guide.md`](../docs/lcd_guide.md) on a phone: are its few words clear, does the
  guide answer what they leave open, and is it neither too quick nor too slow? (In QEMU and by made-up users it can be done so.)
- **`pinsafe` and `pinguard` on real faults.** On the Pi 4 what is right was found so (the DAC, the monitor, the Wi-Fi, pins that a board holds), a supply that
  dipped was told of, and an encoder's pin flooded with changes was switched off at once. Each wiring fault was tried on a made-up circuit only
  ([`tests/host/pinsafe`](../tests/host/pinsafe/)), and nothing on a Pi 5, whose pins are another chip's. To do with a breadboard:
  a KY-040 with + and GND swapped, one on other pins, a bare knob; an LCD at 0x3F, one with SDA and SCL swapped, one on GPIO pins;
  a wire from a DAC's bit clock to a knob's pin; an LED's pin to ground. Then: does the page on the screen read well, and the LCD's words?
- **The Pi's own LEDs** ([`docs/configuring.md`](../docs/configuring.md), The Pi's own LEDs) by eye. On the Pi 4 the kernel switches both, the red one four times for a
  fault, by its trace; nobody has looked at them yet. On other Pis neither pin was tried; the 3A+'s and the 500's red one are taken to be as the 3B+'s and the 5's.
- **Encoders and the reset button,** and holding it, also at power on, to open a locked card: in `headless-lockdown` that and the SysEx are the only
  ways out without taking the card out.
- **The lockdowns with real parts:** a USB MIDI keyboard, a PC keyboard and a drive (QEMU's only), and an LCD and a knob in `lockdown`.
- **A crash, by ear** ([`circle-sound-unstuck.diff`](../src/patches/circle-sound-unstuck.diff); QEMU has no sound DMA): it should go silent at
  once, on I2S, PWM and HDMI.
- **MIDI in** over USB; RTP on a network that reorders packets; a DIN lead pulled with keys held
  (from a keyboard that sends active sensing the notes end within half a second).
- **The MIDI clock from a real sequencer or DAW,** over USB and RTP: its jitter there. By the serial input a Pi 4
  follows a made-up one (97 bpm: Start, the beat, Stop, and back to the internal tempo).
- **USB drives:** [For lua-1.8](#for-lua-18-usb-drives).
- **USB errors on a Pi 4 or 5** ([`circle-usb-errors.diff`](../src/patches/circle-usb-errors.diff)). A port's power cut and back works on a
  Pi 4. A halted endpoint (a keyboard with a bad lead) and a transfer or command that hangs have
  met only a made-up controller (host test `xhci`), and a Pi 1 to 3's parts only QEMU.
- **Errors hard to make:** the SD card's retries ([`circle-emmc-retry.diff`](../src/patches/circle-emmc-retry.diff)), the Pi 5's I2C
  limit, Wi-Fi's error paths.
- **USB gadget mode** (`usb.gadget`: the Pi as a USB MIDI device) was never tried on a Pi: its code runs against a made-up controller and computer
  (host test `gadget`). A Pi 5's SPI (`spi5`) and its DAC's sample rates likewise.
- **Of the fixes of 27 December 2026:** Wi-Fi on 5 GHz alone, or hidden; a router that protects its management frames; a Mac's RTP session after
  2 minutes away; a USB network adapter pulled out (is mDNS there after it is back?); the card taken out, changed on a PC and put back while MiniDexed runs; the mark that a hang
  leaves for the boot guard; a restart that waits for a recording's save; a game controller's Guide held.
- **Does a Pi 4's USB controller tell of a short control read?** Ask a device for 255 bytes of its device descriptor: if it says 255, the data stage wants
  "interrupt on short packet" (`xhciendpoint.cpp`), else a descriptor cut short is only seen as zeros.
- **`sdfast=1`** on .233: a card that failed at 50 MHz there could not be recovered with
  nobody at the Pi.
- **The CPU guard on a hot or overloaded Pi.** Still to do with [`load.sh`](../tests/hw/load.sh): a load past 90% of
  a chunk (notes taken away, none late, and back after 30 s, without flapping), and a Pi
  taken past 72 °C (it cools before 78 °C and the clock never drops).
- **The patch editor's Phone layout** on a phone, and in Safari.
- **The patch editor's synths** ([`editor-cores.md`](editor-cores.md)): how the SID's panel looks and plays (the square's and the pad's: approved); eight pads or SIDs at once on a slower computer or a phone; a performance with one sent to a Pi, whose kernel has it and has not.

## Known problems

- **TCP to the kernel in QEMU closes at once** (28 December 2026, while making `docker/mdx`): with the static network of `tests/run-net.sh`,
  telnet and FTP on, and QEMU's user network forwarding host ports to 21, 23 and 9000-9015, a client's connection is accepted and closed in
  the same millisecond (`telnet: Client 10.0.2.2 connected`, `disconnected`; `ftpd[1]: Connection closed`), and the client gets no byte, not
  even the telnet hello: the first `Send` seems to fail. No test talks TCP to QEMU, so it may never have worked (Circle's TCP over QEMU's
  usb-net and slirp?). With it, `docker/mdx diagnose` and `update` could be tested with no Pi (`mdx sim qemu` would forward the ports).
- **The made-up users past the full tranche's 200** (`tests/simusers/run.sh 1000`, 27 December 2026, after the harness's two mends of that day): 9 faults of ours, not yet looked at, nor
  whether they are the harness's: "the file was changed without a yes" (seeds 401, 408, 630, 749, 793, 824, 870: chaos users but one, lcdslip), "Volume knob was switched off unasked" (839),
  "not working, and not said: Volume knob" (270). `run.sh -v SEED` gives each one's log.
- **Large soundfonts and the boot** (the core sampler): each file's presets are listed as Lua starts, and to find them FatFs goes through the file's clusters: 14 ms for 17 MB on .233's card.
  With many files of hundreds of MB a list kept on the card would be quicker.
- **The sampler's WAV files** (1.8), left out: slicing a loop over the keys, layers by velocity (names such as `kick v1`), a list of old recordings to choose from
  (only the last is offered), crossfaded loops, and folders with the samples on a drive in the lists (a name typed or scripted works).
- **Two fonts that do not fit together** (the core sampler): the new one is refused while the TG has the old one.
- **Notes wait while the main loop itself uses a file and the card pauses** ([`performance.md`](performance.md#latency-boot-and-memory)). The jobs' files go by a task ([`files.lua`](../src/lua/files.lua)). At once, still:
  a voice stored or kept, and its sidecar; a script stored over SysEx; a recording of `record.save = "stop"` (the sound is muted then); a bank's voices, a checkpoint and a script read for the first time; what a script opens
  itself. Such a one also waits if the task is in a write that the card holds up: FatFs lets one in at a time.
- **Other main-loop steps** are under 10 ms, but for a long script compiled (13) and the dashboard laid out again as the help page closes (10; 20 to 48 in a long run, as LuaJIT compiles it anew).
- **Network MIDI waits while Lua holds up the loop:** it runs in Circle's tasks there.
- **A flooded log runs behind** on the screen while the flood lasts: `MaxCellsPerFrame` is a
  constant. A setting beside `screen.budget_us`, measured at a few values, would settle it.
- **exFAT after a write error** (a USB drive): a file whose name went to the drive and whose clusters did not, is said to have failed; the next save over it is refused once more, and the one after that goes.
- **The watchdog's stop may be lost once:** its interrupt sets Lua's hook while LuaJIT itself changes its dispatch table (a trace begins or ends), and the table is left without it until the next
  trace. The restart after `lua.watchdog_reboot` ends it. Interrupts off in `lj_dispatch_update` would mend it (a diff to LuaJIT).
- **A panic on an audio core** can draw while core 0 is inside a frame: garbled at worst.
- **`md_tg_notes`** takes each TG's render lock at the frame rate. A snapshot from the audio
  core would avoid it.
- **A response or wave no script here defines** is saved as linear or sine.
- **Raspberry Pi firmware:** only the Pi 4's is new on the release's card (1.4 s off the
  boot); that for the other models is untried. Nor has a newer EEPROM bootloader been, which is
  most of the 4.2 s before the Pi's clock starts (.233's is of January 2023).
- **`debug.profile` repeats an old peak** (read, 29 December 2026): it prints the longest chunk since the start each second, not the last second's, as its text says (`md_audio_chunk_max(0)` never begins anew: [`main.lua`](../src/lua/main.lua)).
- **Two live pages at once on one MIDI port** take the link's one watch from each other at each renewal (4 s), and each is told its values
  from the first again: a synth with many values (the SID's 146) never shows the rest. A reloaded page is not that (the old one asks no more);
  two tabs open are. A watch for each page (the `watcher` it sends) would end it.
- **Tests that can fail on a busy host:** `debug`, `boot`'s release case, `watchdog`, `record`,
  `screen`, `screenfault`. Run the suite on an idle one. `net` failed once in six runs
  (24 December 2026: the address never shown), not reproduced, not even with every core busy.
  `usbdrive` failed once in a full tranche (28 December 2026: the three checks after a USB drive pulled out
  while it records), and passed seven times alone. In the same tranche the patch editor's live page in `remote`
  failed in two of the six cores' runs, and passed in the others.
- **QEMU's console** takes 2 KB a command file (Circle's receive ring).
- **.233's card** has a 256 MB file system with 512-byte clusters, so recordings save slowly.

- **Plugging in a USB device holds the main loop** for 0.2 s or more, and notes wait: "plug in before you play" ([`docs/configuring.md`](../docs/configuring.md)). A task of its own for the
  set-up, with waits that yield, would end it.
- **Two names on one file:** a power cut inside a rename to another folder leaves both, and deleting one frees the other's clusters.
- **On a Pi that loses its RAM in a reset** a hang after the first minute is not counted by the boot guard: its mark is in RAM only.
- **A `.json` performance** whose name has letters that code page 850 has not is not listed (a `.lua` one is).
- **The DX7 TG's own** compressor, filter mode, output and poles click as they are switched; a change of the effects' route cuts what goes out of it; the plate is too long below 44.1 kHz.
- **A change of Mono** ends a TG's notes, but the engine keeps the pitches of the keys held: with a shift changed in between, their key up may end another key's note (read, not tried).
- **A thru route that changes** lets notes go on cable 0 of the USB device it sent to, not on its other cables.
- **A script's algorithm whose script is not loaded** is kept by a bank, not by a performance.

## Synth cores

A synth for each TG ([`core-design.md`](core-design.md#a-synth-for-each-tg)) and what moves each note ([there too](core-design.md#what-moves-each-note)) are built.

- **SFZ files in the sampler, with round robin:** for lua-1.8, not begun ([the plan](plan-1.8.md#sfz-files)).
- **The piano** (`piano`), an experiment, is a draft until the user has heard it: to keep, to make better ([`engines.md`](engines.md#the-piano-srccorespiano)) or to take out.
- **The granular synth** (`grain`) is a draft until the user has heard it ([`engines.md`](engines.md#the-granular-synth-srccoresgrain)).
- **The drums** (`drums`) are a draft until the user has heard them ([`engines.md`](engines.md#the-drums-srccoresdrums)).
- **The electric piano** (`epiano`) is built, and a draft until the user has heard it. Left out, as the host has neither: the key's release velocity (a quick lift damps faster, and knocks) and a half pedal; the pedal's own thud, as a core is not told of the pedal; the stereo spread of the keys. Each would be for more than one core.
- **After the synth cores' move into their folders** (27 December 2026): the whole QEMU suite, a build for every Pi, and the other cores on a real one. Done so far: the same machine code in QEMU's kernels (the DX7 alone, all five), the tests of what changed, and the DX7's kernel on the Pi 4.
- **How kernels are packaged:** one with every synth and one with the DX7 alone (the user, 1 January 2027; [the plan](plan-1.8.md#the-licence-of-a-kernel), stages 18 and 19). `KERNEL_MAX_SIZE` is 8 MB since that day.
- **Before a release has them all:** built for every Pi (done, [the plan](plan-1.8.md#the-kernels)), and measured on one that is no 4. The pad, the SID and the sampler are no drafts since 26 December 2026, so what their files mean is fixed; the rest are, the square as the one to copy.
- **Blending two voices** for every synth ([`morph.lua`](../examples/scripts/morph.lua) knows the DX7's bytes only): `S.voice_random` in [`synthcore.lua`](../src/lua/synthcore.lua) does it already between two voices of a described synth, at random. With a place given in place of chance it is a small function for scripts; the script needs a branch for it.
- **The overdrive oversampled for the others too,** as the DX7's is: it runs at twice the rate inside in any case. Only if somebody hears it.

**Smaller:**

- **The overdrive of the other synths by ear** (the pad and the sampler: how loud it leaves them, as its make-up was measured on DX7 voices), and its time on a Pi (28 December 2026, none answered): on a PC a chunk of 8 notes takes as long as before with it off, and 3 to 6 µs more with it on.
- **Several synths by ear,** and on another Pi than the 4: not tried.
- **The core `retro`** ([`engines.md`](engines.md#retro-srccoresretro)), new on 29 December 2026, is a draft until the user has heard it: seven recordings of its chiptune effects are in `~/build/w-retro-out`. To judge: whether they sound like what they are called, how loud they are beside each other, whether `frames` and `bits` are coarse in the right way (a level's step takes 1.3 ms, a chip's
  is at once), the drums. Before it is no draft: its names and choices looked at once more, as they are promises then. **Its time on a Pi** is not measured (none answered): [`chunkbench.lua`](../tests/hw/chunkbench.lua), and Open Hat with all its notes.
- **Settings of a core's own** in `minidexed.lua`, but `synth.params`: `settings` is refused until a core needs it.
- **The DX7:** its harmonic tables got ready as a font is.

**Not now, as each can be added without breaking anything:** scripts with parameters of their own (tried, and works: a file keeps what it does not know), roles ("this is the brightness", for a
knob that works with any core), a parameter shown only if another has some value, the most TGs a core can serve, a core whose sound does not come through `Render` (real SID chips), MIDI-CI.

## To measure on the Pi before changing

- **Lua's collector on a Pi slower than a Pi 4.** `collector.KBUs` (20 us of collecting for each KB added) is for a Pi 4, whose cycle takes 6.3 us a KB in use as `test collector` measures it. In QEMU it takes 16 to 20: there LuaJIT began its own cycles where much garbage is made, the 20 to 35 ms at once that [`collector.lua`](../src/lua/collector.lua) is there to prevent. If a Pi 3 or a Zero 2 takes as long (`test collector` says it; none was tried), the collector could measure its last cycle and go by that. The test gives a slower processor more time by itself, so it does not show this.
- **The quick path takes a whole note or none** ([`performance.md`](performance.md)): one operator on a wave
  sends the note down the old path. The sines of such a note could go the quick way, the
  wave called in between.
- Finished notes are retired only when Lua asks (ENGINE-10).
- FTP downloads are read in pieces that do not line up with sectors (net-12).
- `display.Chunk`, for the quicker HD44780.
- Store Voice and Keep write the bank and its sidecar in the key's event, and say at once how it went. In a job (`files.beside`) notes would not wait, and the menu would say so a moment later.
- One byte of a DX7 voice written makes every live note's update run whole; and `op_table`, whose place is in the middle of `Dexed`.
- A very long MIDI file as it is read: single passes of 28 ms on a PC.

## Undecided

- **An FTP upload whose client closes both connections without waiting for the reply** counts as
  killed and is dropped ([`docs/configuring.md`](../docs/configuring.md)). FTP programs wait; a home-made script may not.
- **A UDP sender that vanishes** with the network up, and never sent active sensing, leaves its
  notes on until a panic: nothing says that it has gone.
- **A script's MIDI handler that fails** takes the script's other MIDI handlers, not the script.
- **An edited built-in module** is compiled (quick), so a loop in it cannot be stopped as a
  script's can. The hardware watchdog ends it.
- **exFAT:** an entry that lies across two sectors can be cut in half by a power cut, and that file is lost. FAT32, the
  card's own, cannot.
- **The presets' notes:** 16 TGs at 192 kHz and 32 at 96 kHz play 16 notes a TG as 32 took all
  the time; 32 now take about 80%. The same for the 24 notes of 64 TGs (81% with 32).
- **The settings transcript:** each recording with every change to a setting while it was
  made. On ice (the user, 23 December 2026: the use is not clear).
  - A readable record, or an exact re-render? They need different work.
  - The engine's event hook already sees TG parameters. Voices, effects and curves would
    need about a dozen more hook points.
  - The cheap middle way: write the TG parameter changes the MIDI file leaves out, which are
    in the ring already, as text beside it.
- **EG shift at release, and the fixed mode at the 0.5 multiples** (TX81Z): no source found,
  so ours are choices.

## Ideas

- **The editor for every synth** ([`editor-cores.md`](editor-cores.md)), all built: the names of a card's banks and fonts asked of the Pi.
- **The editor:** playing key curves and scripts' algorithms.
- **The live page** ([`live.html`](../patch_editor/site/live.html)): the DX7's envelopes and algorithm drawn, as the editor has them (not now: the user, 1 January 2027); the
  performance's name; a voice stored in a bank from there.
- **The screen:** designs from REXPaint (`tools/rex2lua.py`: a `.xp` is gzip, an int32
  version, the layer count, then each layer's width, height, and cells by column: uint32
  glyph, RGB, RGB); a log line's file
  and line.
- **Waves:** tables chosen by octave, if aliasing matters; importing TX81Z voices; more of
  its ACED.
- **A performance changed with the old one's notes still sounding,** and its echoes: a study first (TGs to spare, pedals held,
  the effects the two share, the CPU).
- **Upstream's reports of USB devices,** to try if one comes to hand: a Korg nanoKEY2 and an Akai SynthStation25 on a Pi Zero W
  plugged in at power on (its issue 1042), a Komplete Kontrol A49 (discussion 1032), Arturia keyboards' chords on a Pi 1 to 3
  (Circle's issue 676: notes lost).
