# The menu on the HDMI screen: widget behaviour (a design, stage 8)

Status: agreed in outline, 2026-12-19 (the user answered §5's questions: all as
proposed). Built in steps 8a-8d (§11). The user's sample layout (a REXPaint design, 60 x 51
cells: Version, title, Stats, Menu, Lua output, Network, Audio, MIDI and OSC logs, the
System log) set the look; it was not a prescription. Its stretched form, which replaced
it, is in `notes/hdmi-layout/` (§10a). Open questions are marked **Q**.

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
- **Output:** `menu.lua`'s `screen()` is the one place the LCD is written (a message is a
  layer over it: `display.over`). It runs a new hook, `menu.shown`, after each write. The HDMI view redraws from the engine's state
  on that hook. So whatever changes the LCD (an encoder, a MIDI CC moving the
  value shown, a performance load, a script's `menu.go`) redraws the HDMI menu in the
  same main-loop pass, and the HDMI keys redraw the LCD the same way.
- **Same structure:** the HDMI view shows the path from Home, the current list with
  its highlight (both `menu.list()`), and, on the big screen, each item's current
  value beside its name (`menu.value_at(i)`). Where the LCD shows one item,
  the HDMI shows the whole list around it; the order, names, items passed over
  (unused TGs) and wrapping are the engine's.

**Values in lists.** The LCD only knows an item's value while it is open. For the
HDMI list, each item that edits a value has a *source*: `menu.lua`'s `Target` for one that
names a target (`it.path`: a TG setting, a voice or an effect's parameter, a setting), the
item's own (`it.source`), or its handler's (`Values[handler]`). `get` fills a record (the number, its range `p`, its
text), `set` makes its setter, and `choices`, where the values are not the steps'
names (a voice of the bank, a performance), gives the names to choose from. The
handler and the view read the same source, so they cannot differ. Unison, device,
response and thru items have their own; script items made with `menu.value_item` get one
too, and text entry shows
the name being typed. Items without one (store, delete, the performance browser,
which has only `choices`) show their name and a `►` if they open something.

## 2. The widget: one for every value

After the patch editor's slider (`patch_editor/site/js/ui/slider.js`), drawn in cells.
Each value item is described by its parameter table: `{ min, max, step, format }`,
plus `choices` and `default` where the data has them (the TG schema's defaults,
voices.lua's field ranges, the effects' tables).

| Kind | Looks like (one row: label, then the widget, then the value) | Chosen by |
|---|---|---|
| Range, 64 or more steps | `Cutoff    ████████▌░░░░░░░░   99` (half cells) | not a choice, steps ≥ 64 |
| (in the user's layout) | the label on one row, the bar under it: `[█████42%░░░░░░░░░░░]` | |
| Range, fewer steps | the same, with a detent mark `·` per step where they fit | steps < 64 |
| Signed range | the bar grows from the 0 mark: `Detune  ░░░░░┃██░░░  +2` | min < 0 < max |
| Choice, fits | the names in a row, the chosen one reversed: `Mode  Poly [Mono]` | ≤ 8 choices, ≤ 24 letters |
| Choice, long | the name, opened as a list (Enter) | otherwise |
| Switch | `■ On` / `■ Off`, the square lit when on | 2 choices named as `menu.SwitchNames` (Off, On), or `p.kind` |
| Text | the name with a cursor, `Name  BRASS 1   _` | the text entry (menu/text.lua) |

Shared marks:

- **Changed from its default:** the label in another colour, as the editor's
  `.changed` does. This is cheap to show and tells you at a glance what a voice or
  TG has touched.
- **Focus:** the highlighted list item is reversed. While its value is being edited
  (the LCD's parameter screen), the widget itself is framed or brightened.
- **The value in the bar** (the user: bars show their number on the HDMI too): the value
  text is drawn over the bar's middle, each digit in the bar's colours swapped where it
  lies on the filled part (as Blender's sliders). Bars too narrow for it show it after.
- **The value text** is the item's own format (`F.volume`, `F.pan`, note names,
  dB, ms), the LCD's text, so the two screens always agree.

## 3. Keys

Arrows and the other editing keys act on the widget with the focus; every other key
stays the PC keyboard's notes (`pckeyboard.lua`'s keyjamming), except while a text
field has the focus.

(Changed: there is no "editing a value" mode for the keys. Every list but the top one
ends with a Back row, on the screen only.)

| Key | Does | Event (LCD in step) |
|---|---|---|
| ↑ ↓ | move the highlight, always (onto Back last) | `down` / `up` (the encoder's turn) |
| → ← on a value | a step up / down (opened if need be) | `select`, then `up` / `down` |
| Shift / Ctrl + → ← | finer (by 1) / coarse (10 steps) | `set_value` |
| → or Enter elsewhere | open it (a submenu, a screen of its own) | `select` |
| ← elsewhere, Esc, Backspace | back | `back` |
| Enter on a value | a range: type a number; a choice: its list; a switch: flip it | |
| Home / End on a value | the least / the most (Home elsewhere: Home menu) | `set_value` / `home` |
| Delete on a value | the default | `set_value` |
| Page Up / Down, Tab | program, TG, as now | as now |
| Alt (or Shift) + ↑ ↓ | as turned with the switch held | `press_down` / `press_up` |

The keys are tables a script or the `modules` setting can change (`menukeys.Keys`,
`TextKeys`, `PickerSteps`, `SearchKey`). A key that does nothing
where it is pressed (no default, nothing to choose from) says why in a short message.
Without a menu view the keys are `pckeyboard.lua`'s (`pckeyboard.Bindings[""]`): the
same arrows, Enter (the keypad's too), Esc and Backspace, and the shortcuts on Alt + ↑ ↓
(`Bindings.alt`) or Shift + ↑ ↓ (`Bindings.shift`), so they mean the same with or without
a screen.

Choices step through their names with the arrows, as the encoder does. An open
choice list takes ↑ ↓ to move, Enter to choose, Esc to close (and a letter to jump,
only while it is open).

**Typing a value** (Enter on a range): a small text field opens on the widget. While it
is open, every key types, so the note keys are not played; it is edited as the Lua
console's line is (`lineedit.lua`: ← → Home End, Delete, Ctrl+U W ...), at most
`menukeys.TypedMax` characters. Enter takes it, Esc leaves it as it was. Accepted: a number (`-5` is the number -5, as a signed value
needs, not a change), a change of the value shown (`+5`, `*2`, `/2`), arithmetic
(`64-12`), as the editor's `expr.js` takes them, with units where the format has them (`2.5k`, `300ms`). Anything else,
or out of range, is refused with the field marked red and left open.

**Text** (a performance name, a voice name: today the encoder steps letters): with the
keyboard the field takes typed characters over the one at the cursor, ← → Home End
move the cursor, Backspace and Delete delete, Enter is Select (a performance's name:
save), Esc goes back. A voice name is written as each character changes, so Esc keeps
what was typed: Ctrl+Z undoes it (one step). The encoder still works as now inside it.

**Search** (new): in a long list (voices in a bank, performances, all banks),
Ctrl+F opens a search field over the list; each key narrows it to the names that
hold the text, ↑ ↓ move among them, Enter goes to that one (as the events
would), Esc closes. Ctrl+F is free today and plays no note.

## 4. Undo and redo

- **What is recorded:** each change made through the menu's setters (`edit()`'s
  `set`, `set_value`, text entry), whichever control made it (keys or encoder): the
  item's path (`menu.path()`), the value before and after, and the setter.
- **Whole states:** a change of more than one value is a step that keeps the state it
  replaced, and an undo keeps the state it replaces in turn (for the redo):
  - a program or bank change, Randomize, a voice or bank of All TGs: each TG's voice
    (its bank and program, the voice's bytes with any edits, its operators'
    extension and mask), put back as the menus set them;
  - a value of All TGs: each TG's value;
  - an operator's wave or TX81Z frequency: all of the operator (a wave sets its P1 and P2,
    a frequency system the DX7's coarse and fine);
  - a performance loaded (Load, a bank, the program buttons with a performance
    select channel): a checkpoint (`checkpoint.lua`). Its settings, master volume and
    tunings are taken with the key; its performance by the load job, before it
    applies (the `performance.load` hook): a whole performance's capture takes tens of
    ms with many TGs (28 ms, 45 ms at worst, with 32 TGs on the Pi 4), too long for a
    key's event. Undoing it loads the checkpoint as a performance, in steps, and the
    performance it was is the current one again: Save writes to its file, not to the
    one undone (`performance.where`);
  - Unison (the TGs it takes, back as they were), and the note limits set by a key
    played (Split changes several TGs').
  So an undo puts back only what its own step changed: a CC moved since on another
  TG stays. A performance's undo is the exception: it puts the whole performance
  back, CCs, OSC and script changes made since included.
- **Runs:** as in the editor, steps on one item with no more than 0.7 s between them
  (`menu.UndoRun`, 700 ms) are one undo step, so a sweep of the encoder undoes at once.
- **Ctrl+Z** sets the value back, **Ctrl+Y** (and Ctrl+Shift+Z) sets it again, and both
  go to that item in the menus (`menu.go(path)`) so you see what changed, on both
  screens. A new change after an undo drops the redo list.
- **The keys:** Z and Y are note keys today, and the keyboard ignores Ctrl, so
  Ctrl+Z plays C3. With Ctrl held, a letter key does no note: it is a command
  (Ctrl+Z, Ctrl+Y, Ctrl+F), so Ctrl never plays.
- **Bounds:** 200 steps, in Lua memory only (not saved).
- **What clears it, or is one step:** see §5.4. Undo and redo wait while a
  performance the menus asked for loads ("a performance is loading").

## 5. Decisions (the user, 2026-12-19)

1. ← → open and go back in lists; while a value is edited they step it, and only Esc
   goes back.
2. Shift is finer while a value is edited; the switch-held shortcuts move to Alt+↑↓.
3. Backspace and Home stay Back and Home in lists; while a value is edited they are the
   default and the least (End the most).
4. Undo covers menu edits only. A performance or voice loaded through the menu is one
   step. A performance loaded from MIDI or the console clears the history. CC, OSC and
   script changes are not recorded.
5. Digits never start typing: Enter opens the number field first.

(Since: Delete is the default wherever a value is; Backspace always goes back. §3 has
the keys as they are.)

## 6. The menu as the layout shows it: an outline

The Menu pane is a tree of the path, not one list:

```
 →Performance          the items opened to get here (→), each indented one more
   →TGs
    ►TG1               the list shown: ► an item that opens a submenu; the
    ►TG2               highlight (reversed, here TG1)
 →FX
  →Reverb
   Level               a value item: its label, and its widget on the next row
   [█████42%░░░░░░░░]
   Mode
   [Plate│Dattoro]
```

The engine has one path open at a time, so the outline shows that path's items (→)
and the current list in full. The layout shows two branches open (Performance and
FX); see Q1. The list scrolls inside the pane to keep the highlight in view, with
`▲`/`▼` marks when there is more.

## 7. The status widgets

Besides the menu's value widgets, the layout needs widgets that only show things.
Each is a small Lua object on a text pane: given a place, a source (a function, called
at its own rate) and its colours. It redraws only when what it shows changes; cells
written unchanged draw nothing, so a status pane costs almost nothing when still.

| Widget | Looks like | Its source, today |
|---|---|---|
| **Label** (static) | `MIDI`, `Inputs`, a column heading | text |
| **Dynamic label** | `CPU  65%` in green, amber, red by a colour table | fn() → value; `{ { 70, "green" }, { 85, "amber" }, { 100, "red" } }`; a rate: every N ms |
| **Indicator** | `USB■ UART□ KBD□`: a label and a square, filled when on | fn() → bool (or a colour) |
| **Indicator row** | `■□□■□■□□□□□□□□□` under `123456789ABCDEF`: MIDI channels | fn(i) → bool; lit on activity, dims after a hold time |
| **VU meter** | `L██████░░░░░░░░` with a gradient along it (dark, green, amber, red) and a peak hold | fn() → level 0..1 (dB scale), a fall rate |
| **Event log** | the MIDI and OSC panes: a heading row, then lines that scroll, each in its kind's colour (`NtOn` green, `NtOf` amber, `Bend` blue, CC grey) | a log pane, `level = "none"`, printed to from `midi.in` and OSC hooks, formatted in columns |
| **Bar** (a value shown, not edited) | `Master volume` then `[█████24%░░░░░]` | the menu's bar, read only |

Sources:

- **Exist:** `md_cpu_temperature`; `md_audio_chunk_max` (the audio load, as a share of
  the chunk's time); TG and voice counts; `md_tg_peak` (each TG's, before the mixer);
  the network's state and IP (`md_net_state`, `md_net_ip`); the effects' switches; the
  version; the sample rate.
- **Added in 8c:** the output's peaks by channel (`md_out_peak(channel, reset)`, now
  `md_audio_peak`, the
  loudest sample since the last read with reset, taken as each chunk is written) and
  the MIDI counts (`midi.counts.channel[1-16]`, `.device[name]`, `.sysex`,
  `midi.device_count(prefix)`): counters that only go up, so a light compares with
  the count it last saw.

The square for "off": code page 437 has `■` (filled) but no `□`. Today's choice is `■` in
a dark colour (an unlit LED). Terminus has `□`, so the font could take it in place of a
character never used (see Q3).

## 8. Colours

The layout uses 32 colours (RGB): greys for the panels (#1A1A1A, #333333, #666666), the
menu's blues, the VU meter's gradient, and the text colours. The console has 16, one
palette for everything (the log's severity colours and ANSI art use the same 16). Fitted
into 16 (a QEMU screendump of the layout as a picture, 2026-12-19), the reds and dark
greens of the VU gradient merge, the unlit squares vanish into the panel, and the log's
colours change with the palette.

Proposal (Q2): 256 colours, with a separate foreground and background byte in each cell
(3 bytes a cell, not 2: 35 KB for the screen). The first 16 stay the ANSI colours (the
log, ANSI art, and today's scripts are unchanged); 16-255 start as xterm's 256-colour
set (so `tools/ansi2lua.py` can keep `38;5;n` colours, which it now drops), and any can
be set (`screen.palette(n, 0xRRGGBB)`). A layout names its colours
(`screen.colours.panel = 0x1A1A1A` takes a free slot), so designs keep their exact RGB.
Drawing costs the same (a palette lookup either way). The C++ cell, its natives'
attributes (16 bits a cell: fg | bg << 8) and the tests' hashes change.

## 9. Designs from REXPaint

The layout was drawn in REXPaint, which is a good way to make screens. A converter,
`tools/rex2lua.py` (like `ansi2lua.py`), would take REXPaint's own `.xp` files (and the
CSV and XML exports) into a picture with its palette. A layout would then be:

- a picture for what never changes (frames, titles, labels, panel colours), blitted on
  the background;
- panes and widgets placed over it, by name. A REXPaint layer could mark their places:
  a rectangle in a colour per widget, with its name in it, so moving a widget is done
  in REXPaint and not in code.

## 10. Decided (the user, 2026-12-19)

1. The menu shows the engine's one path (the layout's two open branches were an
   illustration).
2. 256 colours, as §8 proposes.
3. "Off" is a dark `■`: the font stays code page 437.
4. The real layout fills the screen (192 x 60), stretched from the sample, and must be
   easy to rearrange: panels are placed by a layout description, not drawn at fixed
   places. The Audio, Network, MIDI and OSC panels will be of much the same size and
   inner layout, so a panel's contents are laid out within whatever size it is
   given.
5. Frames never overlap: each panel has its own whole frame; neighbours do not share
   a line (8b shared them; changed after 8c: `panels.lua`'s splits tile exactly).
6. (2026-12-20) A margin round the screen for TVs that cut its edges (overscan):
   `screen.margin_x` 4 columns, `margin_y` 2 rows (about the same in pixels); the
   default layout and panels keep inside it. Done in ed3607a.
7. (2026-12-20) The VU meters have dynamics that behave nicely: in dB and seconds,
   rising at once, falling 20 dB a second, the peak held a second. Done in ed3607a.
8. (2026-12-20, minor) Indicators in columns line up: in each column the squares sit
   after its longest label (the effects' `Reverb■ Chorus■ FX   ■`).

## 10a. The stretched layout (the user, 2026-12-19)

`notes/hdmi-layout/pilayout-wide.xp` (REXPaint; `.txt` and a QEMU screendump,
`.png`, beside it) is the sample stretched to 192 x 60, a rough guide to where things
go (it has small glitches, not to be copied). In columns and rows of the screen:

| Columns  | Rows 0-6            | Rows 7-13      | Rows 14-23     | Rows 24-41     | Rows 42-59  |
|----------|---------------------|----------------|----------------|----------------|-------------|
| 0-27     | Audio (rows 0-23)   |                |                | Lua output     | System log  |
| 28-57    | OSC (rows 0-11)     | MIDI (12-23)   |                | (0-57)         | (the whole  |
| 58-116   | the title           | the menu (rows 7-41)            |                | width)      |
| 117-191  | Stats, Network      | (empty)        | Configuration (rows 13-41)      |             |

- Stats will be wider than drawn.
- Configuration is new: key static settings (the number of TGs, polyphony, the sample
  rate, the sound device, the network and MIDI set up; read once, and again when they
  change).
- So the grid is three column groups over the top band, the middle band and the log;
  within a group panels stack (OSC over MIDI) or sit side by side (Stats, Network).
  The layout description (8b) is nested: a row or column of panels, each with a
  weight or a fixed size.

## 11. Steps

- 8a. 256 colours: a foreground and a background byte a cell, the palette's 256
  entries (16 ANSI, then xterm's), named colours in `screen.lua`.
- 8b. The widgets (§7) and panels: a panel is a framed text pane with a list of
  widgets, laid out down it within its size; the screen is a grid of panels whose
  columns and rows stretch to fill it. Done: `lua/panels.lua`, test panels (notes/hdmi.md §9.12).
- 8c. The sources missing: the master's L and R peaks (C++), MIDI activity by channel
  and input, SysEx received.
- 8d. The menu outline (§6), its value widgets (§2), the keys (§3), `menu.set_value`,
  the `menu.shown` hook, undo (§4). Done (2026-12-20): `menuview.lua`, `panels.menu`,
  `menukeys.lua`, `menu.undo`; the values behind the items as records (`menu.value`,
  `menu.value_at`: kind, names, steps, default); then search (Ctrl+F) and a long choice's list (one
  picker: typing narrows it, rather than a letter jumping), typing names, detents,
  key repeat (`menu.choices`, `menu.text`, `menu.set_text`). The keys work the
  outline only while a menu view is on the screen; without one the PC keyboard is as
  before.
- 8e. The user's layout, full screen, as a script; screendumps; the Pi.
- Later: `tools/rex2lua.py` (§9), for pictures and backgrounds.
- Wishlist (§12): the on-screen Lua console, an 88-key keyboard strip, a splash screen.

## 12. Wishlist

### 12.1 An on-screen Lua console (the user, 2026-12-20)

Not in the user's layout, and wanted: a key combination on the PC keyboard that
focuses a console, where Lua typed in is run live, with a basic line editor.

- **Focus:** a key combination (to choose; Ctrl+Alt+C, or a function key such as F12,
  that nothing else takes) moves the keys from the menu and the piano keys to the
  console, and back. While it has them, the keyboard plays no notes. Esc, or the same
  combination, gives them back.
- **Where:** a console panel (a log pane for the output, an input line under it), or one
  shown over the layout while focused. This is to decide with the layout (8e).
- **Running:** each line runs as `console.lua`'s `lua` command does now over the serial
  port. It runs in the main loop under `fault.call`, so an error is printed and nothing
  stops; the watchdog still holds a line that runs too long. `=expr` (or a line that is
  an expression) prints its values. `print` goes to the console's pane.
- **Line editing:** the usual keys: left and right, Home and End, Backspace and Delete,
  Ctrl+left and right by word, Ctrl+A, E, K, U and W as in a shell. A line longer than
  the pane scrolls sideways.
- **History:** up and down step through earlier lines. It is kept for the session, and
  maybe on the card (`SD:/lua/history.txt`).
- **Later, perhaps:** Tab to complete names (the fields of a table, the modules), the
  console's other commands (`help`, `stats`, `test ...`) as well as Lua, and the output
  paged back with Shift+PgUp.

To build on: `console.lua` (the commands, `lua`), `pckeyboard.lua` (the keys; a script's
`keys` hook can take them), and log panes (`panel:print`).

**The plan (2026-12-20):**

1. `console.lua`: the `lua` command's body becomes `console.eval(text)`: compiled as
   `return text`, else as a statement; `jit.off`; run under `fault.call`; returns ok
   and the result lines (`inspect` of each value) or the error. The `lua` command and
   the screen console share it. A chunk that ends early (`<eof>` in the error) is
   "incomplete", for continuation lines.
2. `lua/lineedit.lua`: the line editor alone, no screen (unit-testable): `text`,
   `pos`, `scroll`; `key(code, mods)` returns "enter", "esc", true (used) or false.
   Characters from `keycodes.Chars` (US layout). ← → Home End, Ctrl+← → by word,
   Backspace Delete, Ctrl+A E K U W, ↑ ↓ history (the session's, 200 lines; the
   line being typed kept while stepping). `view(width)`: the visible part and the
   cursor's column, scrolled sideways to keep the cursor in sight.
3. Focus, in `pckeyboard.lua`: `M.focus` (nil, or a handler with `key(code, mods)`
   and `repeats(code)`) gets every key pressed, before `menukeys.lua`, the actions
   and the notes; key repeat as the menus'. Notes already sounding still get their
   note offs. F12 (HID 0x45) runs the action "console" (`pckeyboard.Bindings[""]`), which
   toggles the console's focus while one is attached; Esc on an empty line gives the
   keys back.
4. `panels.console()`: a log pane with an input row under it (its own one-row text
   pane: one more pane), the last widget of its panel. While one is shown it is the
   console's place; `print` goes there (`logging.lua` owns `print` and runs the hook
   `print (text)` for each line, which the console takes while attached), so
   `hdmilayout.lua` drops its own print wrapper.
5. `lua/screenconsole.lua` (the console itself): on Enter, echoes `> line` (in the
   label colour), runs it (`console.eval`), prints the values (white) or the error
   (red). `print` during a line goes to its pane. A line that is incomplete gets a
   `>>` prompt and is run once complete. A line starting with `:` is a console
   command (`:help`, `:test keys`, `:stats`), as over the serial port. Shift+Page
   Up/Down pages the output (`pane:page`). The input row: the prompt, the text, the
   cursor as a reversed cell; unfocused, a dim "F12: Lua console" hint.
6. `hdmilayout.lua`: its Lua output panel becomes the console.
7. Test `screencon`: key reports through `midi.keys` (as a USB keyboard's): F12 takes
   the focus (a key then plays no note); a line typed, edited (Ctrl+A, Ctrl+K,
   words, Delete), run, and its value, a print and an error in the pane; history;
   a two-line function; a `:` command; Esc and F12 give the keys back (a note
   plays). Plus `lineedit` on its own. A QEMU screendump; the suite; the Pi.

Later: Tab completion (a table's fields, the modules), the console over the layout
when no panel has it. Not wanted (the user, 2026-12-20): the history kept on the card;
it lasts the session.

### 12.2 An 88-key keyboard strip (the user, 2026-12-20)

A very short, wide pane showing the 88 keys of a piano (A0 to C8, MIDI notes 21 to 108),
each key's state by its colour: not pressed, pressed, releasing (sounding after its
key came up).

- **Shape:** a key a column, 88 columns (fits within the margins' 184). Two rows, say:
  the black keys' row above, the white keys' below, as on a piano (a white key's cell
  under a black one shows its own colour). One row is possible too: a key a cell, black
  keys darker when not pressed. A panels widget (`panels.keys`), so it goes in a layout
  like the others.
- **Colours:** not pressed: white or black (dimmed); pressed: bright (green, say);
  releasing: a fading colour (amber), perhaps dimming as the note dies (its level);
  sustained by the pedal: its own colour, perhaps.
- **Source:** every TG's voices (`synth.voice_info`: `note`, `down`, `sustained`,
  `sounding`, `level`), merged; or the TGs of one channel, or one TG, by option. Polled
  at the screen's rate; a key's cells written only when its state changes. With 64 TGs
  of 24 voices that is 1536 voices to read a frame: to measure, and if too slow, a
  C++ call that gives the 128 notes' states at once.

Done (2026-12-20): `panels.keys`, `panels.notes` and that C++ call, `md_tg_notes`
(hdmi-progress.md, 8e). Two rows or more as a piano (the white keys side by side in
the lowest, the black keys over their gaps above), or one row, a column a key.

### 12.3 A splash screen at boot (the user, 2026-12-20): done

The Mercury logo (`SD:/pictures/logo.lua`, 129 x 10), centred, 8 rows down (both the
user's choice), faded in from pure white with an ease-in curve (the user: audio may wait,
and starts after the splash). The kernel calls `screen.boot_splash()` (Lua) right after
the screen starts, before `CMiniDexed::Initialize` starts the sound. Lua reads the
settings, loads the picture and draws it into the cells. `md_screen_fade(fade, hold,
ease)` then draws every frame in full with the palette moved from white (each colour
`white + (colour - white) * t^ease`), copying each one out until the fade ends. It holds
the picture and returns, and the boot goes on. Settings: `screen.splash`,
`splash_fade_ms` (1000), `splash_ease` (2), `splash_ms` (500, the hold) and
`splash_row` (8); `screen.splash = ""` for none. Only at power on: a full reset does
not rerun the kernel's start, and `md_screen_fade` refuses to run after the boot.

`screen.splash(picture, ms, row)` stays for scripts: a picture held with no fade
(`md_screen_freeze`: once the frames have drawn it, within their budget, nothing more
is copied out until the time is up), while the layout and
the log go on behind it. Test: `tests/lua/splash.lua`.

A picture shown for the first half second or so of booting, if the settings ask for it.

- **Settings:** `screen.splash` (nil: none; the path of a picture, `SD:/pictures/...`,
  as `screen.picture` loads) and `screen.splash_ms` (how long, default 500).
- **When:** as early as the screen can show it. Lua starts about 0.5-0.7 s into the
  boot, so a splash drawn by Lua comes after the first log lines have been on the
  screen. To be earlier it would be drawn by C++ when the console starts (a raw picture
  file read before Lua, or one built into the kernel).
- **Nothing lost:** the log keeps its lines while the splash is up, and the layout comes
  back with them after it. The splash only holds the screen; the boot does not wait
  for it.
- A picture made with REXPaint (§9, `tools/rex2lua.py`) or from ANSI art
  (`tools/ansi2lua.py`).
