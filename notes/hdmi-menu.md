# The menu on the HDMI screen: widget behaviour (a design, stage 8)

Status: a proposal, 2026-12-19, written while stage 7 waits for a cable. Nothing here
is built yet. The screen's layout is the user's to give (notes/hdmi.md §5, stage 8);
this is how the widgets behave, how keys reach them, undo, and how the LCD stays in
step. Questions for the user are marked **Q**.

## 1. One engine, two views

The LCD menu (`menu.lua`) stays the only engine: its state (`s.stack`, `s.current`,
`s.selection`, the parameter being edited) is the one truth, and every input, from any
source, goes through it. The HDMI menu is a second view of that state, never a second
menu with state of its own.

- **Input:** the encoders, buttons, MIDI buttons and the PC keyboard all end in
  `menu.event(...)` (the actions `up`, `down`, `select`, `back`, ...), as now. A few
  widget gestures have no event today (a value typed, Home or End, the default, a step
  of 10): they become one new engine call, `menu.set_value(v)`, which sets the value
  being edited through the item's own setter (`edit()`'s `set`), then redraws the
  LCD as a turn would.
- **Output:** `menu.lua`'s `screen()` is the one place the LCD is written. It runs a
  new hook, `menu.shown`, after each write. The HDMI view redraws from the engine's state
  on that hook. So whatever changes the LCD (an encoder, a MIDI CC moving the
  value shown, a performance load, a script's `menu.go`) redraws the HDMI menu in the
  same main-loop pass, and the HDMI keys redraw the LCD the same way.
- **Same structure:** the HDMI view shows the path from Home (`menu.path()`: the
  breadcrumb), the current list with its highlight (`menu.current()`), and, on the
  big screen, each item's current value beside its name. Where the LCD shows one item,
  the HDMI shows the whole list around it; the order, names, items passed over
  (unused TGs) and wrapping are the engine's.

**Values in lists.** The LCD only knows an item's value while it is open. For the
HDMI list, each item that edits a value gets a `value()` reader, built in `build()`
for the kinds that have a parameter table (TG, voice, operator, setting and effect
items: most of them). Script items made with `menu.value_item` get one too.
Custom handlers without one (the performance browser, delete, store, text entry)
show their name and a `►` if they open something.

## 2. The widget: one for every value

After the patch editor's slider (`patch_editor/site/js/ui/slider.js`), drawn in cells.
Each value item is described by its parameter table: `{ min, max, step, format }`,
plus `choices` and `default` where the data has them (the TG schema's defaults,
voices.lua's field ranges, the effects' tables).

| Kind | Looks like (one row: label, then the widget, then the value) | Chosen by |
|---|---|---|
| Range, 64 or more steps | `Cutoff    ████████▌░░░░░░░░   99` (half cells) | not a choice, steps ≥ 64 |
| Range, fewer steps | the same, with a detent mark `·` per step where they fit | steps < 64 |
| Signed range | the bar grows from the 0 mark: `Detune  ░░░░░┃██░░░  +2` | min < 0 < max |
| Choice, fits | the names in a row, the chosen one reversed: `Mode  Poly [Mono]` | ≤ 8 choices, ≤ 24 letters |
| Choice, long | the name, opened as a list (Enter) | otherwise |
| Switch | `[■ On ]` / `[  Off]`, filled when on | 2 choices, or a bool |
| Text | the name with a cursor, `Name  BRASS 1   _` | the text entry (menu/text.lua) |

Shared marks:

- **Changed from its default:** the label in another colour, as the editor's
  `.changed` does. This is cheap to show and tells you at a glance what a voice or
  TG has touched.
- **Focus:** the highlighted list item is reversed. While its value is being edited
  (the LCD's parameter screen), the widget itself is framed or brightened.
- **The value text** is the item's own format (`F.volume`, `F.pan`, note names,
  dB, ms), the LCD's text, so the two screens always agree.

## 3. Keys

Arrows and the other editing keys act on the widget with the focus; every other key
stays the PC keyboard's notes (`pckeyboard.lua`'s keyjamming), except while a text
field has the focus.

