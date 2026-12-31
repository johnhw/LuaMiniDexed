# The HDMI screen, and sound over HDMI

> **Read it** before you change the HDMI screen (console, panels, menus on it, Lua console) or the sound over HDMI. The user's side is in [`docs/configuring.md`](../docs/configuring.md#hdmi-screen) (HDMI screen); each module's header has its API.
> **State:** built, and seen on a real monitor. What is unfinished is in [`open.md`](open.md).
> **In short:** a text screen of 192 x 60 cells at 1920 x 1080. The audio goes first: the screen gives way, in bytes moved and in core 0's time. Off means off: no framebuffer, no drawing. C++ moves pixels and works without Lua; Lua says what is shown.
> Show the user a picture after each change ([`qemu/screenshot.sh`](../qemu/screenshot.sh)).

## Three rules over everything else

- **The audio has absolute priority.** The screen gives way, never the sound. The audio
  cores share RAM bandwidth with whatever moves pixels, so bytes moved are limited as well
  as core 0's time.
- **It can be switched off completely.** With `screen.enabled = false` there is no
  framebuffer, frame clock, drawing or copying, and every native returns at once. It is
  read at boot only.
- **As simple as it can be.** Where two designs meet the first two rules, the simpler wins.

The core must never depend on the screen: [`pckeyboard.lua`](../src/lua/pckeyboard.lua) does not require
[`menukeys.lua`](../src/lua/menukeys.lua), which puts itself in `pckeyboard.menus` when a menu panel is shown.

## The parts

| Where | What |
|---|---|
| `core/screenconsole.{h,cpp}` | the cells, panes, scrolling, frame clock, drawing and DMA; the panic screen, the boot fade |
| [`core/screeninfo.h`](../src/core/screeninfo.h) | the structs shared with Lua |
| [`core/consolefont.cpp`](../src/core/consolefont.cpp), [`core/cp437.h`](../src/core/cp437.h), [`lua/cp437.lua`](../src/lua/cp437.lua) | the font and the code page: made by [`tools/psf2c.py`](../tools/psf2c.py) and [`tools/cp437.py`](../tools/cp437.py) |
| [`lua/screen.lua`](../src/lua/screen.lua) | layouts, panes, text, colours, boxes, pictures, the splash |
| [`lua/panels.lua`](../src/lua/panels.lua), [`lua/themes.lua`](../src/lua/themes.lua) | framed panels of widgets, laid out from a tree; their colours |
| [`lua/screenui.lua`](../src/lua/screenui.lua) | the dashboard chosen, blanking, paging the log |
| [`lua/menuview.lua`](../src/lua/menuview.lua), [`lua/menukeys.lua`](../src/lua/menukeys.lua) | the menus on the screen, and the PC keyboard's keys on them |
| [`lua/lineedit.lua`](../src/lua/lineedit.lua), [`lua/screenconsole.lua`](../src/lua/screenconsole.lua) | the line editor; the Lua consoles |
| [`lua/consoleview.lua`](../src/lua/consoleview.lua), [`lua/complete.lua`](../src/lua/complete.lua) | the console over the whole screen (F11); Tab |
| [`lua/help.lua`](../src/lua/help.lua) | the help page (F1) |
| [`examples/scripts/hdmilayout.lua`](../examples/scripts/hdmilayout.lua) | the default dashboard, a script to copy and rearrange |

C++ keeps what moves pixels and what must work without Lua; Lua decides what is shown. Lua
never draws pixels and never scrolls, so the log keeps scrolling when Lua has stopped.

## The console (C++)

### Cells and panes

- Each cell takes four bytes. Its 16-bit code is a CP437 byte or a 3 × 4 mask for
  a tile from the built-in lettering. The other 16 bits hold foreground and
  background palette places. The cells are the truth, the off-screen pixels
  follow them, and the screen is a copy of those.
- The built-in letterforms are drawn at build time by `tools/make-ansifonts.lua`
  from `tools/ansi-lettering.lua`. The mask fills 3, 4 and 3 pixels across the cell,
  and 4, 5, 5 and 4 pixels down. Its high nibble gives a CP437 approximation for
  `pane:read`. Covered panes and splashes keep the full codes so they can redraw
  the same pixels. TheDraw imports and ordinary text use the CP437 font.
