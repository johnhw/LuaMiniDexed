# What to change first, from the persona review

> **Read it** before you choose what to do next for the people of [`personas.md`](personas.md), and before you add what one of them asked for: it may be under [Not to be done](#not-to-be-done).
> **State:** a proposal of 29 December 2026 for the user to decide; nothing in it is built. Each finding named was looked at again in the source or played on the simulated Pi.
> **In short:** the features are there. What fails is telling: a box that forgets without a word, says "Saved" where it does not fit, warns of what is no fault, and writes over work at one press.
> Ten things to do first, small, that hinder nobody or nearly; then what needs an answer first; then what not to do, and why.

**Parts:** [The causes](#the-causes) · [Do first](#do-first) · [Worth doing](#worth-doing) · [Not to be done](#not-to-be-done) · [How far to trust it](#how-far-to-trust-it)

A walk's number (P5.S2) is in [`scenarios.md`](scenarios.md). *Played*: seen on the simulated Pi, by the review or after it. *Read*: from the source. Cost: small is up to two hours, medium up to a day.

## The causes

Some 300 findings, and most come from six causes:

1. **What the box forgets, it does not say.** The volume, PCCH, Clock and the Record menu's Mode and Saving last until power off; a TG's settings until another load; the venue EQ and learnt CCs for ever. One menu, three rules,
   and none is shown (P1, P5, P6, P8, P9, P11, P13, P16, P17, P18, P22, P24).
2. **The display's words were made for more than 16 columns.** The title pushes out what matters: "Saved", the TG's number, "15:00" (P1, P2, P5, P6, P8, P13, P14, P16, P22).
3. **One press writes over or throws away,** where Delete asks (P1, P2, P5, P6, P9, P13, P14, P16, P17, P18).
4. **Problems cries wolf, and is talked over.** The card's own performances raise warnings about nothing, while real faults go to the log only (P1, P3, P4, P5, P10, P11, P12, P15, P17, P18, P19, P21, P23).
5. **The first steps have no answer,** where the least expert are: the first turn does nothing, a press on Load does nothing, a hanging note has no way out (P1, P3, P4, P5, P10, P11, P18, P22).
6. **The docs know, but not on the page that is open.** One who was given a box reads how to write a card; a live coder is not told how to keep the hour (P4, P5, P8, P9, P10, P14, P15, P16, P17, P20, P21, P23).

## Do first

In this order. None needs a new idea or setting, and one alone (6) a new file on the card.

| | What is wrong now | Who meets it | The smallest change | Whom it could hinder | Cost | Evidence |
|---|---|---|---|---|---|---|
| **1** | **Recorder: a second press throws the take away.** Rec/Stop holds the loop, the next press starts from empty; one turn of Mode empties it too. Save, which would keep it, opens an empty line and waits for another press | P6 (lost 2:37 and did not notice), P13, P16 (waited at the empty line), P9, P24 | Rec/Stop on something held and unsaved saves it. A turn of Mode with something unsaved waits for a yes. Save comes first in the menu and says "Select: save 9:40" | who wants to throw a take away: one press more | small | played: 48 s held, a press, 0 s; Mode turned, idle. [`record.lua`](../../src/lua/record.lua) `toggle`, `configure` |
| **2** | **No panic on the box.** A note that hangs ends by a trip to Load, or the power. (All Notes Off, which the quick start advises, leaves a stuck pedal down; All Sound Off lifts it) | P1.S3 (27 s of drone); P5, P16, P18, P22 | a long press of the volume knob, which does nothing now, is `panic` in [`luaminidexed.lua`](../../hwconfig/luaminidexed.lua), with a word on the display; the quick start says it, and names All Sound Off | nobody: the gesture is free. A slow press meant as mute stops the notes, and they can be played again | small | played by P1; the preset has no such row |
| **3** | **The first turn or press after power on does nothing,** the volume knob's and a panic button's too: the welcome takes it | P1, P3, P4, P5, P10, P18 played; P16, P22 | the menus' own input goes on ending the welcome only (they cannot be seen under it). Any other action, volume, mute, panic, a performance, ends it and acts | nobody. It changes a choice made with the welcome, whose reason holds for the menus only | small | played: three clicks of the volume, nothing. [`menu.lua`](../../src/lua/menu.lua) `welcome_input` |
| **4** | **Problems warns of nothing, and is overwritten.** `TG6: bank 3: not on the card` comes though the TG's voice is in the file: 356 of the card's 362 performances name a bank that it has not, 354 of them with all the voices that need it in the file, and one kept as the start-up says "1 problem" at every start. A real problem's message goes as the network's address takes its place (with a cable, before it can be read; over Wi-Fi the address comes some ten seconds later, not tried). And real faults are no problem at all: `hdmi` on a Pi 5 (silence), a modulation route that is dropped | false alarm: P1, P5, P10, P11, P15, P17, P18. Lost message: P3, P4, P15, P21. Not said: P3, P12, P23 | no warning when the TG has its own `voice_data`; the address waits while a problem shows; those two faults become Problems. "None" says "Select: log", as the log is written only after a start with problems and an old one misleads (P19, P23) | P14, P15 lose a hint of a bank they forgot: it stays in the log | small | played (Concert D as the start-up; a misspelt setting). [`performance.lua`](../../src/lua/performance.lua) `apply_tg`, `mod`; `menu.lua` `net_up`; [`minidexed.cpp`](../../src/core/minidexed.cpp) |
| **5** | **Titles that do not fit.** After Save as default the display says `Save as default` / `Default`: "Saved" has no room. Voice says `001:001      TG` on every TG, as the MIDI mark takes the last column. `Always, last 15`, `Save as defaul` | "TG": P2 (changed the wrong TG), P8, P14, P22; "Saved": P1, P5; cut words: P6, P13, P16 | line 1 laid out for the columns that there are. *Save as default* becomes **Use at start**, which fits, and is what P1 and P5 looked for. A host test: every item's name and message at 16 columns with the mark on | who knows the old name (the docs change with it) | small | played, both |
| **6** | **What the menus set for the box is gone at power off, unsaid:** PCCH, Clock, Record's Mode and Saving | P8 and P22 (the next day a program change changed voices instead of the performance), P6, P13, P9, P24 | kept on the card as set, as the venue EQ and the learnt CCs are ([`ownfile.lua`](../../src/lua/ownfile.lua)); the settings file still says what a new card has. The volume is another matter: [below](#worth-doing) | P16, P19: a box to be left as it was has `readonly`. Who edits the file and wonders why it does not count: say so in it | medium, one file | played by P8, P22, P6; [`configuring.md`](../../docs/configuring.md) says that it is so |
| **7** | **Overwrite, Save as default and Store act at one press,** and undo does not reach the card. The card has no second copy of its first sound | P6 wrote over a factory performance by a miscount; P2 backed out of Store in fear; P16's pupils; P1, P5, P14, P18 | a No/Yes as Delete has (No first), but not when a Store's place is empty; the start-up performance is in a bank of the card too. [`ui-graph.md`](../ui-graph.md#recommendations) has it as "to do later": six people met it or fear it, so sooner | P1, P2: one click more a save | small | played by P6 (its log, 00:58:25); `menu.lua` `H.save`, `H.store` |
| **8** | **Five plain faults.** (a) *Split* on a second TG at the same key leaves it one key, `C3..C3`: P22's bass, piano and strings. (b) `{ "perf_bank:5", "perf:3" }` on one button loads 3 of the old bank. (c) A script's settings in the menus cannot be learnt, which the docs promise. (d) *Learn CC* then offers the item shown before, and learns that. (e) With `midi.notes_off_by_device` on, a visitor's All Notes Off still ends a drone whose TG has its channel off, and stops everyone's loops | (a) P22, and who layers; (b) P10, P22; (c), (d) P3, P8, P21; (e) P24 | (a) a TG that the first split cut just below the key gets its top back; (b) `perf:N` heeds the bank asked for before it; (c) `setting_item` gets its path; (d) an item with none clears the target; (e) the setting spares such a TG, and the looper heeds the device | nobody | small | (a) to (d) played (a knob for the arpeggio's Steps moved TG1's cutoff); (e) played by P24, and read |
| **9** | **The card and the docs, where a person looks.** `lua/scripts/` and `tuning/`, which the docs name, are not on the card. "A mistake never silences what was playing" is not so 5 s after a reload | P4, P9, P10, P21; P12, P24; [the list](#the-docs-lines) for the rest | the two folders with a line in each; the lines below | nobody | small | the staged card; `scripts.lua` `Probation` |
| **10** | **The console does as asked and says nothing.** `perf save` writes over the file without a word, `perf` gives numbers and no name, `set` says "(applied)" and not that it goes at power off | P17, for whom it is the display; P9, P19, P23 | `perf` gives the name and the bank's list; load and save say how they ended, with the file; `set` says "till power off" | who reads its answers by a program: none known here | small | played |

### The docs' lines

One sentence or two each, for 9. All were checked.

| Page | What it lacks |
|---|---|
| [`quickstart.md`](../../docs/quickstart.md) | "Were you given a box? Begin at Plug in and play"; the volume knob where it says that it starts quiet; that Performance is where whole sounds are, and Use at start; from a computer or a DAW: `usb.gadget`, All TGs → Channel, and the performances "INIT-Multitim." and "pure DX7"; that telnet is off till set; "Asking for help? Send these files"; Lock in the list of the top menu; that a Pi 5 is silent on `hdmi`, where the setting is given; `sysex/voice/` in the steps of an upgrade |
| [`live_coding.md`](../../docs/live_coding.md) | to keep the whole session: Record's Mode and Saving, as [`playing_together.md`](../../docs/playing_together.md) has it; that a late error stops a part; that a reload lets go the notes held; that FTP and telnet are off as the card comes |
| [`using_lua.md`](../../docs/using_lua.md) | the ADC example reads just below 0 V as full (`% 32768` of a signed number): take 32768 and more as 0; say once that nothing answers; not over 3.3 V; and as a source for the modulation, not `set:` |
| [`README.md`](../../README.md) | in its first table, 16 TGs on a Pi 4 as the card comes, 32 by a setting; that pads play notes *once set up*; one sentence on the other synths |
| [`configuring.md`](../../docs/configuring.md) | `iron` obeys program changes: `midi.program_change = false` beside it |

## Worth doing

Each with the question to be answered first.

| What | Who | The question |
|---|---|---|
| **The volume as it was left.** The wish of the most people, and the one thing Andy's walk fails by: 27 again at each start | P1, P5, P8, P11, P16, P18; played | "It starts quiet on purpose" was decided for the first day, and holds for it. May a box start as loud as it was left? Proposed: yes, kept with 6 of the list above, but never louder than a limit (`sound.start_limit`, 64?); 27 on a new card. It is one setting more. Or only the words "till power off" on the volume's screen |
| **A program change that changes the sound says so.** It gives every TG on its channel a new voice, unasked and without a word; a layered piano becomes one voice | P1, P18, P22, P3 (in `iron`); played by P3, else read | the default stays, as P8 and P22 need it. A message, and a step of undo: does either cost a note's time? |
| **A name that says something.** New offers `Perf000123`, one letter a click; six people kept it | P5, P6, P8, P14, P16, P18, P22 | TG 1's voice name, as the one offered? Or empty? |
| **An answer to a press on Load.** It does nothing: P1 took his piano for chosen, P11 did not know if it had loaded | P1, P5, P11, P18 | "Loaded: play", or a way to Use at start? One of them, not both |
| **A word for sounds at the top.** "Tone" comes first and leads to TGs; whole sounds are under Performance | P5, P11, P16, P18 | Performance first in the list? It moves what P14 and P15 know by hand; a second item "Sounds" is one idea twice |
| **The arpeggiator on one channel, and on when it is On.** It takes the notes of all channels, bass and drums too, and starts with Mode at Off | P3, P6, P8; read and played | a Channel in the example alone, or in the scripts' `script_settings` for all? And Up, not Off, for a performance that has no such setting yet |
| **After a MIDI Stop with no clock,** `auto` goes to the internal tempo in half a second, and keys that are down play on | P3, P8; read | what do real sequencers send? Try one before changing |
| **A script that fails late** leaves its part silent, and `script status` still says "loaded" | P9 (−70 dB on her stream), P4, P21, P24; played | the last good one again, at any time? A loop of failures must end somewhere. The status and the display can say it at once |
| **The set list** keeps its place over a restart, follows a program change, and takes the performance that plays from its menu | P22, P1; read | the first two are plain. Is the third a script's work, or is a file enough? |
| **A learnt knob that jumps** (`midi.learn_pickup` is off, and in no menu) | P2 (47 to 78 at a touch), P3; played | on by default for a new card? Endless encoders do not care |
| **A way back that is seen,** on the knob | P1, P5, P16, P18 | as [`ui-graph.md`](../ui-graph.md#recommendations) has it: a Back row, or a click on a value |
| **A program change for the performance that plays** loads it again, and edits not saved are gone; a DAW may send one at each Play (not tried) | P8, P22, P3; read | ignore it if it is loaded already, or is it someone's way back to the saved sound? |
| **Loops with a Device.** A TG that is given a Device no longer plays the looper's notes, and the page advises both | P24; read | does a loop go to the TGs that heard the keys? Till then a line in [`playing_together.md`](../../docs/playing_together.md) |
| **What is saved beside a recording** is the performance as the loop began, not as it is at Save | P6, P13, P16; read | both files, or the later one? And that save is not mended after a power cut, as a background one is |
| **A state that comes back, and work that is kept** | P16, P19; read | `readonly` refuses New and Keep. A mode that locks only the start-up performance and the settings, or an example `startup.lua` that takes Overwrite, Use at start and the SD Card item out of the menus? The second is no new mode |
| **To play with a game pad alone** | P11; played with the knob | `chance.lua` can play by itself. Which button plays, and who tells her? With a real pad and TV |
| **The editor makes a bank of 32,** and says that a TG's filter and an operator that is off are lost in it | P2, P14; read | the list to fill: the library's? The words first |
| **Ctrl+F through all menus** | P12, P6; read | what does it show for a setting that is only in the file? |
| **Moving from upstream:** [`ini2lua.py`](../../tools/ini2lua.py) says on the terminal what it left out, and that pan and sends differ | P15, P23; read | convert pan and sends too? By ear, with a real old card |

## Not to be done

| Asked for | Why not |
|---|---|
| A Help item on the LCD (P5) | sixteen columns are no manual. The quick start's line, and a card in the seller's box |
| A dashboard in very large text (P18) | first a person before a real TV; a script can lay one out |
| Favourites for whole sounds, Rename, tags (P18, P5) | a bank is a list of favourites; one's own files are renamed on a computer |
| A tone, clicks or MIDI back that says which performance plays (P17) | a script's work, on `performance.applied`: a good example if he asks |
| A bench mode for the walkthrough, serial numbers in its reports (P19) | one builder. The report's name for the box is a line, when next in there |
| A screen for "now playing" that a knock cannot change (P22) | there is the lock, and `performance.select_to_load` |
| A menu that makes modulation routes (P3) | deep, and on 16 columns bad. The editor and the file have it |
| Bigger steps when the knob is turned fast (P16) | a second meaning for the same turn, and a jump too far on stage. An operator is silenced by its Enable |
| The live page over Wi-Fi without MIDI (P13) | a second link is a second thing to keep. OSC is there; a line in [`patch_editor.md`](../../docs/patch_editor.md) |
| All TGs → Low and High; Performance → New from nothing (P22) | Split does the first; "INIT-Multitim." is the second, once it is named |
| The DX7's function changes over SysEx (P14) | real, but one person with one panel. A word in the docs that they are passed over |
| Init Voice, carriers marked, operators' labels (P16) | the patch editor shows them. INIT VOICE is in [`open.md`](../open.md#synth-cores) already |
| Kernels with more synths in the release (P6, P8, P12) | undecided for its own reasons ([`open.md`](../open.md#synth-cores)); this review only counts three who ask |
| The recorder writing as it plays, by default (P13) | most have mains power, and it fills the card. It is two items in the Record menu, and 6 of the list keeps them |
| A mode louder than a warning when a preset is too much for the Pi (P12) | the guard acts, and he likes to find out. That it took notes could be a Problem, when next in there |

## How far to trust it

- **How it was made:** by [`tests/personas/run.py`](../../tests/personas/README.md), for 24 people on 29 December 2026, at 11d2fb54: a reader of the source and a puppet at the simulated Pi, apart, then one that compared them. The raw
  reports are in `notes-local/persona-review-2026-12-29/`, not in git. They are claims. What stands under Do first was read again in the source, and played again where it says only "played"; "played by P6" is in that puppet's log. Of Worth doing, the cause was read again, not each detail.
- **Once each, with mild hands,** and no person. Harry's puppet was cut off before its diary: his row is from the reader and the box's log. What it says of discovery is an agent's idea of a person: P5's puppet found the volume in 44 s, a real David may not.
- **What the simulator could not play:** HDMI and the TV, a game pad, the patch editor, a real MIDI clock or DAW, SysEx from a DX7, the boot modes (`readonly`, `iron`: its kernel leaves them out, which made two puppets think that they
  do not work), the look at the wiring, a Pi 5's or a Pi 4's speed, sound by ear. So P7, P11, P13.S1, P13.S3, P19.S1 and P20 rest on the source alone, or nearly.
- **The box's own faults that misled a puppet** were found, kept out of this list and mended: silence after a load (it listened too late), a note left on, "no message at the start" (it showed the last picture only).
- **The menus' graph** (`uigraph.sh -a`) is as it was on 28 December: 12.1 actions to an item on average, no trap, the same places that write over unasked. The puppets met them (7); the rest of the list no graph can see.
