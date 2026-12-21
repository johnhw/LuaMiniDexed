# A paned text console on HDMI: the plan

Status: stages 1 to 6 and 8 are done, and two reviews; stage 7 (a real monitor) waits.
Where it stands, and what is next: `hdmi-progress.md`.

### Resuming

**Where things are.** `core/screenconsole.{h,cpp}` is the console: the log reaches it by
Circle's logger hook (`src/patches/circle-log-lines.diff`), a 30 Hz frame clock in the
kernel's main loop draws it, and DMA4 copies frames out in pixel-row blocks. Its
settings are `screen.*` (`docs/configuring.md`, HDMI screen; `src/lua/screen.lua`).
Font: `tools/psf2c.py` -> `src/core/consolefont.cpp` and `.h` (Terminus 10x18, OFL);
`tools/cp437.py` -> `src/lua/cp437.lua` and `src/core/cp437.h` (the code page's
Unicode). Panes: `md_screen_layout` and `md_pane_*` (`luaapi.h`; the structs in
`core/screeninfo.h`), under `src/lua/screen.lua`, `panels.lua` and the setting
`screen.panes`. The QEMU tests of the screen are listed in `tests/README.md`
(`tests/lua/screen*.lua`, `panels*.lua`, `run-screenfault.sh`, `run-fuzz.sh ui`). On the
Pi at 32 TGs with the log flooded into four panes, the worst audio chunk is 53-56%
(screen off: 50%; Circle's old screen: 117%).

**Open problems:**
1. `MaxCellsPerFrame` (12 cell rows a frame, the RAM limit of §2) is a constant. With
   four panes taking a flood of 100 lines a second it binds every frame, so drawing
   runs behind while the flood lasts (§9.7). A setting next to `screen.budget_us`,
   with the audio measured at a few values, would settle it.
2. Nothing has been seen on a real monitor yet (QEMU screendumps only); the face is to
   be picked by eye. (Since stage 4 every one of the 256 glyphs comes from Terminus:
   §9.8.)
3. `test screen` checks the frame clock's timing in QEMU. It failed (15-16 frames for
   18) while another QEMU loaded the host; it now lets the count fall short by the
   frame times the host made it skip, and never go over.
4. In QEMU the console's frames take most of the main loop's time: each frame's 4 MB
   DMA copy is emulated on the CPU. `ui.tick` ran 6 times in 300 ms at 30 frames a
   second against about 1,300 at one (`tests/run-fault.sh` now slows the screen for
   its run). It may be behind the suite's other timing flakes (`parse`, "the Lua
   watchdog fired (host too busy?)"). On the Pi the copies are DMA4's and cost the loop
   nothing (§9.6). A lower rate in the QEMU card's settings, with `test screen` setting
   its own, would settle it.
5. Logging a statement's file and line (asked about, not planned yet): a separate
   field carried through the logger patch, the line ring and the panes, never in the
   text the tests compare.

Settled in stage 3: narrow panes scroll by DMA (a Circle patch gives the 2D copy a
source stride); the rows "lost" at high line rates were not seen once streams stop
(`md_test_screen_verify` finds every cell's pixels right, off-screen and on the
screen).

**After each update, show the user the screen.** Once a change to the screen builds and
passes, take a QEMU screendump and show it to the user before going on:
`qemu/screenshot.sh [-t SECS] [-i CMDFILE] OUT.png` in the QEMU clone (it boots,
sends the commands, dumps the screen at SECS, stops QEMU and writes a PNG). A plain
boot shows the log; a command file can draw a layout first.

**How to test.** QEMU: `qemu/build.sh && qemu/make-sd.sh && tests/run-all.sh` in the
QEMU clone (a new Circle patch needs `qemu/build.sh --full`, or an apply and a library
rebuild). Screendumps: `RUN_OPTS="-m SOCK" tests/run-qemu.sh ...`, then `screendump` on
the monitor socket. Pi (no monitor): `config.txt` needs `hdmi_force_hotplug=1`,
`hdmi_group=1`, `hdmi_mode=16`, `disable_overscan=1` for a 1080p framebuffer (put the
card's own back after). `tests/hw/load.sh [-F|-L] [-x SETTING] [-c CODE] 32 32` for
the audio; `tests/hw/screenbench.lua` for the main loop.

## 1. In short

Today the HDMI screen is Circle's terminal and shows the log, nothing else
(`src/core/circle_stdlib_app.h`: the logger writes to a `CWriteBufferDevice` in front of
a `CScreenDevice`, drained by `mScreen.Update ()` in the kernel's main loop).

The aim is a screen split into **panes**:

- **log panes**, which scroll: the system log, or a filtered part of it (one source, such
  as `lua`, or a severity), or lines a script prints;
- **text panes**, updated in place: status lines, toggles, meters made of characters,
  later the menu.

Around and between the panes is the **background**: frames, titles, headers, pictures,
drawn in text, in 16 colours, from a DOS-style font with all 256 characters of the PC's
code page 437 (lines, blocks, shades, symbols).

Scripts lay the panes out, draw the background, and write to the panes. With no layout,
or a broken one, the screen is one full-screen log pane, which looks like today's.

## 2. The split

C++ keeps what moves pixels and what must work without Lua; Lua decides what is shown.

| C++ (`src/core/console.*`, new) | Lua (`src/lua/screen.lua`, new) |
|---|---|
| the cell buffer, the off-screen pixels, the renderer | the layout: which panes, where, what kind |
| the pane table and its checks | pane objects: `print`, `set`, `clear`, `title` |
| each log pane's ring of lines, scrolling, the flood path | status helpers (a labelled value, a toggle, a bar) |
| the log's way in, from any core | the layout setting in `minidexed.lua`, its schema |
| the default layout and the fallbacks | frames, titles, boxes and lines with their joins |
| the font (its own, code page 437, compiled in) | colours by name, the palette |
| | pictures converted from ANSI art (off the Pi, by a tool) |

Lua never draws pixels and never scrolls: a scroll done in Lua means redrawing every cell
of the pane (about 2.5 ms for a half-screen pane, against about 0.4 ms to move its
pixels), and the log pane must keep scrolling when Lua has stopped.

Three rules over everything else (decided):

- **The audio has absolute priority.** The screen gives way, never the sound. Stage 1
  showed why this needs care: the audio cores share RAM bandwidth with whatever moves
  pixels, and big copies took the worst audio chunk at 32 TGs from 49% to 117% of its
  time (§9). So RAM bandwidth is managed as well as core 0's time: the screen moves at
  most a set number of bytes a frame, by CPU and DMA together, and a frame that would
  go over waits for the next. The limit is a setting, and its default comes from
  stage 2's measurements (the most that leaves `load.sh` at 32 TGs where it is with no
  screen). If the audio is ever short of time (the CPU guard sees chunks near their
  budget), the screen drops to fewer frames a second before the guard takes voices.
- **The screen can be switched off completely.** With `screen.enabled = false` there is
  no framebuffer, no frame clock, no drawing and no copying (§3.10). The audio's load
  and the boot time are then the same as with no monitor today, within what the
  measurements can tell apart. A stage-7 test checks it.
- **As simple as it can be.** Where two designs both meet the first two rules, the
  simpler wins, even at some cost in core 0's time. Stage 2's first step (§5) chooses
  the way pixels reach the screen on that basis.

## 3. The C++ side

### 3.1 The cell buffer

- One cell: a character byte (§3.7) and a 16-bit attribute: the foreground's palette
  place in the low byte and the background's in the high, from a 256-colour palette
  (16-colour, 8-bit at first; 256 since stage 8a, notes/hdmi-menu.md §8). Bold is a
  bright colour and inverse swaps the two; both are Lua's business, not more bits.
- The screen is fixed at 1920×1080 (decided): the console asks the framebuffer for
  it in code, not from `width=`/`height=` in `cmdline.txt`, so a layout's cells mean the
  same on every monitor (a monitor that prefers another mode scales it).
- The font is the console's own, not Circle's (§3.7), slightly smaller than Circle's
  12×22, chosen at build time. The default is Terminus 10×18 (decided), which divides
  1080p exactly: **192×60 cells**, every pixel used. Another face can be picked by eye
  later (stage 2); the grid follows from the font (a 9×16 one would give 213×67). The
  buffer is a static array sized from the font's constants: 23 KB at 10×18, at most
  about 29 KB. Layouts are in cells, so they mean the same on
  every monitor; scripts that want to fit any font use `screen.size()`.
- The cell buffer is the truth. The off-screen pixels are kept in step with it; the
  screen is a copy of the off-screen pixels' changed rows.
- Dirty tracking: a changed column range per cell row. A row's dirty range is drawn and
  its pixel rows (the font's height) copied to the screen as one area.
- Every write compares first: a cell whose character and attribute are unchanged is not
  marked dirty. So writing the same thing again costs a compare and draws nothing, and a
  script may redraw a status line every tick without thinking about it.
- An owner map, one byte a cell (8 KB), says which pane a cell belongs to, or the
  background. It is built when a layout is set.

### 3.2 The renderer: a fixed frame rate and a budget

The screen is drawn in frames at a fixed rate, 30 a second by default (decided), paced by
a timer in C++. No vsync and no interrupt (decided): drawing in an interrupt would hold
up USB and serial MIDI on core 0 for milliseconds, and waiting for vsync (a mailbox call
on the Pi 4) blocks the caller for up to a refresh. Tearing is accepted: on a text
screen it only shows as a split line for one refresh while a pane scrolls.

**The frame clock.**

- It runs in the main loop on core 0, where `mScreen.Update ()` runs now, and replaces
  it. Each pass of the loop asks whether a frame is due: one read of the system timer,
  so passes with no frame due cost nothing.
- Frames are due at fixed times (`next += period`), not one period after the last frame
  ends, so the rate does not drift with whatever else the loop did.
- A frame that comes late is drawn once, as soon as the loop gets to it, and the clock
  moves on to the next due time after now. Missed frames are skipped, never made up, so
  a long stall is never followed by a burst of frames. Late and skipped frames are
  counted (`md_screen_stats`).
- What a frame draws is up to C++ alone: the cell buffer, the panes' pending scrolls
  and dirty ranges, the log ring. Lua only changes cells and queues lines, which costs
  next to nothing and draws nothing. A script printing in a tight loop changes no more
  than what the next frame shows.
- **Lua's timing.** A long Lua tick can delay a frame, since both run on core 0.
  - The delay is bounded by the Lua watchdog's own limits (`StartWatchdog`'s late and
    stop times), so the screen falls behind by at most that long.
  - When Lua has stopped, the frames go on as usual, since the loop goes on.
  - C++ work known to take long, such as reading a bank or a performance from the SD
    card, can call the frame check itself between its steps (`Console::Poll`, which
    draws only when a frame is due). This is to be added where stage 1's measurements
    show a gap, not everywhere.

**The budget.**

- Each frame has a budget in microseconds (default 4 ms, about an eighth of a 30 Hz
  frame), checked between units of work. The units are a pane's scroll (its pixel move
  and copy), a cell row's dirty range (drawn and copied), and a pane's redraw from its
  ring.