In a **list** (the LCD's menu screens):

| Key | Does | Event (LCD in step) |
|---|---|---|
| ↑ ↓ | move the highlight | `down` / `up` (the encoder's turn) |
| → or Enter | open it (a submenu, or edit its value) | `select` |
| ← or Esc | back | `back` |
| Home | Home menu | `home` |
| Page Up / Down, Tab | program, TG, as now | as now |

While a **value** is being edited (the LCD's parameter screen):

| Key | Does | How |
|---|---|---|
| ↑ → | a step up (the LCD's step: Volume moves by 8) | `up` |
| ↓ ← | a step down | `down` |
| Shift + arrow | finer: by 1 where the LCD's step is larger | `set_value` |
| Ctrl + arrow | coarse: 10 steps | `set_value` |
| Home / End | the least / the most | `set_value` |
| Backspace / Delete | the default | `set_value` |
| Enter | a range: type a number; a long choice: open its list; a switch: flip it | |
| Esc | back to the list | `back` |

Choices step through their names with the arrows, as the encoder does. An open
choice list takes ↑ ↓ to move, Enter to choose, Esc to close (and a letter to jump,
only while it is open).

**Typing a value** (Enter on a range): a small text field opens on the widget. While it
is open, every key types, so the note keys are not played. Enter takes it, Esc
leaves it as it was. Accepted: a number, `+5`, `-5`, `*2`, `/2` (the editor's
`expr.js`), with units where the format has them (`2.5k`, `300ms`). Anything else,
or out of range, is refused with the field marked red and left open.

**Text** (a performance name, a voice name: today the encoder steps letters): with the
keyboard the field takes typed characters, ← → move the cursor, Backspace deletes,
Enter saves, Esc cancels. The encoder still works as now inside it.

**Search** (new): in a long list (voices in a bank, performances, all banks),
Ctrl+F opens a search field over the list; each key narrows it to the names that
hold the text, ↑ ↓ move among them, Enter goes to that one (as the events
would), Esc closes. Ctrl+F is free today and plays no note.

## 4. Undo and redo

- **What is recorded:** each change made through the menu's setters (`edit()`'s
  `set`, `set_value`, text entry), whichever control made it (keys or encoder): the
  item's path (`menu.path()`), the value before and after, and the setter.
- **Runs:** as in the editor, steps on one item with no more than 0.7 s between them
  are one undo step, so a sweep of the encoder undoes at once.
- **Ctrl+Z** sets the value back, **Ctrl+Y** (and Ctrl+Shift+Z) sets it again, and both
  go to that item in the menus (`menu.go(path)`) so you see what changed, on both
  screens. A new change after an undo drops the redo list.
- **The keys:** Z and Y are note keys today, and the keyboard ignores Ctrl, so
  Ctrl+Z plays C3. With Ctrl held, a letter key does no note: it is a command
  (Ctrl+Z, Ctrl+Y, Ctrl+F), so Ctrl never plays.
- **Bounds:** 200 steps, in Lua memory only (not saved).
- **What clears it, or is one step:** see Q4.

## 5. Questions

- **Q1. ← and → while a value is edited.** On the LCD's model, → is Select and ← is
  Back everywhere (and the keyboard map does that now). The slider model makes them
  steps. Proposal: in a list ← → are back/open, while a value is edited they are steps
  and only Esc goes back. The other choice: keep ← → as back/open everywhere and step
  only with ↑ ↓.
- **Q2. Shift.** Shift+↑↓ are taken now: they are the encoder turned with its switch
  held (the shortcuts: next TG, next operator). The slider model wants Shift for
  finer steps. Proposal: Shift is finer while a value is edited, and the shortcuts
  move to Alt+↑↓ (or stay on Shift in lists, where finer means nothing).
- **Q3. Backspace and Home** are Back and Home today. Proposal: they stay so in
  lists, and while a value is edited they are the default and the least (End the
  most).
- **Q4. Undo's reach.** Proposal: menu edits only. A performance or voice loaded
  through the menu is one undo step (undo loads the one before, which loses edits
  not saved), and a performance loaded from MIDI or the console clears the
  history. Changes made by MIDI CCs, OSC or scripts are not recorded.
- **Q5. Typing numbers.** The digits 2, 3, 5, 6 and 7 are notes. Proposal: digits never
  start typing (unlike the editor). Enter opens the field first, so playing while a
  value is focused never changes it.