- **Every write compares first.** Writing the same thing again draws nothing, so a script
  may redraw a status line every tick, and a frame drawn once is never touched again.
- Up to 16 panes, which may not overlap: a layout that fails the check is refused whole and
  the old one stays. Pane 0 is the background, every cell no pane has.
  - A **log pane** takes the log's lines by severity and source, and lines printed to it.
    It scrolls by itself, and pages back over the last 512 lines. The log panes share
    them: when there is no more room, the pane printed to the most (or the log) loses its
    oldest, so a MIDI monitor's lines do not push out the system log's.
  - A **text pane** is written at places.
- The size is fixed in code, so a layout means the same on every monitor.

### The renderer

- **Frames** are due at fixed times (30 a second), checked in the main loop on core 0. A
  late frame is drawn once and missed ones are skipped, never made up. No vsync and no
  interrupt: either would hold up MIDI.
- **The budget** (4 ms) is checked between units of work, and what is left stays dirty for
  the next frame. The CPU also draws at most 12 rows of cells a frame (`MaxCellsPerFrame`):
  that is the RAM limit.
- **The CPU never copies pixels in bulk.** It draws glyphs into an off-screen buffer in
  cached memory. DMA4 does the scrolls inside that buffer and the copy to the framebuffer,
  always as 2D blocks of a pixel row, at burst 4 (the Pi 3 uses a normal channel, burst 1).
- Each log pane with new rows is one DMA move of its columns a frame, however many lines
  came. The frame that scrolls draws nothing; the next draws the new rows and copies out.
- A row of cells is cleaned and invalidated in the cache before the CPU draws into it, and
  cleaned before DMA reads it.
- A copy whose interrupt never comes is cancelled after 200 ms (`copies_lost`).

### The log, panics and resets

- The log never draws. Circle's logger hands each line to a handler
  ([`circle-log-hooks.diff`](../src/patches/circle-log-hooks.diff)), which puts it in a ring from any core; only core 0 reads it.
- A panic draws straight over the whole screen. A fault in that drawing draws no more.
- A full reset puts back the default layout and colours (`CScreenConsole::Reset`) before
  Lua starts again. If Lua cannot start, the log fills the screen.

### The font and the colours

- **Terminus 10×18** (OFL), all 256 characters of code page 437 in their DOS places, so
  ANSI art's bytes are drawn as they are. It divides 1080p exactly. Circle's fonts have no
  line characters, and the Linux VGA font's licence (GPL-2 only) does not suit.
- [`psf2c.py`](../tools/psf2c.py) takes FullGreek-Terminus18x10 first: Uni2 and Uni3 map the double lines onto
  the single ones.
- The palette starts as the 16 VGA colours, then xterm's cube and greys. `screen.define`
  gives an RGB colour a place, from 255 down.

## The Lua side

- **Text is UTF-8 in scripts**, mapped to code page 437 (`screen.raw` skips it). C++ maps
  the log's lines the same way.
- **Lines join.** A line drawn onto another reads the cell, adds the arms and writes the
  character that has them. For the 40 mixes the code page lacks, the nearest is taken.
- **Pictures** are converted off the Pi ([`tools/ansi2lua.py`](../tools/ansi2lua.py)) to Lua data files; there is
  no ANSI interpreter on the Pi. [`tools/ans2png.py`](../tools/ans2png.py) draws one in the screen's font.
- **Far places are held off every pane**: the FFI takes a number of 2^32 or more modulo
  2^32, so [`screen.lua`](../src/lua/screen.lua) checks before C++ sees it.

### Large text and cue indicators

[`screenfont.lua`](../src/lua/screenfont.lua) lays out CP437 font glyphs as
a picture for `screen.blit`. [`make-ansifonts.lua`](../tools/make-ansifonts.lua)
draws the original glyph paths into half-block cells at build time. This keeps
a layout change from spending the Lua watchdog's time drawing glyphs. Letters
have proportional widths and the digits in each face are tabular. The optional desktop
importer converts a TheDraw font into bounded Lua data. It uses upstream's
parsed glyphs, so the kernel and the release carry only the original fonts.