- What is left when the budget runs out stays dirty and is drawn in the next frame.
  Heavy changes, such as a new layout, a full redraw or several panes flooding at once,
  are spread over a few frames. A frame never runs past its budget by more than one
  unit, and a unit is at most one pane's scroll.
- **Order.** A frame does pending scrolls first, then log panes' new rows, then text
  panes' dirty rows. Panes are taken round-robin, starting one pane further on each
  frame, so a flooding pane cannot starve the others.
- **No half-drawn scroll.** A pane's scroll is done whole in one frame: its pixels are
  moved, its new rows drawn, and its area copied together. The screen never shows a
  pane with its top scrolled and its bottom not.
- The rate and the budget are settings (`screen.fps`, `screen.budget_us`, §4),
  changeable at runtime. The frame clock just takes the new period from the next frame.
  Defaults and their bounds are to be set from stage 1's measurements (fps from 1 to 60
  at most).

**Drawing.**

- Draws a glyph from the console's font (§3.7) into the off-screen pixels (180 pixels at
  10×18, about 0.4 µs), then
  copies the dirty rows' area to the framebuffer (`CDisplay::SetArea`, as Circle's
  terminal does).
- Reuses Circle's `CBcmFrameBuffer`/`CDisplay`; replaces `CTerminalDevice` and
  `CCharGenerator`. 16-bit colour, as now (`DEPTH`).

### 3.3 Panes

- A pane, to C++: a rectangle of cells it writes into (its content), a kind (`log` or
  `text`), its normal attribute, and for a log pane a filter and the attributes for each
  severity. Frames and titles are not part of a pane in C++: Lua draws them in the
  background around it (§4.2).
- Panes' contents do not overlap: checked when a layout is set, and a layout that fails
  is refused whole (the old one stays). No z-order, no clipping between panes.
- Every cell outside the panes is the background. Pane 0 is the background, so the same
  natives write to either.
- Text past a pane's width is cut, not wrapped, in text panes; log panes wrap (a setting
  per pane).
- At most a fixed number of panes (16, say): a table, no allocation after start-up.

### 3.4 Scrolling (log panes)

- Each log pane keeps a ring of its recent lines (its scrollback; a size per pane, from
  a shared pool). The ring lets a pane be redrawn after a new layout, and paged back.
- A new line counts one pending scroll. The next frame applies the pending scrolls as one
  move of n lines: the pane's cells up n rows, its pixels up n font heights (a `memmove` per
  pixel row, inside the pane's columns), the new rows drawn, the pane's area copied once.
- So a pane scrolls at most once a frame (30 a second by default), with no cap of its
  own. A script printing in a tight loop costs one move per frame.
- Flooding: if more lines came than the pane has rows since its last scroll, the move
  is skipped and the pane is redrawn from its ring (only its last rows are seen anyway).
- If the budget runs out before a pane's scroll, its pending count keeps growing until a
  later frame takes it. One move then covers them all, or a redraw if it has passed the
  pane's height.

### 3.5 The log's way in

Log lines are coloured by severity (decided): errors red, warnings yellow, notices the
pane's normal colour, debug dim; the time and source in a dim colour before the text.
The attribute is set once, when the line comes in, so it costs nothing at draw time.

- Circle's logger stays as it is (its own 16 KB ring, `md_log_read`, the telnet
  console, syslog). Its target becomes a small device that splits each line into its
  time, source and text and puts it into a ring of log lines; the write path is
  spinlocked, as `CWriteBufferDevice`'s is now, because lines come from every core
  (a `LOGWARN` on an audio core).
- Only core 0 reads that ring, in the renderer's pass, and hands each line to the log
  panes whose filters take it. The audio cores never touch the cell buffer or a pane.

### 3.6 Panics and failure

- The panic handler (`CKernel::PanicHandler`) skips the panes: it draws the message
  straight into the framebuffer over the whole screen (the off-screen pixels may be
  mid-change), so a crash always shows.
- If Lua stops or fails: its panes keep what they show, the log panes keep scrolling, the
  fault LED does as now. A reset (MIDI or the button) clears the layout back to the
  default before Lua starts again (`CScreenConsole::Reset`, from `CKernel::Reset`: the
  default layout and the palette's own colours; then `screen.configure` applies the
  settings). If Lua cannot start at all, the log fills the screen.
- A panic while the panic's drawing runs (a fault in the console itself) draws nothing
  more (`m_bInPanic`). A panic in the middle of `PushLine` would wait on the log's
  lock for ever: not guarded (it would need a fault inside a few lines of copying).
- No screen (`mbScreenAvailable` false, a Pi with nothing on HDMI): every call is a
  cheap no-op, so scripts need not check.

### 3.7 The font and the colours

Circle's fonts will not do: `Font12x22` has only printable ASCII (0x21 to 0x7E), and the
others are Latin-1, with no line or block characters. The console draws every glyph
itself (§3.2) and does not need Circle's `CCharGenerator`, so it carries a font of its
own:

