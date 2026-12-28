# The menus as a graph

> **Read it** before you change the menus' structure or what a control does in them, and when [`tools/uigraph`](../tools/uigraph/README.md) says something you
> do not follow. Who the menus are for is another matter: [`design/`](design/README.md).
> **State:** built, 28 December 2026. The recommendations wait for the user.
> **In short:** the tool walks the real menus and measures the graph of their screens, after Thimbleby. One can get everywhere and back. But not
> back by turning and clicking alone; a long list's last item is some 30 detents away; nothing on the knob is an undo; five commands write over or
> forget what was saved, unasked; and a read-only card is told only where a walk ends, or not at all. Try a change with `-c` before making it, and compare the reports.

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

With 8 TGs, the DX7 alone and the knob as shipped, on 28 December 2026 (`tools/uigraph/uigraph.sh`):

| | |
|---|---|
| States | 5,201; 578 if the TGs and operators count once |
| Connected | all, both ways: no trap, and no hinge on the way back (long press and double click are two ways) |
| Known: turning and clicking alone | 100% can be reached, and almost none can get back |
| From the start to an item's screen | 21.7 actions on average, 56 at the most (TG1, Edit Voice, OP1, Enable) |
| Between any two states | 23.6 on average, 69 at the most |
| Undo cost | 11.2: 1 for a detent or a click, 7.2 for a long press, 38.3 for a double click |
| Actions that change something | 388 pairs of place and action. Taken back by one action: 322; nearly: 4; by undo alone: 52; by nothing: 10 |
| Reset dependency | none in the menus. 35 of those pairs come back by the knob only as the performance is loaded again; 11 more lose only what was not saved |
| Railroad | none. But 58% of the way to an item is one action again and again, 31 detents at the most |
| Depth | 5 lists at the most (6 with 32 TGs), where 4 would do. No level is worth taking out but perhaps Tone (1.9% nearer) |

With 32 TGs, a Pi 4's: the same places, 22.2 actions away. With one, a Pi 1's: Home is TG1's menu, and a long press there is the only way to the main menu:
14% of the states (Performance, MIDI, Venue EQ, Problems) are lost to whoever does not know it.

**The dodgy places, worst first:**

1. **Work written over unasked.** One click, and nothing brings it back: Performance, Save, *Overwrite*; *Save as default*; TG, Edit Voice, *Store* (a voice of a
   bank); MIDI, *Learnt CCs* (forgets the one shown) and *Forget CCs* (all). Delete asks; these do not. Overwrite is the first item of Save, and
   Store, Learnt CCs and Forget CCs act on the same click that opened them: click, wait, click again, and it is done.
