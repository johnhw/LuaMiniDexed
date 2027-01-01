# What to change first, from the persona review

> **Read it** before you choose what to do next for the people of [`personas.md`](personas.md), and before you add what one of them asked for: it may be under [Not to be done](#not-to-be-done).
> **State:** the ten things to do first are done, and the volume as it was left, as the user decided, on 29 December 2026. Fourteen more, of 30 December, are done too, and five that Harry asked. Under [Worth doing](#worth-doing) is what is still for the user to decide.
> **In short:** the features are there. What failed was telling: a box that forgot without a word, said "Saved" where it did not fit, warned of what is no fault, and wrote over work at one press.
> That is mended; what is left is decided and waits, needs an answer first, or is not to be done, and why.

**Parts:** [The causes](#the-causes) · [Done](#done) · [Worth doing](#worth-doing) · [Not to be done](#not-to-be-done) · [How far to trust it](#how-far-to-trust-it)

A walk's number (P5.S2) is in [`scenarios.md`](scenarios.md). *Played*: seen on the simulated Pi, by the review or after it. *Read*: from the source. Cost: small is up to two hours, medium up to a day.

## The causes

Some 300 findings, and most came from six causes, as they were then:

1. **What the box forgets, it does not say.** The volume, PCCH, Clock and the Record menu's Mode and Saving last until power off; a TG's settings until another load; the venue EQ and learnt CCs for ever. One menu, three rules,
   and none is shown (P1, P5, P6, P8, P9, P11, P13, P16, P17, P18, P22, P24).
2. **The display's words were made for more than 16 columns.** The title pushes out what matters: "Saved", the TG's number, "15:00" (P1, P2, P5, P6, P8, P13, P14, P16, P22).
3. **One press writes over or throws away,** where Delete asks (P1, P2, P5, P6, P9, P13, P14, P16, P17, P18).
4. **Problems cries wolf, and is talked over.** The card's own performances raise warnings about nothing, while real faults go to the log only (P1, P3, P4, P5, P10, P11, P12, P15, P17, P18, P19, P21, P23).
5. **The first steps have no answer,** where the least expert are: the first turn does nothing, a press on Load does nothing, a hanging note has no way out (P1, P3, P4, P5, P10, P11, P18, P22).
6. **The docs know, but not on the page that is open.** One who was given a box reads how to write a card; a live coder is not told how to keep the hour (P4, P5, P8, P9, P10, P14, P15, P16, P17, P20, P21, P23).

## Done

On 29 December 2026, by the numbers that [`scenarios.md`](scenarios.md#what-the-walks-found) and others use. The reasons that are not in the code are here.

| | What is so now | Where |
|---|---|---|
| **1** | One press loses no recording: Rec/Stop saves what is held, Mode asks, Save is first and says how much there is | [`record.lua`](../../src/lua/record.lua) |
| **2** | A long press of the volume knob is a panic, or of Back on a board with no volume knob. A locked panel obeys it too: so it is opened with the menu knob, if nothing is to stop | [`hwconfig/`](../../hwconfig/README.md) |
| **3** | The welcome uses up the menus' turns and presses only | [`menu/welcome.lua`](../../src/lua/menu/welcome.lua) |
| **4** | A bank that is not on the card is no problem if the voice is in the file; HDMI on a Pi 5 and a dropped route are; the address waits | `performance.lua`, `modmatrix.lua` |
| **5** | What a line says counts more than its menu's title, but for a TG's; the MIDI mark goes between them. *Use at start*. `menuwalk` looks at every item at 16 columns | [`display.lua`](../../src/lua/display.lua) `M.lines` |
| **6** | What the menus set for the box, and **the volume**, are as they were left. Of that and the settings file, the later counts | [`asleft.lua`](../../src/lua/asleft.lua), [`design.md`](../design.md#decisions-taken) |
| **7** | Overwrite, Use at start and Store ask, No first; First Light is in bank 127 as well. *Forget CCs* and *Learnt CCs* ask since 30 December | [`ui-graph.md`](../ui-graph.md#recommendations) |
| **8** | Split layers, `perf` after `perf_bank`, scripts' settings learnt, nothing learnt under another's name, a drone and loops left alone by a visitor | tests `menuundo`, `uiapi`, `players`, `examples` |
| **9** | The two folders, and the docs' lines. One left out on purpose: the README does not name the other synths yet (the user) | `docs/` |
| **10** | `perf` and `perf list` (apart, as 122 names are long to have read out), how a load and a save ended, "till power off" | [`console.lua`](../../src/lua/console.lua) |
| **later** | A game pad plays with no set-up (P11): X a chord, LB and RB the sound before and after, and the display says so. By the pad alone the first sound is one press after it is plugged in, the tenth sound 19 | [`gamepad.lua`](../../src/lua/gamepad.lua), [`design.md`](../design.md#decisions-taken) 17 |

On 30 December 2026, by the letters under which the user decided them:

| | What is so now | Where |
|---|---|---|
| **A** | A program change for a TG is said on the display and is a step of undo; those of 0.7 s are one. As it comes only the sound before is kept, 20 us and 1.3 KB on a Pi 4; the rest is the menus' tick. 16 channels at once on 32 TGs: a note waits 4 ms at the most (`notelag.lua`) | `menu/programs.lua` |
| **B** | *New* offers TG 1's voice name (`Perf000123` if that has none) | `performance.lua` `new_name` |
| **C** | A press on the performance that is loaded says "Loaded: play". It does not offer *Use at start* | [`menu.lua`](../../src/lua/menu.lua) |
| **D** | Performance is the first item. No second item "Sounds" | [`menu/layout.lua`](../../src/lua/menu/layout.lua) |
| **E** | The arpeggiator is on as it is loaded, and has a Channel (All as it comes). A performance that an earlier version saved with it off says nothing of it, so it is on there: the user's choice, in the changes | [`arpeggio.lua`](../../examples/scripts/arpeggio.lua) |
| **F** | A Stop stops it, whether the clock goes on after it (the beat is held then anyway) or not. A Start, a Continue or the next key has it play: who plays on alone is not to need a sequencer. The keys down are kept | the same |
| **G** | The set list's place is on the card. After a restart the first step loads the song that was on, as the start-up performance plays by then; not by itself, as *Use at start* says what a box starts with. To take the performance that plays from its menu: still not decided | [`setlist.lua`](../../examples/scripts/setlist.lua) |
| **H** | *Knob Pickup* is in the MIDI menu, and on in a new card's settings file, not by the default: a card that has a file stays as it is | [`stage-card.sh`](../../tools/stage-card.sh) |
| **I** | A program change for the performance that plays is left out if it differs from its file: compared then, a TG a step, so that nothing else costs more | `performance.lua` `edited` |
| **J** | Every list but the top one ends with a Back row on the LCD too, and a click on a value goes back, unless it does something there (a note limit waits for a key). It is no item: `menu.list().on_back` says that it is highlighted | [`menu.lua`](../../src/lua/menu.lua); [`ui-graph.md`](../ui-graph.md#recommendations) |
| **K** | The D-pad and a PC keyboard's arrows go up a list as it is read, and a value up: the actions `arrow_up` and `arrow_down`. `up` stays a knob's step on | [`actions.lua`](../../src/lua/actions.lua) |
| **L** | A script that fails late is said to have, on the display once and in `script status`. Not the last good one again: a loop of failures would have to end somewhere | [`scripts.lua`](../../src/lua/scripts.lua) |
| **M** | Beside a recording is the performance as it began, and as it is at Save if it is another. A save that a power cut ended is mended at the next start, as a background one is | [`recording.md`](../recording.md#the-files) |
| **N** | An example `startup.lua` takes Overwrite, *Use at start* and SD Card out of the menus; the console, FTP and MIDI do as before | [`classroom.lua`](../../examples/startup/classroom.lua) |

On 31 December 2026, after the second review (25 people, `notes-local/persona-review-2026-12-31/`), as the user decided:

| | What is so now | Where |
|---|---|---|
| **Undo and Panic** | in the main menu; a load from anywhere is a step of undo, of which the last eight are kept | `menu.lua` `perfs.watch_load` |
| **C, changed** | a press on the performance that plays asks to load it again if it was changed | `menu.lua` `H.performance` |
| **3, changed** | the welcome uses up the first turn or press alone | `M.WelcomeQuiet` |
| **Names** | the start-up performance has its own in its file; New still offers TG 1's voice's | `performance.lua` `M.Sections` |
| **A bank not there** | nothing is loaded, and it is said | `performance.lua` `not_there` |
| **MIDI learn** | by the USB device's name; off by itself; an encoder put right by hand; the menus' CCs 46 to 56 stay | [`learn.lua`](../../src/lua/learn.lua) |
| **The board** | its last settings, if its file has gone | `config.lua` `M.LastGoodBoard` |
| **Loops** | stop as a performance that has none is loaded, and are not saved with it; undo has them again (31 December) | [`looper.lua`](../../examples/scripts/looper.lua) |
| **The menus' names and units** | each item named for what it does, one word for On, units and per cent alike for all synths and effects, one form for what was done and what was not, before 1.7 makes them hard to change (31 December) | [`layout.lua`](../../src/lua/menu/layout.lua), `kinds.with_unit` |
| **The clock** | lost: on at its tempo, and said | [`tempo.lua`](../../src/lua/tempo.lua) |

And of what [Harry's second walk](scenarios.md#p24-harry-again-30-december-2026) asked, on the same day:

| | What is so now | Where |
|---|---|---|
| **Loops with a Device** | A loop goes to the TGs that heard the keys: each note keeps its input (`midi.input`'s `from`), and still comes from `looper`, so that nobody records it or takes it for the keyboard. One saved without inputs plays as before | [`looper.lua`](../../examples/scripts/looper.lua) |
| **A piece's number** | *Keep*, and `set script.NAME.KEY VALUE` on the console. Piece still goes to 999999 | [`chance.lua`](../../examples/scripts/chance.lua) |
| **Room to record** | A word at the start if it is under an hour; *Full at 6:29* on Rec/Stop till the next start. Not a time that counts down. Of an exFAT volume nothing is said, as counting what is free there takes long | [`record.lua`](../../src/lua/record.lua) |
| **Numbers** | On from the highest of any session, looked for in the background: no start waits for it | [`recnumber.lua`](../../src/lua/recnumber.lua) |
| **Inputs by names** | The USB product's in 14 characters, plain words for the rest; no mark at the one that played last. The files keep `umidi1` | [`inputnames.lua`](../../src/lua/inputnames.lua) |

## Worth doing

Decided by the user on 1 January 2027: the first four are in [the plan for 1.8](../plan-1.8.md#what-is-left-in-order), stages 21 and 22, the fifth is left for now. Each with the question that was open.

| What | Who | The question |
|---|---|---|
| **The editor makes a bank of 32,** and says that a TG's filter and an operator that is off are lost in it | P2, P14; read, and played on the page (29 December): it asks about a wave, and says nothing of those two | the list to fill: the library's? The words first |
| **Something to hear before having one.** The editor online has one performance, E.PIANO 1 on all eight TGs, and one bank: "tries several performances" cannot be done | P11, P6; played on the page | the card's performances in it as JSON: how many, and how much larger may the one file (1.2 MB) be? |
| **A performance sent from the editor keeps its name, and says where it was saved.** Sent, "Beat One" is "Default" when it is got back. Saved, the page says "as a new performance", not that it is number 123 of bank 1, which a program change needs. The box's display says nothing of either | P2, P8; played on the page | the name on the box is that of the file that Save writes over: a performance with a name and no file, what does Save do with it? The number can go into the answer to the last message |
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
| Carriers marked, operators' labels (P16) | the patch editor shows them |
| Kernels with more synths in the release (P6, P8, P12) | undecided for its own reasons ([`open.md`](../open.md#synth-cores)); this review only counts three who ask |
| The recorder writing as it plays, by default (P13) | most have mains power, and it fills the card. It is two items in the Record menu, and they stay as set (6) |
| A mode louder than a warning when a preset is too much for the Pi (P12) | the guard acts, and he likes to find out. That it took notes could be a Problem, when next in there |

## How far to trust it

- **How it was made:** by [`tests/personas/run.py`](../../tests/personas/README.md), for 24 people on 29 December 2026, at 11d2fb54: a reader of the source and a puppet at the simulated Pi, apart, then one that compared them. The raw
  reports are in `notes-local/persona-review-2026-12-29/`, not in git. They are claims. What is Done was read again in the source and played before it was mended, and what it changed of the walks of P1, P2, P6, P8, P13, P17 and P22 after, by hand on the simulated box. Of Worth doing, the cause was read again, not each detail.
- **Once each, with mild hands,** and no person. Harry's puppet was cut off before its diary; it was played again to the end on 30 December, at a newer version ([what it found](scenarios.md#p24-harry-again-30-december-2026)). What it says of discovery is an agent's idea of a person: P5's puppet found the volume in 44 s, a real David may not.
- **What the simulator could not play:** HDMI and the TV, a game pad and the patch editor (it has both since), a real MIDI clock or DAW, SysEx from a DX7, the boot modes (`readonly`, `iron`: its kernel leaves them out, which made two puppets think that they
  do not work), the look at the wiring, a Pi 5's or a Pi 4's speed, sound by ear. So P7, P11, P13.S1, P13.S3, P19.S1 and P20 rest on the source alone, or nearly.
- **The box's own faults that misled a puppet** were found, kept out of this list and mended: silence after a load (it listened too late), a note left on, "no message at the start" (it showed the last picture only).
- **The menus' graph** (`uigraph.sh -a`): 12.1 actions to an item on average, no trap, as before; the three places that wrote over unasked are gone. The rest of the list no graph can see.