- **All 256 characters of code page 437**, in their DOS places: the line characters
  (single, double, mixed), blocks, shades, the symbols below 0x20 (`☺ ♥ ♦ ↑ ↓ → ← ▲ ▼`),
  accented letters, Greek. A cell's byte is the glyph's index, so ANSI art's bytes are
  drawn as they are, and anything in the PC's character set can be shown.
- **Compiled in**, as a C array of bitmaps (256 glyphs × 18 rows × 2 bytes is 9 KB). A
  tool, `tools/psf2c.py`, makes it from a PSF console font (PSF only; BDF not done). It uses the font's
  Unicode table to put each glyph in its code page 437 place, and reports any it lacks.
- **Line characters join.** The tool checks that the line and block glyphs reach the
  cell's edges, so frames have no gaps.
  - (Not done, as Terminus is 10 wide: for a 9-pixel-wide VGA font, the VGA rule, column
    9 repeating column 8 for 0xC0 to 0xDF.)
- **The face: Terminus 10×18 by default (decided), others to be compared by eye.** The licence must suit GPL-3, which
  rules out the Linux kernel's own VGA font (GPL-2 only). Candidates:

  | Font | Cell | Grid at 1080p | Look | Licence |
  |---|---|---|---|---|
  | Terminus 10×20 | 10×20 | 192×54 | clean, very readable | OFL 1.1 |
  | **Terminus 10×18 (the default)** | 10×18 | 192×60, exact | the same, denser | OFL 1.1 |
  | IBM VGA 9×16 (int10h's Ultimate Oldschool PC Font Pack, Px437) | 9×16 | 213×67 | real DOS | CC BY-SA 4.0 |
  | a larger DOS-era face from the same pack, if one is near 10×20 | to check | | DOS | CC BY-SA 4.0 |

  Terminus is in `/usr/share/consolefonts` already (`Uni2-Terminus20x10.psf.gz` and so
  on). Stage 2 starts with 10×18. The sources are FullGreek-, Uni3- and Uni2-Terminus18x10,
  in that order: Uni2 and Uni3 map the double lines onto their single ones, so a font
  with its own must come first (`psf2c.py` warns of double lines drawn single). Screendumps of the others on the Pi can change it
  later, at the cost of rebuilding the font (one tool run).
- **Glyphs drawn from rules, as a fallback.** If the chosen face lacks a line, block or
  shade glyph, the tool makes it from rules (four arms, each none, single or double;
  dither patterns for shades) at the font's size. A byte with no glyph at all is drawn as
  a dim placeholder box, so it shows rather than vanishes.
- **A font from the SD card** (`screen.font = "fonts/x.psf"`, read at boot) is possible
  later (§7). The compiled-in font stays as the fallback, and the buffer is already sized
  for the smallest cell allowed.
- **Colours:** a 256-entry palette of RGB values: first the 16 in ANSI order (black,
  red, green, yellow, blue, magenta, cyan, white, then the eight bright ones), as the
  VGA colours, so ANSI art looks as it was drawn; then xterm's 6×6×6 cube and 24 greys
  (`38;5;n`). Lua can change any entry; that redraws every cell, spread over frames by
  the budget. `screen.define(name, rgb)` gives a script's colour a place of its own,
  from 255 down.

### 3.8 What never needs redrawing

There is no lock: nothing needs one. Frames, titles and headers are drawn once and never
touched again, because:

- every write compares first (§3.1), so only real changes are drawn;
- a pane's writes, clears and scrolls are clipped to its content, and a scroll moves only
  the content's pixel columns, so a frame around a pane is never moved or overwritten;
- a background write skips cells the owner map gives to a pane, so the background cannot
  scribble over a log pane either;
- a full redraw (a palette change, a new layout) redraws from the cell buffer, without
  Lua.

So a script draws its frames when it sets a layout, and if it draws them again, unchanged,
it costs only the compares.

### 3.9 Natives (`luaapi.h`)

Plain C, as the others:

- `md_screen_size`.
- `md_screen_layout`: a packed table of content rectangles, kinds, attributes and
  filters (`md_pane_spec`, in `core/screeninfo.h`). It returns 0 or a reason.
  `md_screen_layout (NULL, 0)` is the empty layout: no panes.
- `md_pane_put (pane, col, row, chars, attrs)`: raw bytes at a place. `attrs` is one
  attribute for the whole run, or a string of attribute bytes, one per character, for
  pictures. Clipped to the pane, or for pane 0 to the background. This one native
  serves text, boxes and pictures.
- `md_pane_read (pane, col, row, n)`: the characters and attributes there, for joining
  lines (§4.2) and for tests.
- `md_pane_print (pane, text, attr)`: a line into a log pane.
- `md_pane_clear (pane, attr)`.
- `md_pane_scroll (pane, n)`: page back and forth.
- `md_screen_palette (index, rgb)`.
- `md_screen_stats` (`md_screen_info`: frames drawn, late and skipped; cells drawn,
  scrolls, redraws; the worst frame and the total in µs (`worst_us`, `total_us`); frames
  that ran out of budget; copies and those lost). The console times itself: the main
  loop's own times (`md_loop_stats`: passes, the worst of the synth's and Lua's parts)
  no longer have the screen's. The console's `stats` command shows both, the screen on
  a `screen:` line.
- For tests only (`native.test`): `md_test_screen_hash` (a hash of the cell buffer), and the
  `md_test_screen_*` natives.
- `md_screen_rate (fps, budget_us)`: sets the frame clock and the budget. `screen.lua`
  sets them from `screen.fps` and `screen.budget_us`; C++ keeps no setting of its own.
- `md_screen_log_colours`: the log lines' colours by severity (`screen.LogColours`).
- `md_screen_freeze (ms)`: hold what the framebuffer shows for that long, once the
  frames have drawn all of it within their budget; what changes behind it shows when it
  ends (`screen.splash`).
- `md_screen_fade (fade_ms, hold_ms, ease, white_ms)`: the boot splash's fade in from white
  (after white_ms all white, for a monitor slow to show the signal), at
  boot only, before the console's first frame (it returns 0 after that;
  `md_test_screen_boot` opens the window again for a test).

### 3.10 Switching the screen off

- A setting, `screen.enabled` (default `true`). False means nothing of the screen
  runs:
  - no framebuffer is asked for, so the firmware gives the display nothing to read out;
  - no frame clock check in the main loop (one flag tested, as `mbScreenAvailable` is
    now);
  - no glyphs, no cell writes, no DMA. Every native is a no-op returning at once, so
    scripts need not check.
  - The log still goes to its other places (Circle's ring for `md_log_read`, telnet,
    syslog). The console's ring of log lines is not fed.
- **The order of the boot changes** for it. Today the framebuffer is made in
  `CStdlibAppScreen::Initialize`, before the settings are read. In the console's boot:
  - the logger starts first, into the console's ring, which needs no screen;
  - the settings are read;
  - only then, if `screen.enabled`, is the framebuffer made and the console started. The
    lines logged before that are in the ring and are drawn at its first frame.

  Making a framebuffer took about 1 ms at boot in stage 1 (boot marks `kernel` to
  `screen`), so the move costs nothing either way.
- A change of `screen.enabled` at runtime takes effect at the next boot. Switching the
  framebuffer on and off while running is not worth its edge cases.
- `config.txt` stays as it is: the firmware reads it. Leaving out `hdmi_force_hotplug`
  is not needed to switch the screen off; the setting does it.
- **Tested (stage 7):** with `screen.enabled = false`, a monitor plugged in and
  `hdmi_force_hotplug=1`:
  - `load.sh` at 32 TGs gives the same worst chunks as the no-screen baseline in §9.3
    (49 to 50% with all notes on), within run-to-run spread (about 3%);
  - the boot marks up to `performance applied` are within 5 ms of the baseline's;
  - the main loop's passes a second are within 2% of the baseline's.

## 4. The Lua side

### 4.1 Panes, text and colours

- `screen.lua`: `screen.layout{ ... }`, pane objects (`pane:print(text, fg, bg, key)`,
  `pane:put(col, row, text, fg, bg)`, `pane:clear()`, a log pane's `pane:page(pages)` and
  `pane:back()`), status helpers (`pane:field(row, label, value)`, a toggle, a bar).
  `screen.lua`'s header is the full API.