2. **Undo is not on the knob.** 52 changes come back only by the menus' undo, which a PC keyboard has (Ctrl+Z), or a button that is given it. The knob's user cannot
   take back: a step of Performance, *Load* or *Bank* (it loads at once, and unsaved edits are gone), of a TG's *Voice* or *Bank* (its edited voice is gone), of the library, anything in
   *All TGs* (each TG's own value is gone), *Unison*, *Randomize* and *Take TGs*. For All TGs, Unison, Randomize, the library and an operator's Freq System there is one other way, loading the performance
   again: **reset dependency**, as all else that is not saved goes with it.
3. **A read-only card is told at the end of the walk, or not at all: rude.** Save (each of its four items, after 7 to 10 actions, and for *New* a name typed as well), Delete (10, after its question is
   answered), Library's Keep (8), and Edit Voice's Store and Keep (54, 55) say so only once all is done. The one sign before is an item more in the main menu, SD Card, though it was known at power on. Forget CCs, Learnt CCs and the 14 values of Venue EQ
   are worse: they do as asked, "Done", and it is all as before at the next start (of the CCs, Problems has a line). And the one way to a card that can be written, SD Card, *Unlock*, is a restart: what one wanted to save is lost by it.
4. **Screens with nothing in them: rude, too.** Note Limits, *Filter Pos* (29 actions) can only be 0 until Filter, the item before it, is set, and does not say so. Library, Find, *Found* is "None" until one has looked. With no MIDI device plugged in,
   a TG's *Device* (22), *Thru In* and *Thru Out* turn and do nothing; *Learn CC* says "Edit one first", after 7. Load, Delete and Bank go to an empty bank and then say that there is no performance 1 in it. With one TG nothing is rude: what needs more is not in the menus,
   which is the way to do it.
5. **Long lists that stop.** Edit Voice and an operator have 32 items, a TG's menu 26, All TGs 16, the EQs 14. Only the main menu goes round. Name, Store, Keep
   and Randomize are the last of Edit Voice.
6. **A double click by mistake** costs 38 actions on average. The menus do not remember where one was.
7. **A click does something else in a few places.** On 99% of the values it does nothing; on Learn Mode it flips the switch, on Low, High and Split it waits for a key. In lists it
   opens; in Save and Take TGs four items act at once. On Load, it does nothing unless `performance.select_to_load` is set.
8. **Press and turn** does nothing in every list, the next TG's or operator's same item on half the values, and on Load and Delete another bank, whose first performance loads at once, even
   while one only looks for what to delete: the same gesture is a look elsewhere in one place and a loss in another.
9. **Small:** EQ Mid2 freq and Dattorro's In diffusion 2 start between two steps, so a detent there and back does not end where it began. Low, High and Split go on waiting for a key after
   their screen is left, which shows when one comes back.

**Not dodgy: the depth.** The menus are a level or two deeper than 12 to a list would need, but it is the lists' length that costs: each level is one click, and lifting it into the one above makes
that one longer for all that comes after. Only Tone, and with more than 8 TGs its groups, would pay: 2%, against 40% for lists that go round.

## Recommendations

Not done: for the user to decide. Four were tried with `-c`:

| Change | Items' mean distance | Farthest | Undo cost | Only undo takes back | Can get back by turning and clicking |
|---|---|---|---|---|---|
| as it is | 21.7 | 56 | 11.2 | 52 | 0% |
| every list goes round (the EQ in Effects and the like left as they are) | 13.0 | 27 | 6.3 | 52 | 0% |
| an undo on a button (`{ pin = 5, click = "undo" }`) | 21.7 | 56 | 7.7 | 0 | 0% |
| a Back row in each list, and a click on a value goes back | 21.7 | 56 | 10.3 | 52 | 95% |
| the pitch EG and the LFO as menus of their own in Edit Voice | 21.1 | 56 | 11.0 | 52 | 0% |

1. **Lists that go round** (`wrap = true` in [`layout.lua`](../src/lua/menu/layout.lua)): most for least. The price: whoever does not look can no
   longer turn to a list's end and know where they are.
2. **Ask before writing over:** Overwrite, Save as default, Store, Forget CCs, as Delete does (No first). Or make Overwrite not the first item of Save.
3. **Undo within reach of the knob.** Press and turn is free in every list: left could be undo, right redo. Or an item Undo in the main menu. At the least, the examples of a second button in
   [`configuring.md`](../docs/configuring.md) could be an undo.
4. **A way back that is seen.** The HDMI screen's lists end with a Back row, the LCD's do not; a click on a value could go back, as it does nothing now. [`personas.md`](design/personas.md) asks
   it for P18, who cannot time a long press.
5. **Edit Voice in groups** saves little by itself. It is worth it for reading, or if lists are not to go round.
6. **What cannot be, said before the walk.** With a read-only card: Save, Delete, Store and Keep not in the menus, or marked "read-only" in their list
   ([`layout.lua`](../src/lua/menu/layout.lua) has `locked = true` for an item that is there only then: its opposite would do); and Venue EQ, Learnt CCs and Forget CCs saying "until the power goes". Filter Pos and Found only when there is something in them, as an effect's items have
   `when`. Banks with no performance passed over. Delete not asking about the first performance, which it then refuses.
7. **A save before the restart that unlocks the card:** Unlock could keep the performance over it (a USB drive, or the memory that a restart leaves), or say first that it is lost.
8. **Home that remembers:** a second double click back to where one was would make the dearest mistake cost 1.

**For the introspection** (nothing was added to the menus for it):

- What an item asks or waits for is known only by its text ("Delete?", "Play a key"). If the record that its `get` fills said so (`r.asks`), the tool, the HDMI screen and the simulated users
  could know it without reading English.
- An item could say that it writes over something (`loses = true`). One place in the menus would then ask, for all, and a host test would find the item that forgot.
- The menus could give their state in one call (`menu.state()`), and take one back. The walk now comes to each state from Home, by every action on the way; and Home could go back to where one was.

## What it leaves out

- **People.** No intention, task, frequency or skill: every state counts the same, so OP6's last item weighs as much as Volume. The personas and their walks
  ([`scenarios.md`](design/scenarios.md)) have that. It says where to look, not what is wrong: a place far away may rightly be so.
- **Time and hands.** A detent costs as much as a long press, though thirty are one twist. Two quick clicks are a double click, so "one click too many" is a click after the 0.4 s.
- **What is read.** Whether a name is understood, or a line fits; that two screens look alike.
- **Other ways in:** the PC keyboard and the HDMI screen (its Back row, its search), MIDI buttons, a game pad, scripts' own items, `goto:`, the hold that restarts the Pi.
- **Other contents:** the effects' menus with their types as they come, two banks, one CC learnt, three library files, no problem to show. A
  menu that depends on a value is walked as the value was.
- **Refusals that it cannot come to.** No USB drive: recording is not in the menus, but on buttons, so no walk of the knob ends there. No free place: a full performance bank gives way to the next, and all full is
  128 banks of 128; a voice is stored over another. A card that is full or fails, a font or a script that has no memory, a synth that does not fit a TG, `iron`'s card in RAM and its Sync: not walked. The log that Problems saves is refused on a
  read-only card, and the tool does not count it, as it leaves the log out of what changes.
- **What a walk is really.** Its steps are the fewest. A name typed for New is many detents that are not in it, so its refusal is ruder than its number.
- **Other synth cores.** Only the DX7's menus are walked.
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