The large text and badge widgets share the same highlight phase. The panels'
update clock advances it, starting in the highlight colour when the condition
first becomes true. Each widget caches what it last drew and uses the existing
cell renderer. A shorter caption fills its old cells with its background. Try
the [stage layout](../examples/scripts/hdmistage.lua) and check its screen in QEMU.

### Layouts over each other

- **Each script has one layout, and they lie on each other** (the user's decision, 26 December 2026: when a script's goes, the
  one before it is back). [`screen.lua`](../src/lua/screen.lua) keeps the list, the setting's at its foot; only the top one is
  on the screen. A layout of panes that is under another (the setting's too) keeps its pane objects, and what is written to them meanwhile, so a
  script need not know. Panels are made again from their tree.
- **A page over the rest** (`panels.overlay`: the help, the whole screen's console, the wiring's) is one more on that list.
  Pages may lie over each other and are closed in any order. A script that lays the screen out closes them, as it expects its
  panes to be there at once.
- **The PC keyboard's keys** go by a list of the same kind (`pckeyboard.take`, `leave`): the last to take them has them,
  and each lets go of its own only. Several modules each kept "who had them before me", and two that did so at once gave them
  to a page that was gone, or took them from the walkthrough.
- A layout that cannot be shown again (the margins changed) is dropped with a problem, and the next one is tried.

### Panels

- A layout is a tree of columns and rows, each part a fixed size or a weight. It fills the
  screen within the margins (4 columns, 2 rows: TVs cut the edges).
- **Frames never overlap** (the user's decision): each panel has its own whole frame.
- Widgets update from one task. Each has its own rate, keeps what it showed, and writes
  only on a change. Times and falls are in ms, not frames.
- **Each widget runs under `fault.call`.** One that throws or is slow is stopped and said
  once, and the others go on. Its panel's title says "(stopped)", as a menu that stood still looked like one that did not hear its keys;
  one that was slow is tried again, each time after twice as long. Values are clamped, since one infinity once held a meter up
  for good. A keys source from a script gets Lua tables, never C++'s memory.
- **The recorder's state has one colour whatever the theme** (red recording, yellow kept but not
  saved, cyan saving, green done): the bar at the foot of the Audio panel, and the file in the
  Configuration panel while it is written.
- **The scroller** moves a picture by whole cells, in Lua: C++ scrolls log panes alone, and a step changes fewer
  cells than a frame may draw. A row's cells are made as it first comes up, as a tall picture's all at once would
  hold up the notes. 78 x 20 cells at a row a frame took 0.4 ms a frame in QEMU; not timed on a Pi.
- Colours go by role, from the theme (`screen.theme`; `ember` is the default). All four name the same palette places, `plain` too: a place
  given back and taken by another colour recolours the lines a log has already.
- [`hdmilayout.lua`](../examples/scripts/hdmilayout.lua) follows the user's sketch, `hdmi-layout/pilayout-wide` (REXPaint `.xp`,
  text, screendump): a rough guide, not a drawing to copy.

## The menus on the screen

**One engine, two views.** [`menu.lua`](../src/lua/menu.lua) is the only truth. The screen is a second view of its
state, redrawn on the hook `menu.shown`, never a menu with state of its own. So an encoder
turn redraws the screen and a key redraws the LCD, in the same pass.

- The view is an outline: the path (→), then the current list with its highlight. Each
  value has its widget on the next row, with the LCD's own text for the value.
- Every item says once what it is (`menu.lua`, "What an item is"): what it shows, and what each event does. The LCD's three lines
  and the view's record (`menu.value`, `menu.value_at`: its kind, range, names, default) are both made from that, so neither
  screen can say less than the other. The widget is chosen from the record. A script may still draw an item by itself.