- **Colours.** They are given by name (`"red"`, `"bright_cyan"`, also `"grey"` and
  `"dim"`) or by the palette's place, 0 to 255 (`screen.PaletteSize`, C++'s
  `CScreenConsole::Colours`): the 16 named, then xterm's 256-colour set. A script can
  name colours of its own by RGB (`screen.define(name, 0xRRGGBB)`: a place taken from 255
  down). `screen.attr(fg, bg)` packs two into a cell's attribute, `fg + 256 * bg` (two
  bytes), and `screen.palette(name_or_place, 0xRRGGBB)` changes a place's RGB.
  - Runs of different colours on one line go as a list:
    `pane:put(1, 3, { "Vol ", "dim", "100", "bright_white" })`, which becomes one
    `md_pane_put` per run.
- **Strings are UTF-8 in scripts.** `screen.lua` maps every character code page 437
  has (`┌─┐│└┘├┤┬┴┼`, the double ones, `█▀▄▌▐░▒▓`, `é`, `→`, `♪`) to its cell byte, from a
  table made by the same tool as the font. So a script can be written with the box in
  it and read as it will look. Characters the code page lacks become the placeholder.
  `screen.raw` skips the mapping, for bytes already in cell form (pictures, §4.3).

### 4.2 The background: boxes, lines, titles

- `screen.box(x, y, w, h, { style = "single"|"double"|"none", fg, bg, fill, title,
  align })`, `screen.hline(x, y, w, style)`, `screen.vline(x, y, h, style)`,
  `screen.text(x, y, text, fg, bg)`. These all write to pane 0, the background.
