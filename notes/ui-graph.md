# The menus as a graph

> **Read it** before you change the menus' structure or what a control does in them, and when [`tools/uigraph`](../tools/uigraph/README.md) says something you
> do not follow. Who the menus are for is another matter: [`design/`](design/README.md).
> **State:** built, 28 December 2026. Five recommendations are done, the others for later.
> **In short:** the tool walks the real menus and measures the graph of their screens, after Thimbleby. One can get everywhere and back, but not
> back by turning and clicking alone; an item is 12 actions away, now that every list goes round; what writes over a file, or
> forgets learnt CCs, asks first. Try a change with `-c` before making it, and compare the reports.

**Parts:** [The model](#the-model), [The measures](#the-measures), [What it found](#what-it-found), [Recommendations](#recommendations),
[What it leaves out](#what-it-leaves-out), [Sources](#sources).

## The model

- **A state** is what the menus are doing: an item highlighted in a list, or an item's own screen open. On that screen it is another state when it asks
  something (and which answer is chosen) or waits for a key or a control. A message over a screen is a state too, as the next press only ends it.
- **A value is not in the state.** Volume at 100 and at 108 are one state: turning there is an arc back to it. So the graph is finite, and small enough to walk.
- **An arc** is one action in one state: a detent, a click, a double click, a long press, a detent with the knob pressed. The actions are those that
  `controls.encoders` and `controls.buttons` bind, as shipped: one knob. Each costs 1, a detent as much as a press.
- **It is walked, not written down.** [`walk.lua`](../tools/uigraph/walk.lua) runs every action in every state of the real Lua, over the stand-in for a Pi that
  the host test `menus` has, from a performance with unsaved edits and no two TGs alike. A new item is in the graph with no change to the tool.
- **It checks itself.** The same actions must lead to the same state each time, nothing but a message may go by itself, and at the end all must be as it was. If
  not, the menus have a state that the model does not see: the report is refused.

## The measures

| Measure | What it says | Whose |
|---|---|---|
| Strong connection | whether each state can be reached from each: no trap, nothing out of reach | Thimbleby and Gow |
| Bridges and hinges | what a user must know, or else some states are lost to them: an arc, or a state, on the only way there | theirs; see below |
| Without an action | the same for an action known nowhere: what can still be reached, and what can get back | ours |
| Distance, characteristic path length, diameter | the fewest actions from one state to another: from the start, on average, at the most. A lower bound: users do not know the shortest way | theirs |
| Undo cost, overrun cost | the fewest actions to be back where one was after one action too many; and after the same action once too often | theirs |
| The same everywhere | what each action does on each kind of screen. What it does on a few alone is an exception that nobody expects | after Gow, Thimbleby and Cairns' partial behaviours, with counts for their algebra |
| Reset dependency | what has a way back, but only one that throws away more than the wrong step did: in the menus, an arc back from which only Home leads (an action that goes to the start from most states); of what was changed, that only loading the performance again brings back, with all else that was not saved; or a restart | the user's |
| Rude | a walk that ends where nothing can be done (an action refused, a screen with nothing in it), which was so before it began: how long it is, and after how many of its steps it could have been told, which is the first item behind which all ends so | the user's, from *Press On*; see below |
| Railroad | states in a row in each of which one action alone leads on (farther from the start) and there is nothing else to do. And, less strictly, the part of the way to an item that is one action again and again | the user's |
| Excessive depth | whether the lists are deeper than their items need: the levels that as many items would take in lists of 12, and each list whose items would be nearer, on average, in their parent's place, the longer list counted | the user's |
| Taken back | of each action that changes the sound, a setting or the card: whether one action brings back exactly what was there, or only the menus' undo, or nothing | ours |

**Their words.** *Bridges*, in their paper, are the arcs of the minimum cut, and *hinges* the states whose loss disconnects the graph; their use is to find what
must be taught. The tool calls a bridge any arc without which some state cannot be reached from the start, and counts how many: a minimum cut of one arc names
only the first.

**The user's.** Reset dependency, rude, railroad and excessive depth are as the user gave them, on 28 December 2026. *Rude*, they say, is in Thimbleby's *Press On*: a situation in which a long walk in the graph ends in an invalid
state that could have been detected earlier. The book was not read here, so that is at second hand, and the way it is counted is ours. The other three were given with no source: do not say that they are his.

**How rude is found.** The menus are walked again as they are with a read-only card, with an empty one (the first performance alone, an empty bank, no MIDI device, nothing edited yet) and with one TG
(`walk.lua`'s `Conditions`), and compared with the usual walk: what changes something there and nothing here was refused, whatever the words. What changes here, but is not written to the card as there, is *not kept*.

## What it found

With 8 TGs, the DX7 alone and the knob as shipped (`tools/uigraph/uigraph.sh`), on 28 December 2026: as it was first walked, and since three of the
[recommendations](#recommendations) were done (lists that go round, undo on the knob, a read-only card that says so first):

| | Before | Now |
|---|---|---|
| States (if the TGs and operators count once) | 5,201 (578) | 5,217 (580) |
| Connected | all, both ways: no trap, no hinge on the way back | the same |
| Known: turning and clicking alone | all can be reached, almost none can get back | the same |
| From the start to an item's screen | 21.7 actions on average, 56 at the most (TG1, Edit Voice, OP1, Enable) | 12.0, and 27 (OP1, EG Rate 2) |
| Between any two states | 23.6 on average, 69 at the most | 16.6, and 37 |
| Undo cost of a move | 11.2; of a double click 38.3, of a long press 7.2 | 5.9; 19.3, 4.2 |
| Pairs of place and action that change something | 388. Taken back by one action: 322; nearly: 4; by undo alone: 52; by nothing: 10 | the same, but the knob has undo: back to the list, press and turn left; and since 29 December the three that wrote over a file ask first |
| Reset dependency | none in the menus. 35 of those pairs came back by the knob only as the performance was loaded again, 11 lost what was not saved | none |
| Railroad | none. 58% of the way to an item is one action again and again, 31 detents at the most | 48%, 16 at the most |
| Walks to a refusal, the card read-only | 5 places, up to 55 actions; 3 more did as asked and did not say that it was not kept | none |
| Depth | 5 lists at the most (6 with 32 TGs), where 4 would do | the same. Tone's list, with the TGs' menus in its place, would be 2% nearer: not worth it |

With 32 TGs, a Pi 4's: the same places, 12.5 actions away (22.2 before). With one, a Pi 1's: Home is TG1's menu, and a long press there is the only way to the main menu:
14% of the states (Performance, MIDI, Venue EQ, Problems) are lost to whoever does not know it.

**On 31 December 2026,** with Undo, Panic, Lock and Record in the menus, and Pitch EG, LFO and Learn as menus of their own: 13.5 actions to an item on average, 28 at the
most (OP1, EG Rate 4); 98% of the states get back to the start by turning and clicking alone; no trap.

**On 1 January 2027,** lua-1.8 so far: 5,371 states (647), no trap, 13.9 actions to an item on average (1.7: 13.5), 29 at the most, a wrong move 5.9 (5.8). Eleven items more: DX7 Exchange, Mute/Solo, Echoes Go On, USB Drive, Save as File.
With every synth in the kernel only the two *Synth* items come to it. With 32 TGs 14.4, with one 12.7.
**The other synths, walked for the first time** (`-s NAME -t 1`; one TG of the DX7's is 12.7): square 9.3, sid 13.1, sampler 13.3, retro 13.4, piano 13.5, epiano 13.6, pad 14.3, analog 15.8, drums 18.2. No trap in any. (The drums since stage 25, with sixteen of 28 items, each drum's in four pages: 22.3, and no trap. *Drum by Key*, which goes to the drum struck, is not in that: the walk has no keys.)
Edit Voice has 24 to 31 items in most of them, eight of which are the routes. Grain's menus are not walked: its message that a sound is loading never ends in the stand-in for a Pi. The report says of their *Venue EQ* that nothing takes it back: not so, it is the walk's own preparation.

**The dodgy places, worst first, as they are now:**

1. **What was learnt, forgotten unasked: done.** *Learnt CCs* and *Forget CCs* acted on the same click that opened them, with no undo, until 30 December 2026; they ask now, No first.
   (Overwrite, Use at start and Store did so with a file until 29 December.)
2. **Screens with nothing in them: rude.** Note Limits, *Filter Pos* could only be 0 until Filter was set (since 31 December it is *Which Nth*, and there only when it does something). Library, Find, *Found* is "None" until one has looked. With no MIDI device plugged in,
   a TG's *Device*, *Thru In* and *Thru Out* turn and do nothing; *Learn CC* says "Edit one first", after 7. Load, Delete and Bank go to an empty bank and then say that there is no performance 1 in it; Delete asks about the first performance, and then
   refuses. With one TG nothing is rude: what needs more is not in the menus, which is the way to do it.
3. **Unlocking a read-only card is a restart** (SD Card, *Unlock*): what one wanted to save is lost by it, and it does not say so. Reset dependency.
4. **No way back was found by turning and clicking:** a long press or a double click, or nothing. Since 30 December 2026 there is one, from 98% of the states: [Recommendations](#recommendations).
5. **A double click by mistake** costs 19 actions on average. The menus do not remember where one was.
6. **A click does something else in a few places.** On 99% of the values it did nothing (since 30 December it goes back to the list); on Learn Mode it flips the switch, on Low, High and Split it waits for a key. In lists it
   opens; in Save and Take TGs four items act at once. On Load, it does nothing unless `performance.select_to_load` is set.
7. **Press and turn** is undo and redo in a list, the next TG's or operator's same item on half the values, and on Load and Delete another bank, whose first performance loads at once, even
   while one only looks for what to delete.
8. **Small:** EQ Mid2 freq and Dattorro's In diffusion 2 start between two steps, so a detent there and back does not end where it began. Low, High and Split go on waiting for a key after
   their screen is left, which shows when one comes back.

**Not dodgy: the depth.** The menus are a level or two deeper than 12 to a list would need, but it is the lists' length that costs: each level is one click, and lifting it into the one above makes
that one longer for all that comes after.

## Recommendations

**Done,** on 28 December 2026, as the user decided:

- **Every list goes round.** `wrap = false` in a list of [`layout.lua`](../src/lua/menu/layout.lua)'s, or a script's, stops it at its ends. Values with a range stop as ever. Of what is chosen from: performances, their banks and a TG's voices went
  round already; a library file's voices stop, as each is loaded as it is come to and the end says that one has heard them all; Store's places stop, as the next click writes there; the CCs learnt and Problems stop, as lists to be read. The price: whoever does not look can no longer turn
  to a list's end and know where they are.
- **Undo on the knob:** press and turn in a list, which did nothing. It is what the menus do with that event, not another default of `press_turn`: one who bound that to something else keeps it. The list stays, and the display says what was undone, so that several detents undo several
  steps (`menu.undo` goes to the item, where the next detent would be the next TG's). A PC keyboard's Alt or Shift with an arrow does not: it has Ctrl+Z.
- **A read-only card says so first:** an item with `writes = true` is marked in its list and does not open; one with `kept = true` opens, and says "Till power off". In `iron`, whose card is in RAM, a save opens and says the same.
- **What writes over a file asks,** No first, as Delete did (29 December 2026): Overwrite, Use at start, Store where there is a voice, and the recorder's Mode when it would let a recording go. The engine asks, for any item
  (`ask` in [`menu.lua`](../src/lua/menu.lua), "What an item is"; a script's `value_item` too). A value that asks is no step to undo. By the graph: 20 states more, nothing farther away.

- **A way back that is seen** (30 December 2026): a Back row ends every list but the top one, as on the HDMI screen, and a click on a value goes back. Walked that day with 8 TGs: 5,462 states (631); by turning and clicking alone 98% get
  back to the start; the undo cost of a move is 6.0, an item is 13.6 actions away. The last two also hold what else was added since 28 December, so they are not the row's price alone. The tool does not count the row as an item.

**To do later:** what each would change, as tried with `-c` before those three:

| Change | Items' mean distance | Undo cost | Can get back by turning and clicking |
|---|---|---|---|
| as it was | 21.7 | 11.2 | 0% |
| a Back row in each list, and a click on a value goes back | 21.7 | 10.3 | 95% |
| the pitch EG and the LFO as menus of their own in Edit Voice | 21.1 | 11.0 | 0% |

1. **Forget CCs and Learnt CCs ask too:** done, 30 December 2026.
2. **What cannot be, not in the menus:** done, 1 January 2027, by the items' `when`: *Which Nth*, *Found*, *USB Drive*, *Save as File*; Delete passes over the first performance. Two things are not as recommended. A bank with no performance is still come to, as *Save, New* there is the one way
   to fill a new folder from the box; it says `Empty: Save, New`. And *Learn CC*, *DX7 Exchange*, a synth's *File* and *Last Take* stay: each says what it waits for, and who looks for them there would find nothing.
3. **A save before the restart that unlocks the card:** done, 1 January 2027: on a USB drive, else a question. The memory that a restart leaves is one page, and the black box fills it.
4. **Edit Voice near the top of a TG's menu, and the routes in one of their own** ([for lua-1.8](plan-1.8.md#what-is-left-in-order), stage 26): it is the 24th of 29 items, and 7 in 10 of all items are behind it. Right after Voice, Bank, Library and Synth, as tried with `-c`:

   | Actions to an item | as it is | Edit Voice moved | and the routes in a menu of their own |
   |---|---|---|---|
   | the DX7, 8 TGs | 13.9, 29 at the most | 12.8, 24 | |
   | retro | 13.4 | 11.7 | 11.4 |
   | epiano | 13.6 | | 11.6 |
   | analog | 15.8 | 13.7 | 13.0 |
   | drums | 18.2 | 15.5 | |

   The price: Volume, Pan, the sends, Cutoff and what follows are one detent farther, Channel one nearer. The eight routes as one row, *Routes*, save little by themselves (0.2 to 0.7), and make the list 7 rows shorter to read.
5. **Home that remembers:** a second double click back to where one was would make the dearest mistake cost 1.
6. **Edit Voice in groups** saves little by itself. It is worth it for reading.

**For the introspection** (nothing was added to the menus for it):

- What an item asks or waits for is known only by its text ("Delete?", "Play a key"). If the record that its `get` fills said so (`r.asks`), the tool, the HDMI screen and the simulated users
  could know it without reading English.
- The menus could give their state in one call (`menu.state()`), and take one back. The walk now comes to each state from Home, by every action on the way; and Home could go back to where one was.

## What it leaves out

- **People.** No intention, task, frequency or skill: every state counts the same, so OP6's last item weighs as much as Volume. The personas and their walks
  ([`scenarios.md`](design/scenarios.md)) have that. It says where to look, not what is wrong: a place far away may rightly be so.
- **Time and hands.** A detent costs as much as a long press, though thirty are one twist. Two quick clicks are a double click, so "one click too many" is a click after the 0.4 s.
- **What is read.** Whether a name is understood, or a line fits; that two screens look alike.
- **Other ways in:** the PC keyboard and the HDMI screen (its Back row, its search), MIDI buttons, a game pad, scripts' own items, `goto:`, the hold that restarts the Pi.
- **Other contents:** the effects' menus with their types as they come, two banks, one CC learnt, three library files, no problem to show. A
  menu that depends on a value is walked as the value was.
- **Messages in passing** (undo's, a read-only card's), which the next press does not end: they are no states, but what they say on a way counts as told.
- **Refusals that it cannot come to.** No USB drive: recording is not in the menus, but on buttons, so no walk of the knob ends there. No free place: a full performance bank gives way to the next, and all full is
  128 banks of 128; a voice is stored over another. A card that is full or fails, a font or a script that has no memory, a synth that does not fit a TG, `iron`'s card in RAM and its Sync: not walked. The log that Problems saves is refused on a
  read-only card, and the tool does not count it, as it leaves the log out of what changes.
- **What a walk is really.** Its steps are the fewest. A name typed for New is many detents that are not in it, so its refusal is ruder than its number.
- **Several synths at once.** Each is walked alone, or the first on every TG (`-s`); not TGs that play different ones, nor grain.
- **Whether it holds for people.** The authors themselves say that these measures want testing on users; nothing here was.

## Sources

Read, from [the author's site](https://harold.thimbleby.net/cv/publications.html) and [York's](https://www-users.york.ac.uk/~pc530/pubs/), on 28 December 2026:

- H. Thimbleby and J. Gow, *Applying graph theory to interaction design*, EIS/DSV-IS 2007, LNCS 4940 (2008): the whole. The definitions above, on a syringe pump of 54 states; that comparing two designs is a very important use.
- H. Thimbleby and P. Oladimeji, *Social network analysis and interactive device design analysis*, EICS 2009: in part. That the graph can be got from the program by running it, with an abstract state in place
  of each number, which is what `walk.lua` does. Its centrality measures were not taken: they rank the states by importance, which adds nothing here to the bridges.
- J. Gow, H. Thimbleby and P. Cairns, *Misleading behaviour in interactive systems* (HCI 2004) and *Automatic critiques of interface modes* (DSV-IS 2005): in part. An action that does the same nearly everywhere
  teaches a rule that is false in the rest; their own example is Up and Down in a menu that stops at its ends.
- H. Thimbleby, *User interface design with matrix algebra*, ACM TOCHI 11(2), 2004: in part. An action with no inverse is one whose mistakes cannot be taken back in one way.
- H. Thimbleby, *Permissive user interfaces*, IJHCS 54, 2001: in part. Several ways to do a thing are easier than one.

**Not read:** *Press On* (MIT Press, 2007), the book that has most of this: only what the papers say of it, and what the user says of *rude*. The word is not in the text of the 49 of his papers and lectures that could be
searched.