- Every list but the top one ends in a Back row, on an LCD too (`menu.lua`'s `BackItem`).

### Keys: the user's decisions

- ↑ ↓ always move the highlight. → ← step a value, or open and go back. What acts at once, with no question and no undo
  (Export JSON: `menu.acts`), takes an Enter, and so does the answer to a question: three → from Performance overwrote a file.
- Shift is finer, Ctrl is coarser. Alt with ↑ ↓ is the encoder turned with its switch held.
- Esc and Backspace go back; Delete is the default; Home and End are the ends.
- Digits never start typing: Enter opens the number field first (`64-12`, `*2`, `+5`). Not a game pad's A, which has no digits
  to type: it is Select there, so that a note limit can be set by playing it.
- Ctrl+C is the panic, as a pad's Start is, whoever has the keys (`pckeyboard.Anywhere`). In the Lua consoles it ends a wait too, as on
  telnet. It copies nothing: there is nothing to copy to.
- Ctrl never plays a note. Every other key stays a note, except while text is typed.
- The keys are tables that a script or the `modules` setting can change.

**Keep the help page true.** Any change to a key ([`pckeyboard.lua`](../src/lua/pckeyboard.lua), [`menukeys.lua`](../src/lua/menukeys.lua),
[`lineedit.lua`](../src/lua/lineedit.lua), [`screenconsole.lua`](../src/lua/screenconsole.lua)) or a game pad's button ([`gamepad.lua`](../src/lua/gamepad.lua)), or to how the menus or console are used, needs the
same change in `help.Pages`. It says only how to use the screen, nothing of the menus'
structure or the Lua API, which change.

**What an item asks is on the screen too,** and which one it means: "Delete P2? No", "Play a key", "CC21 ch3 TG2 Cutoff". A view
that showed only the value hid the question, and → made its No a Yes.

**The menus stay where they are** when a script's items come or go: a knob being turned through performances goes on, though
one of them loads such a script.

### Screen, the menu

Dashboard, Theme, Blank After and the margins, there only with a screen ([`menu/screen.lua`](../src/lua/menu/screen.lua)), and kept
([`asleft.lua`](../src/lua/asleft.lua)). It never keeps what would lock its user out: a dashboard with no menus where there is no display
lasts until power off, one that did not load is not kept, and margins that the layout has no room for go back (the settings take up to 40 and 20, the menu 16 and 6).

### Undo

- Undo covers changes made through the menus, by any control. CC, OSC and script changes
  are not recorded. 200 steps, in memory. Steps on one item within 0.7 s are one.
- A step puts back only what it changed. A program, a bank, Randomize or a value of All TGs
  keeps each TG's own inverse; an operator's wave keeps the whole operator.
- A change of synth is undone as a voice is, with that synth's own settings of the TG: the synth keeps only the last voice
  a TG had there, which a later step may have replaced.
- A whole state's new step is compared with the state after it, and dropped if they are the same. That is one more capture
  a step (not one a detent). What the menus ask for is never a script's, also when the script turned them.
- [`tests/host/menus`](../tests/host/menus/) makes changes at random, undoes and redoes them, in seconds.
- A performance load is one step, and undoing it puts the whole performance back. Its
  checkpoint is taken by the load job, not in the key's event: it takes tens of ms with 32
  TGs. A performance loaded over MIDI or from the console clears the history.

## The Lua console

F12 gives it the keys, and Esc on an empty line gives them back; meanwhile the keyboard
plays nothing. A line runs as the serial console's `lua` command does (`console.eval`),
under the watchdog. A line starting with `:` is a console command. The history lasts the
session and is not kept on the card (the user's decision).

**There are two.** The dashboard's (F12), and one over the whole screen (F11, a page as the
help's is), apart from each other: their own lines, history and output (the user's
decision). [`screenconsole.lua`](../src/lua/screenconsole.lua) has both; one is attached at a time.

- The whole screen's shows nothing of the log (the user's decision). `print` in its lines is one
  of its own, so a task made there still shows what it prints; what a module logs shows only
  while a line runs.
- C++ keeps the lines printed to a pane for its place only, so Lua keeps this one's last 200
  and prints them again as it is shown.
- It has the keys while it is shown: Esc and F12 would leave a screen that looks like a console
  and types nothing.