- **Joins.** A line drawn across or onto another line merges with it. The cell's
  existing character is read (`md_pane_read`), the arms are added, and the character
  with the result is written, so `├ ┬ ┼ ╦` and the like come out without the script
  naming them.
  - Code page 437 has no glyph for some mixes of single and double on one cell; those
    take the nearest.
  - The arms of each box-drawing character are `cp437.arms` (written by
    `tools/cp437.py`, with the font's table); `screen.lua` builds the reverse table,
    the nearest for each mix code page 437 lacks, once at load. Boxes are drawn seldom.
- **Frames around panes.** A pane in a layout can have `border` (a style) and `title`.
  `screen.layout` then:
  - takes the pane's rectangle as the outside of the frame and gives C++ the inside as
    the content;
  - draws the frames, in order, with joins;
  - writes each title into its frame's top row.

  Neighbouring panes may share a frame line: their outer rectangles may overlap on
  frame cells, and the shared line gets its joins (`┬`, `┴`). Their contents still may
  not overlap; C++ checks that.
- A new layout clears the background, then draws the frames. Anything else a script drew
  there (headers, pictures) it draws again in its layout hook, so the screen always
  matches the layout and a reset can rebuild it.

### 4.3 Pictures from ANSI art

There is no ANSI interpreter on the Pi (decided). ANSI art is converted off the Pi:

- **`tools/ansi2lua.py`** reads an `.ans` file and writes a Lua data file:
  `return { w = 80, h = 25, rows = { { "chars", "attrs" }, ... } }`. Both strings are
  raw bytes, escaped (`"\xC4"`), one row each.
  - It handles code page 437 bytes, the colour codes (SGR 0, 1, 5, 30 to 37, 40 to 47,
    90 to 97, 100 to 107), cursor moves (A, B, C, D, H), CR, LF, and the wrap at 80
    columns.
  - It strips the SAUCE record, and can treat blink as a bright background (iCE
    colours), as art packs expect.
  - The bytes go through unchanged, since the font has all 256 places.
  - It can also take UTF-8 ANSI (as from a modern terminal), mapped back to code page
    437.
- **On the Pi:** `screen.blit(pane_or_nil, x, y, art)` puts each row with one
  `md_pane_put` (chars and attrs strings together), clipped as any write. A full
  80×25 picture is 25 calls and about 4 KB of strings.
- The data file is loaded as any data file (`datafile.lua`), from the SD card or sent by
  SysEx, so pictures need no new path.

### 4.4 The setting

- A setting in `minidexed.lua`, for instance:

  ```lua
  screen = {
    fps = 30,           -- frames a second
    budget_us = 4000,   -- the most a frame may spend drawing
    panes = {
      { name = "log",    kind = "log",  x = 0,  y = 0,  w = 100, h = 49,
        border = "double", title = "Log" },
      { name = "lua",    kind = "log",  x = 99, y = 0,  w = 61,  h = 30,
        border = "double", title = "Lua", source = "lua", wrap = true, source_width = 0 },
      { name = "status", kind = "text", x = 99, y = 29, w = 61,  h = 20,
        border = "single", title = "Status", fg = "bright_white", bg = "blue" },
    },
  },
  ```

  with its rows in `configschema.lua`, `tools/schema.json` and `docs/configuring.md`, as
  every setting has. A log pane also takes `level` and `source` (its filter), `wrap`
  (false cuts long lines; default true) and `source_width` (the columns of each line's
  source, so the text lines up and wrapped rows start under it; 0: the source as long as
  it is; default `screen.SourceWidth`, 12). `screen.lua`'s header lists every field.
- A script's layout (`screen.layout(panes)`) is the script's: it goes when the script
  does. `screen.layout()` (or nil) puts the setting's back, as the setting's; panels use
  it when they stop. A change to `screen.panes` (or the margins) while a script's layout
  is shown waits: the setting's layout comes back, as it is then, when the script goes.
- Hooks: a script gets its panes by name (`screen.pane("status")`); the menu could mirror
  the LCD into a pane later (§7).
  (The three frames share their lines: x = 99 and y = 29 are the shared columns and row.)
- Errors in a script's screen calls are caught as every hook's are: the pane keeps what it
  had.

## 5. Stages

Each stage is tested and committed on its own, as usual.

1. **Measure today's screen.** On the Pi 4, at 1080p: the main loop's time spent in
   `mScreen.Update ()` with a busy log, and `tests/hw/load.sh` at 32 TGs with and without
   the log scrolling flat out. This is the baseline the new console must match or beat.
   Also, to set the frame budget's default and bounds: the time to copy a full-width
   cell row and a half-screen pane to the framebuffer; and the main
   loop's longest gaps (a Lua tick, a bank or performance load), to see where
   `Console::Poll` is needed.
2. **First, choose how pixels reach the screen**, by measuring the audio while the screen
   moves pixels. On the Pi 4 at 1080p, `load.sh` at 32 TGs while a test native copies:
   - the whole frame by DMA, 30 times a second, started without waiting, at DMA burst
     lengths 1, 2 and 4 (and Pi 4's DMA4 channels, if Circle makes them easy);
   - the same at 15 frames a second, and a half-screen area at 30;
   - for comparison, the same copies by the CPU.

   Each is compared with the no-screen baseline (§9.3: 49% with all notes on).
   - If a full-frame DMA copy every frame leaves the audio within the spread (about
     3%), the design is the simple one: the CPU draws into an off-screen buffer, scrolls
     included, and the DMA copies the whole buffer out each frame (only when something
     changed).
   - Otherwise it is the other one: only what changed is copied, and scrolls are DMA
     moves inside the framebuffer (§9.4).

   Either way, these measurements set the RAM limit's default (§2): the bytes a frame
   that keep the audio at its baseline. The choice and its numbers go into §9 before the
   console is built.

   **Then the console with one pane.** The cell buffer, the frame clock and the budget,
   the renderer, `tools/psf2c.py` and the font, the palette, the log's way in, one
   full-screen log pane; `CTerminalDevice` out. It must look like today's screen.
   QEMU tests: the cell hash after a fixed log; a QEMU `screendump` by eye once, of the
   log and of a chart of every glyph in every colour; the frame count over a fixed time
   (within one frame of fps × seconds), and skipped frames after a stall made on
   purpose. On the Pi: the candidate fonts shown to the user, who picks one.
   Also `screen.enabled` and the boot order (§3.10), so that every later stage keeps
   the off switch working.
3. **Panes and scrolling.** The pane table, the checks, log rings, coalesced scrolling,
   the flood path, filters by source and severity, text panes. QEMU tests: layouts
   refused and accepted, the hash after prints, a flood, wrapping and cutting; the
   background's writes skipping pane cells, a pane's never leaving its content; a change
   bigger than the budget drawn over several frames and ending at the same hash as one
   drawn at once.
4. **The Lua API and the setting.** `screen.lua` (panes, colours, UTF-8 mapping, boxes
   and joins, frames and titles, `blit`), the natives, the schema, the docs, a demo
   layout in `src/config/`. QEMU tests through Lua, as `configlua` does: the hash after a
   framed layout with shared lines; joins checked cell by cell; a status line written
   again unchanged drawing nothing (`md_screen_stats`).
5. **ANSI pictures.** `tools/ansi2lua.py` with host tests (a few small `.ans` files made
   for the tests: colours, cursor moves, wrap, SAUCE, iCE). A converted picture blitted
   in QEMU, hashed, and looked at once by `screendump`.
6. **Robustness.** Lua stopped, a reset, a panic, a script printing without end, bad
   layouts; the fuzz test given the new natives (`run-fuzzapi.sh`, now `run-fuzz.sh api`).
7. **Hardware.** On the Pi 4 with a monitor: the look (by eye: the user), the worst
   frame against the budget, the frame rate held steady under load,
   `load.sh` at 32 TGs while two log panes scroll flat out, which must stay within the
   spread of the no-screen baseline. With the screen switched off, the tests of §3.10:
   load, boot time and loop rate as with no screen.
   Pi 5's framebuffer checked too, if one is to hand.

8. **The menu on the screen** (asked for 2026-12-19, after stage 4; the user will give
   a sample layout for the UI when this stage starts). The menu's own structure, exactly
   as the LCD has it (`menu.lua`), drawn in panes, with the LCD updated in step with it:
   - **One input widget for every value**, after the patch editor's unified slider and
     switch model (`patch_editor/site/js/ui/slider.js`): arrows a step, Ctrl ten,
     Shift finer; Home and End the ends; Backspace the default; choices and toggles as
     the editor has them.
   - **Keys:** the cursor keys move, Enter selects, Escape goes back; Ctrl-Z and Ctrl-Y
     undo and redo. The rotary encoders work as always.
   - **Every other key stays the PC keyboard's notes** (`pckeyboard.lua`'s keyjamming),
     except where text is needed (entry, search) and that widget has the focus.

Size: about 500 lines of C++, 400 of Lua and 300 of Python, plus tests and the font.

## 6. Costs

(Estimates from before stage 1; §9 has the measured numbers, which change some of
them.)

- **Audio:** none of the audio cores' time; they share only memory bandwidth. Copying
  changed rows is tens of KB a frame; a full 1080p redraw is about 4 MB. The display
  reading out the framebuffer costs nothing measurable (§9). Big copies do cost the audio
  cores (§9), so the budget limits them.
- **Core 0** (Lua, MIDI, menus): a status pane is cheap (ten lines at 10 Hz, about 1 ms a
  second). A scroll of a half-width, full-height pane by the CPU is about 6 ms (§9: 2.5
  to move the pixels, 3.5 to copy them to the framebuffer), more than the budget, hence
  §9's proposal to have DMA do it. Whatever happens, a
  frame spends at most its budget (4 ms by default, about 12% of core 0 at 30 Hz in the
  worst case, and next to nothing when nothing changes). (A lower resolution would cut
  every cost by 2 to 3 times; 1080p is kept for the space, and the frame budget does the
  rest.)
- **Memory:** the cell buffer and owner map (up to about 43 KB), the font (about
  10 KB), the off-screen pixels (4 MB at 1080p, as Circle's terminal has now; none if
  §9's proposal is taken), the log rings (a pool of, say, 64 KB).

## 7. Later, not in this plan

- (The menu on HDMI, the other half of upstream #1049, is now stage 8.)
- A font from the SD card (a PSF file, `screen.font`), checked at boot, with the
  compiled-in one as the fallback; or a pane in large type (its text drawn doubled, over
  twice the cells).
- Paging a log pane back from the PC keyboard.

## 8. Open questions

- The font's face (§3.7): Terminus 10×18 to start with; the others compared by eye on
  the Pi later.
- Whether `print` from a script goes to the system log as now (and so to every log pane
  that takes `lua`), or to a pane only when the script names one. The plan keeps both:
  `print` as now, `pane:print` to the pane only.

## 9. Stage 1: today's screen, measured

On the Pi 4 (1500 MHz), 19 December 2026, with the kernel of `main` plus the stage 1
tools:

- `md_screen_stats`: the main loop's passes, and the worst time of each part (synth,
  Lua, the screen's update) (now `md_loop_stats`);
- `md_test_screen_copy`: copy costs;
- `tests/hw/screenbench.lua`, which runs both;
- `load.sh -F` (a log line every 10 ms) and `-L` (the log off).

The Pi had no monitor. `hdmi_force_hotplug=1`, `hdmi_group=1`, `hdmi_mode=16` in
`config.txt` gave it a 1080p framebuffer all the same. `disable_overscan=1` was needed
too: the card had `disable_overscan=0`, and the framebuffer came out at 1824×984. The
card's own `config.txt` was put back afterwards.

### 9.1 Today's log goes to the screen synchronously

`logdev` defaults to `tty1`, which is the name of the unbuffered `CScreenDevice`. So the
logger writes straight to the screen, not to the `CWriteBufferDevice` in front of it, and
`mScreen.Update ()` in the main loop never has anything to do (1 µs at worst).

- Every log line is drawn, and at the bottom of the screen scrolled, by whoever logs it,
  on whatever core.
- A scroll is a memcpy of the whole 4 MB terminal buffer plus a full-screen copy to the
  framebuffer by DMA that is waited for: about **22 to 28 ms** each.
- With no monitor there is no framebuffer and the lines go nowhere, so this only bites
  with a screen attached. Then it bites hard: a `LOGWARN` on an audio core would stop
  that core for 25 ms.

### 9.2 Copy costs (`screenbench.copies`)

| What, 16-bit pixels | DMA, waited (Circle's `SetArea`) | CPU memcpy | DMA, started (core 0's time) |
|---|---|---|---|
| one cell row, 1920×18 | 313 µs | 92 µs | 4 µs |
| half pane, 960×1080 | 9.8 ms | 3.5 ms | 89 µs |
| whole screen | 18.7 ms | 7.3 ms | 174 µs |

| Moving pixels up a cell row in cached memory (a scroll) | |
|---|---|
| half pane, 960×1080 | 2.5 ms |
| whole screen | 3.3 ms |

- The CPU copies to the framebuffer at 570 to 750 MB/s.
- Circle's DMA (burst length 1, as `build.sh` sets it) manages only about 220 MB/s, but
  started without waiting it costs core 0 almost nothing.
- So a half-pane scroll the way the plan has it (move the off-screen pixels, then copy
  them out by the CPU) costs about 6 ms of core 0, over the 4 ms budget.

### 9.3 The main loop and the audio (32 TGs, 32 notes each, `load.sh`)

| Screen | Log | All notes on: longest chunk | Worst step | Lua tick, worst | Gap outside Lua, worst |
|---|---|---|---|---|---|
| none (the card as it was) | as usual | 1309 µs (49%) | 50% | 40 ms | 0.19 ms |
| 1080p | off (`-L`) | 1335 µs (50%) | 51% | 69 ms | 0.25 ms |
| 1080p | as usual | 2303 µs (86%) | 86% | 67 ms | 75 ms |
| 1080p | flooded (`-F`) | 2546 µs (95%) | **117%, OVER** | 172 ms | 74 ms |

- **Reading out the framebuffer costs the audio nothing:** with the screen on and the
  log off, every step is as without a screen. 1080p is affordable.
- **Scrolling costs a lot.** Even the few lines a test logs (its own, and the FTP
  server's) take the worst chunk from 49% to 86%: the 4 MB copies compete with the
  audio cores for memory. A flood makes a chunk late, which is heard as a click.
- The main loop stops for up to 75 ms whenever C++ logs, where it otherwise never stops
  for more than 0.25 ms. MIDI waits that long.
- In the idle run (`screenbench.run`), a pass of the loop took 22 ms at worst: the
  console's own lines, scrolled.

### 9.4 What this changes in the plan

- **Confirmed:** the log must never draw. It goes into a ring and only core 0 draws,
  within a budget (§3.5). That alone removes the 75 ms stops and the clicks.
- **Proposed: scroll and copy by DMA, started without waiting, and keep no off-screen
  pixels.**
  - A scroll becomes a DMA move of the pane's pixels up by a cell row, inside the
    framebuffer. The CPU then draws only the new rows, into a small cached row buffer,
    and copies them out (92 µs a full-width row).
  - Core 0's cost per scroll falls from about 6 ms to well under 1 ms, and the 4 MB
    buffer goes.
  - The DMA's own time (about 10 ms for a half pane at 220 MB/s) fits in a 33 ms frame.
    The next frame waits for it to finish before drawing that pane's new rows, so the
    new lines show one frame later.
  - Two things to settle in stage 2: whether the DMA engine can copy framebuffer to
    framebuffer with a stride on both sides (Circle's `SetupMemCopy2D` has one only for
    the destination, so it would need a control block of our own), and its burst length.
    Burst 1 is slow but should be the gentlest on the audio. `load.sh -F` decides.
- **Budget:** the 4 ms default stays, counted on core 0's time. RAM traffic has its own
  limit, in bytes a frame, by CPU and DMA together (§2), because it costs the audio
  cores memory time.
- **`config.txt`:** a release that uses HDMI wants `disable_overscan=1`, or a 1080p
  screen comes out smaller. The firmware reads that file, so it stays as it is. Only the
  setting is to be added, with `hdmi_force_hotplug` documented for a screen plugged in
  after boot.
- **An interim fix, if wanted before the console:** point the logger at the write buffer
  (`mScreen`) when `logdev` names the screen. The log would then draw only from the main
  loop, on core 0. It still stalls about 25 ms a line there, so the console is the real
  fix.

### 9.5 Stage 2, first step: DMA or CPU, and how much the audio minds

`md_test_screen_frame` copies a frame from cached memory to the framebuffer, and
`load.sh -L -D "KIND BURST FPS W H"` does it all through the load test, with the log off
so nothing else touches the screen. Pi 4, 1080p, 32 TGs, 19 December 2026.

**Speed, with nothing else running** (a whole 1080p frame, started without waiting; core
0's own time is a few µs in every case):

| Burst | Legacy DMA | DMA4 |
|---|---|---|
| 0 | 26.4 ms | 22.6 ms |
| 1 | 15.5 ms | 12.4 ms |
| 2 | 10.6 ms | 9.2 ms |
| 4 | 6.9 ms | 6.3 ms |
| 8 | **the Pi hangs** (the watchdog restarts it) | 3.7 ms |

**The audio**, the longest chunk of each step, against two baselines (screen on, log
off, no copies) run in the same session, one before and one after:

| Copies, 30 a second unless said | All notes on | Notes held, dattorro | Tank mod, low cut | Struck again | Tails |
|---|---|---|---|---|---|
| none (baseline, before) | 1395 | 1317 | 1096 | 1413 | 1105 |
| none (baseline, after) | 1374 | 1307 | 1082 | 1377 | 1092 |
| DMA4 burst 1, whole frame | 1396 | 1348 | 1108 | 1404 | 1145 |
| DMA4 burst 4, whole frame | 1390 | 1401 | 1144 | 1407 | 1137 |
| DMA4 burst 8, whole frame | 1352 | 1298 | 1122 | 1440 | 1154 |
| DMA4 burst 1, whole frame, 15 a second | 1399 | 1325 | 1110 | 1370 | 1150 |
| DMA4 burst 4, half the screen | 1391 | 1376 | 1117 | 1408 | 1151 |
| legacy DMA burst 1, whole frame | 1378 | 1362 | 1107 | 1377 | 1121 |
| legacy DMA burst 4, whole frame | **hung twice**, at the first step with notes | | | | |
| **CPU memcpy, whole frame** | 1442 | **1779** | 1284 | 1539 | 1313 |

(µs; the budget is 2666. The baselines differ from each other by up to 3%, which is the
spread.)

- **DMA costs the audio nothing measurable.** Every DMA4 case, and legacy DMA at burst
  1, stays within or very near the spread: a whole 1080p frame 30 times a second,
  about 125 MB/s, does not show. Frames went at the rate asked for, with one skipped in
  a few hundred (the Lua scheduler running late).
- **Copies by the CPU cost a lot:** up to 36% more on the worst step. Core 0 writing
  4 MB to the framebuffer 30 times a second competes with the audio cores for memory.
  So the CPU must not copy to the framebuffer in bulk.
- **Legacy DMA at long bursts hangs the system** (burst 8 on its own, burst 4 under the
  audio load). It shares its engine with the audio's own DMA. DMA4 is separate, and
  fine at every burst tried.

**The choice (the simple design):**

- The CPU draws into an off-screen buffer in cached memory.
- Each frame in which anything changed, one DMA4 copy, burst 4, sends the whole buffer
  to the framebuffer. It takes about 7 ms, and the next frame does not start a copy
  until the last one is done.
- No dirty rectangles in the framebuffer, no DMA moves inside it, no ordering between
  DMA and CPU beyond "wait for the last copy".
- Burst 4 rather than 8: as fast as needed, with room to spare, and further from what
  hung the legacy engine. It is one constant to change.

**What is left to watch:**

- **The CPU's own traffic.** Scrolling in the off-screen buffer is a `memmove` of up to
  4 MB in cached memory (3.3 ms for the whole screen). Memory this size does not fit in
  the cache, so it goes to RAM, as the CPU copies did.
  - Stage 2 runs `load.sh` while the new console scrolls flat out (`-F`), against the
    same baseline.
  - If that shows, the RAM limit (§2) caps the bytes the CPU moves each frame (a scroll
    then waits a frame), or the scroll moves to DMA4 as well (a copy within the
    off-screen buffer).
- **Writing back the cache.** Before each DMA copy, the lines the CPU changed must be
  written back from the cache to RAM. Only the changed rows are written back, so this
  is small, except after a scroll.
- **The default RAM limit.** It now governs the CPU's work only, since DMA copies do not
  show. It is set from the `-F` run.


### 9.6 Stage 2: the console with one pane, measured

The console (`core/screenconsole.cpp`) is the whole screen as one pane: the log's lines
reach it through a hook in Circle's logger (`src/patches/circle-log-lines.diff`), wait
in a ring of 64 lines, and are drawn at the frame clock's times. Circle's own screen
device is gone; nothing logs to the screen synchronously any more.

**First try: the scroll by the CPU, the copy out as one 1D DMA block.** `load.sh` at
32 TGs, the longest chunk of the worst steps:

| Kernel, run | All notes on | Notes held, dattorro | Struck again |
|---|---|---|---|
| screen off (`screen.enabled = false`) | 1338 (50%) | 1319 (49%) | 1329 (50%) |
| screen on, held (nothing drawn, `-c` hold) | 1337 (50%) | 1338 (50%) | 1339 (50%) |
| CPU `memmove` scroll, 1D copy, log off (`-L`) | 2208 (83%) | 2030 (76%) | 2013 (76%) |
| CPU `memmove` scroll, 1D copy, flood (`-F`) | 2479 (93%) | **3704 (139%)** | 2336 (88%) |
| DMA scroll, 1D blocks, log off | 2035 (76%) | 2023 (76%) | 2139 (80%) |
| **DMA scroll and copy, a block a pixel row, log off** | 1343 (50%) | 1342 (50%) | 1336 (50%) |
| **the same, flood** (two runs) | 1373, 1388 (52%) | 1370, 1390 (52%) | 1549, 1491 (58%, 56%) |
| the same, log off (second run) | 1329 (50%) | 1331 (50%) | 1409 (53%) |

- **A screen that is on and idle costs nothing**, and neither does one switched off.
- **One event is enough to set a step's worst chunk**: with the log off a step still has
  a few lines (2-6 scrolls), and each made a chunk late by ~700 µs.
- **The CPU's 4 MB `memmove`** was the first cost; it moved to DMA4, inside the
  off-screen buffer. The frame that scrolls draws nothing; the next one draws the new
  rows and copies out, before another scroll may start.
- **A single 4 MB DMA4 block hurts as much as the CPU did**; the same bytes as 1080 blocks
  of a pixel row (`SetupMemCopy2D`, as §9.5's test did) do not show. The engine
  presumably runs a long 1D block flat out and paces itself between 2D blocks. Every
  copy and scroll is now 2D.
- **The CPU's drawing is limited to 12 cell rows a frame** (830 KB): with 6, a flood of
  100 lines a second ran over it every frame. At 500 lines a second (`screenbench
  run(10, 5)`) the limit binds and rows that scroll off before their turn are never
  drawn; nobody reads 500 lines a second.
- **The cache**: a cell row is cleaned and invalidated before the CPU draws into it (a
  line the DMA wrote under the cache must not come back), and what was drawn is cleaned
  before any DMA reads it. The buffer is 64-byte aligned.

**The main loop** (`screenbench`, 500 lines a second for 10 s): the screen's share of
core 0 1.7% (6.5% with the CPU scroll), its worst frame 1.35 ms, no frame late or
skipped. Before (§9.1) each line stopped the loop for 22-28 ms.

**Boot**: the screen on adds 5 ms (the framebuffer); off, the `hdmi` boot step takes
0 ms and there is no framebuffer at all. Circle's screen device, gone, was the
`screen` step before.

**The RAM limit (§2)**, as it stands: the CPU draws at most 12 cell rows a frame and
moves no pixels; every other byte goes by DMA4 in pixel-row blocks. Neither shows in the
audio at a flood of 100 lines a second.

### 9.7 Stage 3: panes, measured

**What it is.** Up to 16 panes that may not overlap, set by `md_screen_layout`
(refused whole, with a reason, if they overlap, leave the screen, are empty or too
many). A log pane takes the log's lines at its level or above, from its sources ("a,b";
all if none), and lines printed to it (`md_pane_print`), wrapped or cut; it keeps
following the log, or is paged back over the last 256 lines (`md_pane_scroll`), and is
written again from them after a new layout. Text panes and the background (pane 0,
every cell no pane has) are written by `md_pane_put` and read by `md_pane_read`, cut
at their edges. `md_screen_palette` changes a colour.

**Scrolling.** Each log pane with new rows is one DMA move of its columns (the source
and destination strides of `circle-dma-source-stride.diff`); a frame's moves are
chained, each started from the last one's completion. DMA4 copies blocks at any byte
offset exactly (a pane at column 7 settles to the same pixels as the CPU draws).

**Tests** (`test screen`, QEMU and the Pi: the same hash): layouts refused and kept;
filters by source and severity; wrap and cut; prints; the background skipping panes;
writes cut at a pane's edge; two panes scrolling at once; paging back, lines arriving
while paged back, following again; a pane cleared; a palette change drawn over
several frames by the budget. After each step every cell's pixels are checked, in the
off-screen buffer and in the framebuffer.

**The audio** (`load.sh -F` at 32 TGs, a log line every 10 ms, longest chunk):

| Screen | Worst chunk |
|---|---|
| off | 50% |
| one pane, the whole screen (stage 2) | 52-56% |
| one pane 120x50 at column 7 | 51-55% |
| four panes, each taking every line (four moves a scroll) | 53-56% |

With four panes the frame's cell limit binds at every draw frame (about 2,600 new cells
a draw frame against 2,304): drawing runs behind while the flood lasts, and catches up
after it (open problem 1).

### 9.8 Stage 4: the Lua side

**What it is.** `src/lua/screen.lua` (its header lists the calls):
- **Layouts** from a list of panes (the setting `screen.panes` has the same form,
  applied at boot and at once when set). Lua checks the fields (unknown ones, colours,
  levels, kinds, frames under 3x3, two panes of a name) and C++ the places; a refused
  layout is logged and the old one stays. Without the setting the screen is C++'s one
  log pane, which Lua names `log`.
- **Frames and titles.** A framed pane's rectangle is the frame's outside; C++ gets the
  inside. Frames are drawn in the list's order, so where two share a line the later
  one's style wins (a single frame under a double one makes the shared line single
  below the join). Titles are written after all the frames.
- **Joins.** A line cell is read, its arms (up, down, left, right: none, single,
  double; from `cp437.lua`) merged with the new line's (the new one's where both have
  an arm), and the character with the result written. For the 40 mixes code page 437
  has no character for, the nearest is taken: adding or dropping an arm costs most,
  then a double made single, then a single made double (so a double line ending on a
  single one stays double: `║`, and `╟` where a single frame meets a double edge). The
  ends of `hline` and `vline` have only their inward arm, so a divider across a box
  gives `├ ┤`.
- **Text** is UTF-8, mapped to code page 437 in Lua (`screen.cells`; `screen.raw` skips
  it). The log's lines are mapped the same way in C++ (`CopyCells`, from
  `src/core/cp437.h`) as they enter the console: before this a UTF-8 `print` showed as
  mojibake. Control characters become spaces in both, so the symbols at 0x01-0x1F
  (`→`, `♪`) can be shown.
- **Panes' helpers:** `put` (text or runs of colours), `print`, `clear`, `page`,
  `read`, `field` (padded to the pane's width), `bar` (half cells), `toggle`;
  `screen.box`, `hline`, `vline`, `text` and `blit` on the background.
- **The hook `screen.layout`** runs after a layout's frames are drawn, and again (the
  background redrawn) whenever its handlers change, so a script's headers come back
  after a new layout and go when the script is unloaded.

**The font.** The screendumps showed double frames drawn single: Uni2-Terminus maps the
double lines onto its single glyphs, and it came first. The font is now made from
FullGreek-Terminus18x10 first; every glyph (doubles, the seven that were hollow boxes,
the triangles at 0x10 0x11 0x1E 0x1F, the dark shade) comes from Terminus, none from
rules.

**Tests.** `test screenlua` (QEMU): UTF-8 (lines, blocks, symbols, characters code
page 437 lacks, broken and cut sequences, control characters, raw bytes); colours; the
joins cell by cell (a box with a divider and a cross line, single into double, double
across single, a mix with no character); a framed layout sharing lines (the joins where
three frames meet, the titles, the panes inside their frames); a field written again
unchanged drawing no cells, and a changed one only its changed cells; runs, bars,
toggles, `blit`, a put cut at the edge; a log pane filtered by source with prints and a
UTF-8 log line; the hook added and removed; layouts refused by Lua and by C++; the
setting refused and applied, and the default again. `test examples` loads
`hdmistatus.lua`, checks its status pane, and that unloading it brings back the
setting's layout.

### 9.9 Stage 5: ANSI pictures

`tools/ansi2lua.py` converts `.ans` files to Lua data files of rows (characters,
attributes), as §4.3 planned, rendering as ansilove does: a character in the last
column moves the cursor to the next line, so a full line's CR LF leaves a blank one;
LF also returns to column 0. Bold makes the foreground bright; blink is ignored, or
with iCE colours (`--ice`, or the SAUCE's flag) makes the background bright. 256-colour
codes (`38;5;n`, and `38;2;r;g;b` to the nearest) map to xterm's 256 colours (since
stage 8a, §9.11). With `--utf8` a character that is one of
the PC's symbols below 0x20 (`♪` is 0x0D) is drawn, not taken for a control. It
imports `CP437` from `tools/cp437.py`, which `psf2c.py` shares (and which writes the
code page's Lua and C tables). (Since: a picture is
as wide as the columns it writes, its furthest character or erased line.)

On the Pi: `screen.picture(path)` loads one (`datafile.run`: data only), and
`screen.blit(pane, x, y, art, first)` draws it from row `first`, cut at the pane's
edges. `examples/pictures/banner.{ans,lua}` (80 x 8) goes on the card as
`SD:/pictures/` (`qemu/make-sd.sh`, `tools/package-release.sh`). (A file named
`minidexed.*` is ignored by git here: `.gitignore`'s `MiniDexed*`, with the checkout's
case-insensitive matching.)

Tests: `tests/host/ansi/ansi-test.sh` (pictures made in the test as bytes: colours,
cursor moves, the wrap, SAUCE with comments, iCE on and off, TAB, SUB, erasing,
UTF-8, 256 colours, an empty picture; each read back by LuaJIT; the command line).
`test screenlua` part 7: the banner loaded, blitted whole, from row 6, and cut at a
pane's edges, every cell compared with the file's, and the pixels checked.

### 9.10 Stage 6: robustness

**Found and fixed:**
- Places from Lua go to C++ as `unsigned`, and the FFI takes a number of 2^32 or more
  modulo 2^32: `pane:put(2^32, 0, "X")` drew at column 0. `screen.lua` now passes any
  place past 0xFFFF as 0xFFFF (off every pane), and a layout's places and sizes past
  0xFFFF are refused (`md_pane_spec` holds 16 bits: 65536 became 0 and was taken).
- Lines and boxes looped over their whole length: `screen.hline(0, 0, 2^40)` ran until
  the watchdog stopped it, and a filled box made a string of its width. They are now cut
  at the screen's edge; `pane:read` and `pane:bar` take at most 1,024 cells (a read of
  2^40 cells asked for 2^40 bytes).
