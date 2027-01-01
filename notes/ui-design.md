# How the box speaks: the rules of the user interface

> **Read it** before you add or change a menu item, a message, a question or a control's use. How a menu is written in Lua is in [`menu/layout.lua`](../src/lua/menu/layout.lua) and the header of
> [`menu.lua`](../src/lua/menu.lua); how far apart things are, in [`ui-graph.md`](ui-graph.md); for whom, in [`design/`](design/README.md).
> **State:** a guide, in force since lua-1.7, whose menus follow it. From two persona reviews and one of every menu (December 2026).
> **In short:** name an item for what it does, in 16 columns, by a word that is used already. A turn changes, a press goes back; what would be lost has a question that starts at No, or an undo. Line 1 says whose value it is.
> Say `Saved`, or `Not saved` and why. Names are promises: `goto:` and hands know them.

**Parts:** [whom it is for](#whom-it-is-for), [the controls](#the-controls), [names](#names), [values and units](#values-and-units), [several synths](#several-synths), [line 1](#line-1), [messages](#messages), [questions and undo](#questions-and-undo),
[patterns](#the-patterns), [what is always reachable](#always-within-reach), [the other views](#the-other-views), [scripts](#scripts), [before you commit](#before-you-commit), [decided against](#decided-against)

## Whom it is for

Somebody on a dark stage with one hand free, a small display of 16 columns and two lines, and one knob. Who has a TV, a tablet or the patch editor gets more, never something else. So:

- **It must be right for one knob and 16 x 2 first.** If an idea needs more, it belongs in the settings file, a script or the editor.
- **The player's sound comes before the menu.** Nothing in the menus may stop or change what sounds, unless that is what was asked for.
- **What cannot be found is not there.** Undo and the panic were on the knob for weeks, and reviewers droned on with a hanging note: both are items in the main menu now.

## The controls

The same movement does the same thing everywhere:

| Movement | In a list | On a value |
|---|---|---|
| turn | the next item; the list goes round | the next value, heard at once |
| press | opens it, or does it if it is a command | back to the list; the value stays |
| long press, double click | back; home (the settings can change which) | the same |
| press and turn | undo, redo | from one TG or operator to the next, where there are several alike |

- **A press never changes a value,** a switch's neither. Those who turned a switch on and pressed "to be done" had it off again.
- **Each list but the top one ends with a Back row,** so that turning and pressing alone get everywhere and home.
- **A fast turn takes no larger steps.** That was asked for and refused: one movement, one meaning.
- **A first turn is not lost.** The welcome uses up one turn or press, not a burst of them. The volume, a mute and the panic act through it.

## Names

- **Say what it does to the sound, not what the code calls it.** *Every Nth*, not *Filter*, for what plays each third note; *Output Delay*, not *Delay*, beside an echo of that name.
- **One word for one thing, everywhere.** A TG's menu, All TGs, the effects, the other synths and the docs say *Reverb Send*. A switch is *On*, and is first in its menu. (The one exception is an operator's, last, as on a DX7.)
- **Two things never share a word.** Look for the name in a search of all menus before you take it.
- **Each word of an item with a capital, of a value only the first:** *Vel Low*, `Tri saw`. (*Use at start* is a sentence, and the exception.) No hyphen for a space, no full stop but in *Mod. Wheel*, abbreviations in capitals (*EQ*, *LFO*, *SVF*, *PEG Rate 1*).
- **The DX7's own words stay for the DX7's own things** (*Algorithm*, *Output Level*, *EG Rate*), as its players know them.
- **Files are not names.** Show *Standard*, not `hdmilayout`; a USB keyboard's product name, not `umidi1`. The file keeps its own spelling.
- **At most 12 characters beside a TG, 10 in a menu of numbered parts** (`Osc 1`, `Drum 8`), 14 elsewhere: line 1 has the rest.
- **An old name is kept as `was =`,** so that `goto:` and `menu.go` still find it. A script's `menu.add(list, item, "Old name")` does not, so a name is changed before a release, not after it.

## Values and units

- **A number has its unit,** with a space: `12 ms`, `-3 semitones`, `1 cent`, `8 Oct`. A per cent has none: `50%`. [`kinds.with_unit`](../src/lua/kinds.lua) writes them; do not write your own.
- **An amount from 0 to 1 is shown in per cent,** and typed so. The file keeps its 0 to 1. A MIDI-like amount (a send, a volume) is 0 to 127 or 0 to 99, as MIDI or the DX7 has it.
- **A place or a volume has its number and a picture:** `100 ########..`, `L16 ..#:....`. A bar alone cannot be set alike on two TGs.
- **A choice is a word with a capital:** *Auto*, *Off*, *Plate*. *On* and *Off*, never *Yes*, *1* or *Enabled*.
- **A value that means none or all is a word:** `Off` for a level of -48 dB, `Open` for a filter at its top, `None` for a group (`least`, `most` in a [synth's description](../src/cores/api.md)).
- **A place is shown as a place, a distance with its sign:** a cutoff is `147 Hz`, a drum's key `C3`, a pan `L25`; a transposition `+7 semitones`, a level above its usual one `+6 dB`.
- **A step is what one can just hear or wants to count,** some 50 to 130 for the whole range. Offer no step that does nothing: the DX7's algorithms end at 32 unless a script has more.
- **A bank or a program** is its number on line 1 and its name on line 2, from 1.

## Several synths

What two synths have has one name, unit, range and order in both, and the host's rows ([`notemod.lua`](../src/lua/notemod.lua)) where they do. Who knows one filter knows the next. What they all share is listed in [`api.md`](../src/cores/api.md).

## Line 1

Line 1 says what is changed and whose it is; line 2 is the value.

```
Cutoff       TG2      Volume     M:TG2      Overwrite?
99 ########..         100 ########..        No
```

- **The TG and the number of a part are never cut,** whatever the part is called: an operator, an oscillator, a drum, an envelope. A player changed the wrong TG because its number was under a mark. If there is no room, the part has its short name (`TG3 D8`: `short` in the synth's description), then
  the item's name is cut; only beside a numbered part does the TG give way first. A new synth's menus are looked at on 16 columns with a mute on.
- **A state stands beside it as one letter:** `M:` a TG not heard, `S:` soloed, `X:` the output muted, `L:` learning. One letter for one state. Only where there is no TG is it a word, and never in the place of the item's own name.
- **An item that acts on something names it before the press:** *Undo* what it would take back, *Use at start* `Now: First Light`, *Overwrite* the file.
- **A question has the line to itself.**

## Messages

- **What was done is one word: the item's, in the past:** `Saved`, `Deleted`, `Undone`, with what: `Saved 001:123`. Not *Completed*, *OK* or *Done*.
- **What was not done is `Not` and that word,** and why: `Not saved`, `Card full`. Never *Error*, and never silence: a press that can do nothing says so.
- **What can go on for a while says so,** and what not to do: `Saving`, then `Saved`. Do not say *Saved* before it is on the card. How far something is that goes on by itself is passive (`menu.progress`): it takes no turn, and waits until nobody is at the knob.
- **What to do is `Press: X`,** with X in one or two words: `Press: keep`. There is no *Select* on any knob.
- **1.5 seconds,** over the menus, which go on underneath. A state (muted, locked, learning) stays while it lasts.
- **The display has the short form, the log the sentence.** `return nil, why` gives a sentence for a person ([`coding.md`](coding.md)); if that is over 15 characters, [`shortly.lua`](../src/lua/shortly.lua) has the words for the display: put a new reason there. The log says which ones are still cut.
- **What came from elsewhere is said as well:** a program change names what it loaded, a lost clock is told, and a sound that could not be loaded (`Not loaded`, `Cello C2`) or a drive taken out. The player did not do it, and needs it most.
- **Problems is for what the owner can mend,** in words that say how. What concerns nobody is a line of the log.

## Questions and undo

- **What cannot be had back asks first; what can be, does not.** Writing over a file, deleting, throwing away a recording or edits: a question. A value, a program, a load of a performance: a step of undo.
- **It begins at No,** is one word or two with a question mark, and has the object: `Overwrite?`, `Reload it?`, `Lose 9:40?`. An item has `ask` for this; do not write one of your own.
- **It is asked only if something would be lost.** A press on the performance that plays asks if it was changed, not otherwise. Questions that are always asked are always answered yes.
- **The answer is about what plays then.** If the sound has changed since the question, say `Not done`.
- **A turn of the same knob is one step** of undo (`menu.UndoRun`). Change values through `menu.put` or an item's target, and undo comes by itself. Undo does not reach the card.

## The patterns

| You want | Use |
|---|---|
| a value that has a target | `{ "Cutoff", "cutoff" }` in [`layout.lua`](../src/lua/menu/layout.lua): undo, learning a CC, OSC and the HDMI view come with it |
| a value of a script's or a module's own | `menu.value_item`, or `menu.setting_item` for a setting: then it can be learnt too |
| something to do | `menu.command_item`, with `ask` if it loses something, and `text` for what a press does |
| a list whose items come and go | a menu with `fill` |
| an item with no use now | `when`: it is left out. One that is refused for a while (a locked card) stays, and says why |
| some items that belong together | a submenu, from about five on; what is used while playing stays above it |

- **The order:** what is used most, first; what the sound goes through, in that order; the dangerous last. The same order in All TGs as in a TG's menu: hands learn it.
- **What is used while playing is not more than two lists deep.** Look at the figures of [`tools/uigraph`](../tools/uigraph/README.md) before and after.
- **A new row costs everybody a turn.** The main menu got two in December 2026, for Undo and Panic, which many had missed. That is the measure.
- **What is kept says so:** a setting of the box by itself (`kept`), a sound by Save. One must never wonder whether it is there tomorrow.

## Always within reach

From anywhere, whatever the menus show: the volume, the mute, the panic (a long press of the volume knob, Ctrl+C on a PC keyboard, an item), and undo. 
A locked panel locks all of its knobs, buttons and menus but the panic, and MIDI plays on; a touch says how to unlock it (`Hold any knob 2s`).
A new board or a new kind of control has a way to each of them, or says in its docs that it has not.

## The other views

The HDMI screen, the patch editor and the live page show the same items, names and units, from the same data. They may show more at once, search and take typed values. They must not have a word of their own for the same thing. What is only on line 1 of the display (`detail`) needs its place there too.

## Scripts

An example script is copied by those who write their first, so it is held to all of this: its menu under its proper name (*Auto Chord*), `Press: X`, a question before it clears what was played, `Saved` and `Not saved`, and its values as settings, so that they are kept
and can be learnt. What it changes, it puts back as it goes.

## Before you commit

1. Say it aloud to somebody who does not know the code: item, value, message. Is it clear which TG, and what a press does?
2. `lualint` finds messages that 16 columns cut; it does not see text that is put together as it runs. Look at the longest on the simulated Pi.
3. Host tests `menus`, `quickstart`, `uigraph`; in-kernel `menuwalk`, `menuvalue`, `menuview`, `menuundo`.
4. **A name is in many places:** the expected files of the tests, also those that only QEMU runs ([`tests/expected/`](../tests/expected/), [`tests/cmd/`](../tests/cmd/)),
   [`gen-menu-tests.py`](../tests/gen-menu-tests.py), [`docs/`](../docs/), the patch editor's schema. Look for the old one in all of them. QEMU's are not in `medium`: three were found only by lua-1.7's `full`.
5. An old name goes on as `was`, and [`docs/changes.md`](../docs/changes.md) has it.

## Decided against

A Help item, a menu that makes modulation routes, larger steps for a fast turn, favourites and tags for whole sounds: each with its reason in [`design/priorities.md`](design/priorities.md#not-to-be-done). And: features are not taken out to make a menu shorter.