- A value with methods (`sched.after`'s task) is shown as `table: 0x...`: written out in full
  it was thousands of lines, as it leads to every module.

**Tab** ([`complete.lua`](../src/lua/complete.lua)) reads the tables as they are, and the parameters'
names from the functions, so nothing has to be listed. The names in strings are those a program is
told over MIDI ([`remote.md`](remote.md)). The first Tab in a string gathers them: 53 ms in QEMU, not timed on a Pi.

## The splash

The kernel calls `screen.boot_splash()` before the sound starts, and `md_screen_fade` fades
the picture in from white. The sound waits for it, so it is off by default since lua-1.6
(both the user's calls). It runs only at power
on, before the scripts, so a picture is capped in size and instructions.
`screen.splash_white_ms` holds white first, for a monitor slow to show a signal.

## Sound over HDMI

`sound.also_hdmi` (default: on when the screen is on and the device is `pwm` or `i2s`)
sends the same mix to HDMI, resampled. The main device is untouched: its clock paces the
synth, and its samples are the same.

- After each chunk, [`CSecondOutput::Write`](../src/core/secondoutput.h) (core 1) passes it through `CDriftResampler`
  into a device of its own (a USB audio interface goes the same way, [`usb-audio.md`](usb-audio.md)): a 4-point cubic whose step is 1 plus a small correction.
- **The correction** comes from a PI loop on the frames still to play, critically damped,
  settled in about a minute. The derivation is in [`driftresampler.h`](../src/core/driftresampler.h).
- **The smooth fill.** The queue drops 192 frames at a time, and beside the write times that
  makes a beat of about a minute which no short average removes. So the loop also counts
  what is left of the chunk playing, from when the DMA took it (`SmoothFill`).
- **A dry queue** is refilled with silence and counted, and the learnt rate is kept.
  Without that, a device much slower than HDMI wound the loop the wrong way for good.
- HDMI is skipped if its queue would pass a second: Circle asserts it, which halted the
  boot at 8000 Hz with big chunks.
- At the default chunk it is about 8 ms behind the device. `stats` shows its line.

## What was measured (Pi 4)

**Why DMA, and why this DMA** (32 TGs of 32 notes, the longest chunk):

| | Worst chunk |
|---|---|
| no screen | 50% |
| Circle's own screen, the log flooded | **117%** (and each line stopped the main loop 22-28 ms) |
| the CPU scrolling and one 4 MB DMA block, flooded | **139%** |
| DMA4 for both, a block a pixel row, flooded | 52-58% |
| four panes, each taking every line | 53-56% |

- The display reading the framebuffer costs the audio nothing. The CPU copying it does (up
  to 36% more), and so does DMA in one long block.
- **Normal DMA at long bursts hangs the Pi** (burst 8 alone, burst 4 under load): it shares
  an engine with the sound's. DMA4 is separate, and fine at every burst.
- The console takes 1.7% of core 0 at 500 lines a second, and its worst frame is 1.35 ms.
  The boot is 5 ms longer with the screen on.
- **The dashboard** loads in 15-20 ms, and a frame's updates take 0.3-0.7 ms. A theme change
  takes 14-17 ms. The worst Lua tick is 2.2-3.9 ms with it and 1.4 ms without; the rest is
  the garbage collector. `md_cpu_clock(0)` takes 1 ms, so it is read every 5 s.
- **HDMI sound** costs about 15 µs of each 2667 µs chunk. The correction settles at 0 to
  -4 ppm with I2S and +64 with PWM (as its divider predicts), with no dry spells.

## Working on it

- **Show the user the screen after each update**: a QEMU screendump,
  `qemu/screenshot.sh [-t SECS] [-i CMDFILE] OUT.png` in the QEMU clone.
- **Tests:** `tests/lua/screen*.lua`, `panels*.lua`, `menu*.lua` and the rest listed in
  [`tests/README.md`](../tests/README.md); [`run-screenfault.sh`](../tests/run-screenfault.sh); `run-fuzz.sh ui`. The QEMU card turns the
  dashboard and the welcome off, so tests that want them turn them on.
- **In QEMU** each frame's DMA copy is emulated on the CPU, so the screen slows the main
  loop there as it does not on the Pi, and box joins are slow (48 ms of a redraw, 2 ms on
  the Pi). Watchdog notes in the menu and fuzz runs come from that.
- **On a Pi with no monitor**, `config.txt` needs `hdmi_force_hotplug=1`, `hdmi_group=1`,
  `hdmi_mode=16` and `disable_overscan=1`. Back up the card's own first, and put it back.
- **Costs:** [`tests/hw/screenbench.lua`](../tests/hw/screenbench.lua) (the main loop) and [`tests/hw/load.sh`](../tests/hw/load.sh) with `-F` (log
  flooded), `-L` (log off) and `-x SETTING` (the audio).
- `screen.text` reads UTF-8: raw code page bytes need `screen.raw`.