- `pane:page` passed any value to C++ (a string threw the FFI's error, NaN became 0);
  it now takes whole numbers only. `md_pane_scroll` clamps the rows, so the pane's
  place plus them cannot overflow.
- A full reset left the old state's layout, colours and holding on the screen until
  the new state applied the setting, and the colours after it. `CScreenConsole::Reset`
  (also `md_screen_reset`, and `screen.reset()`: that and the setting's layout and rate)
  is called by `CKernel::Reset` before Lua starts again.
- A setting refused at boot left `screen.panes` empty while C++ had its default pane:
  the default layout is now applied in Lua too (warned of), so `screen.pane("log")`
  works.

**Tests:**
- `test screenrobust`: odd arguments to every call of `screen.lua` (far places,
  huge sizes, NaN, infinities, strings, tables): each returns or throws `screen.lua`'s
  own error within 50 ms, and far places draw nothing; 14 refused layouts keep the
  old one; the natives out of range (panes 17 and 99, 0xFFFFFFFF places, NULL text,
  the most and least scroll and rate). A panic's drawing (`md_test_screen_panic`: as
  the handler, without the halt) shows the panic line bright white on red, the
  framebuffer matching the cells. `screen.reset` and `md_screen_reset`: the default
  layout and the same pixels as before two colours were changed. A flood of 6,000 lines
  printed into two log panes (about 4,200 dropped between frames, in QEMU): the last
  line shown, every pixel right. Two mutations (the place clamp, the palette reset)
  were each caught.
- `tests/run-screenfault.sh` (in the suite): a script's layout, colours and rate, then
  a full reset, Lua stopped (an automatic reset) and the reset SysEx in safe mode: each
  time the setting's layout, rate and the same scene pixels as at the start. A script
  printing without end (the watchdog stops it after 1 s): frames are drawn after it. A
  task printing 40 lines a tick to the log and a pane for 2 s: notes sent during it
  play, a counting task runs, frames are drawn (QEMU: about 2,700 lines, 4,700
  dropped, 14 frames in 2.7 s).
- `tests/run-fuzzapi.sh` (now `run-fuzz.sh api`) gains `screen`: random layouts (good and bad fields, up to
  17 panes), every pane call, boxes, lines, pictures (good and damaged), colours, and
  the natives given any numbers (raw `md_pane_spec` bytes too). Seeds 1, 7 and 3 (60, 90
  and 40 s): no throws, no errors, every cell's pixels right after; about 300 screen
  calls a run, 40% refused by `screen.lua`'s checks.

### 9.11 Stage 8a: 256 colours

A cell's attribute is 16 bits (the foreground's palette place, then the background's),
and the palette has 256 places: the 16 VGA colours, then xterm's cube and greys
(`DefaultColour`). `md_pane_put` and `md_pane_read` take `uint16_t` attributes,
`md_pane_spec.attr` is 16 bits, `md_screen_palette` takes places 0-255. In Lua:
`screen.attr(fg, bg)` is `fg + 256 * bg`, colours are 0-255 or names, `screen.define`
gives an RGB a place (from 255 down; the same RGB shares one; `screen.reset` forgets
them), `pane:read` gives the attributes as a list of numbers, and a picture with
`colours = 256` has two attribute bytes a cell (else one, fg + 16 * bg, as before).
`tools/ansi2lua.py` keeps `38;5;n` and maps `38;2;r;g;b` to the nearest of xterm's
16-255, writing `colours = 256` only when a picture needs it (the banner is unchanged).

Equivalence: the screen tests' pixel hashes, logged before and after, are the same for
16-colour content (test screen: EE2547F2 and E9FC67EC; screenlua: 39EF253A with its new
256-colour picture left out, E31492CC; screenrobust: 2C0B6724, A9BBD957). Only the cell
hashes change (the attribute's layout). The cells take 4 bytes each (u8 + u16, padded):
46 KB for the screen, and as much again for the log panes' waiting rows.

### 9.12 Stage 8b: panels and widgets

`lua/panels.lua` (notes/hdmi-menu.md §7, §10a). A layout is a tree of splits (`cols`,
`rows`; each part a `size` or a `weight`, the cells left over going to the largest
shares, the first on a tie) and panels. Each panel has its own whole frame: the parts of
a split tile it exactly (`length` cells; the user, `hdmi-menu.md` §10.5), so no line is
shared and frames are drawn with no joins (`screen.box`'s `join = false`: a line a
write, nothing read back). (Until 54aeae0 neighbours shared a frame line, and a split
of `n` parts shared out `length + n - 1` cells.) A panel's widgets are placed down its
inside, cut where they no longer fit; a log takes the rest. Panes: a text pane for a
panel with a widget that changes, a log pane for its log; frames, titles, fixed labels
and a log's heading are drawn on the background by the `screen.layout` hook (so
`screen.redraw` makes them again, and they cost no pane). Another layout (a reset, a
script's `screen.layout`) is seen by the hook, and the panels stop.

Widgets are updated from one `sched.every` task at the screen's frame rate; each has
its rate (`every`, in ms), keeps what it showed, and writes only on a change. Activity
(a count that changed) and the VU meter's fall and peak hold are in ms too, by the time
that really passed (a stall counts as 1 s at most); `panels.update(frames)` steps them
by frames, so a test is deterministic. (Until the second review rates were in frames.)
A source's error shows `err` in the error colour and is reported (Problems); a widget
that fails or is slow is stopped until the next layout.

Costs (the demo layout: 7 panels, 9 panes, 2 VU meters, 16 channels): on the Pi,
`panels.show` 11.7 ms (with reading and compiling the demo from the card), a redraw
(frames, fills, titles, labels) 2.2 ms, a frame's updates 14 us. In QEMU, 99 ms, 48 ms
and 1 ms: the redraw is nearly all `screen.box`'s joins. test panels: 731424CF in QEMU
and on the Pi. With frames of their own (no joins), then the lined-up indicators: test
panels F26ADB76, the same in QEMU and on the Pi (2026-12-20, kernel hdmi-8e). The user's
layout (`examples/scripts/hdmilayout.lua`, 11 panels) on the Pi: loading and showing it
15-16 ms, a redraw 1.1-1.3 ms, a frame's updates 0.3 ms on average. The main loop's worst
Lua tick over 20 s: 1.4 ms without it, 2.2-3.9 ms with it (2-3 ms with the GC stopped:
the rest is the collector; the layout makes about 100 KB of garbage a second). Once,
just after its first load after a boot, 36 ms (the JIT warming up and the load's
garbage collected; a full collection of the 3-5 MB heap takes 31-35 ms). Reading the
measured CPU clock (`md_cpu_clock(0)`, the firmware) takes 1 ms: a widget reads it
(`cpuguard.clock()`, each reading its own getter) rarely.
