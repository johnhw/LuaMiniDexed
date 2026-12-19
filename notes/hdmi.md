# A paned text console on HDMI: the plan

Status: a plan (branch `hdmi`, December 2026). Nothing here is built yet.

## 1. In short

Today the HDMI screen is Circle's terminal and shows the log, nothing else
(`src/core/circle_stdlib_app.h`: the logger writes to a `CWriteBufferDevice` in front of
a `CScreenDevice`, drained by `mScreen.Update ()` in the kernel's main loop).

The aim is a screen split into **panes**:

- **log panes**, which scroll: the system log, or a filtered part of it (one source, such
  as `lua`, or a severity), or lines a script prints;
- **text panes**, updated in place: status lines, toggles, meters made of characters,
  later the menu.

Scripts lay the panes out and write to them. With no layout, or a broken one, the screen
is one full-screen log pane, which looks like today's.

## 2. The split

C++ keeps what moves pixels and what must work without Lua; Lua decides what is shown.

| C++ (`src/core/console.*`, new) | Lua (`src/lua/screen.lua`, new) |
|---|---|
| the cell buffer, the off-screen pixels, the renderer | the layout: which panes, where, what kind |
| the pane table and its checks | pane objects: `print`, `set`, `clear`, `title` |
| each log pane's ring of lines, scrolling, the flood path | status helpers (a labelled value, a toggle, a bar) |
| the log's way in, from any core | the layout setting in `minidexed.lua`, its schema |
| the default layout and the fallbacks | |

Lua never draws pixels and never scrolls: a scroll done in Lua means redrawing every cell
of the pane (about 2.5 ms for a half-screen pane, against about 0.4 ms to move its
pixels), and the log pane must keep scrolling when Lua has stopped.

## 3. The C++ side

### 3.1 The cell buffer

- One cell: a character byte and an attribute (foreground and background, 4 bits each
  from a 16-colour palette; inverse; bold as the bright colours). 4 bytes a cell.
- The screen is fixed at 1920×1080 (decided): the console asks the framebuffer for
  it in code, not from `width=`/`height=` in `cmdline.txt`, so a layout's cells mean the
  same on every monitor (a monitor that prefers another mode scales it).
- The font is fixed too (decided): Circle's `Font12x22`, readable on a monitor or TV a
  metre or two away (about 3.3 × 6.1 mm a glyph on a 24-inch screen). The buffer is
  fixed at **160×49 cells** (1920 of 1920 pixel columns, 1078 of 1080 rows), about 31 KB:
  a static array, its size a constant. A font setting (`8x16`, 240×67, for a desk
  monitor) can come later; nothing else would change but the constants.
- The cell buffer is the truth. The off-screen pixels are kept in step with it; the
  screen is a copy of the off-screen pixels' changed rows.
- Dirty tracking: a changed column range per cell row. A row's dirty range is drawn and
  its 22 pixel rows copied to the screen as one area.

### 3.2 The renderer

- Runs in the main loop on core 0, where `mScreen.Update ()` runs now, and replaces it.
- Has a budget per pass (a number of cells, or microseconds), so a big change is drawn
  over several passes and never holds up MIDI or Lua.
- Draws a glyph from Circle's font into the off-screen pixels (264 pixels, about 0.5 µs), then
  copies the dirty rows' area to the framebuffer (`CDisplay::SetArea`, as Circle's
  terminal does).
- Reuses Circle's `CBcmFrameBuffer`/`CDisplay` and `CCharGenerator`; replaces only
  `CTerminalDevice`. 16-bit colour, as now (`DEPTH`).

### 3.3 Panes

- A pane: a rectangle in cells, a kind (`log` or `text`), a title (drawn in its top
  border row, or none), its attributes, and for a log pane a filter.
- Panes do not overlap: checked when a layout is set, and a layout that fails is refused
  whole (the old one stays). No z-order, no clipping between panes.
- Text past a pane's width is cut, not wrapped, in text panes; log panes wrap (a setting
  per pane).
- At most a fixed number of panes (16, say): a table, no allocation after start-up.

### 3.4 Scrolling (log panes)

- Each log pane keeps a ring of its recent lines (its scrollback; a size per pane, from
  a shared pool). The ring lets a pane be redrawn after a new layout, and paged back.
- A new line counts one pending scroll. The renderer applies the pending scrolls as one
  move of n lines: the pane's cells up n rows, its pixels up 22·n rows (a `memmove` per
  pixel row, inside the pane's columns), the new rows drawn, the pane's area copied once.
- At most 20 to 30 scrolls a second per pane (a setting). A script printing in a tight
  loop costs one move per frame.
- Flooding: if more lines came than the pane has rows since the last draw, the move is
  skipped and the pane is redrawn from its ring (only its last rows are seen anyway).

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
  default before Lua starts again.
- No screen (`mbScreenAvailable` false, a Pi with nothing on HDMI): every call is a
  cheap no-op, so scripts need not check.

### 3.7 Natives (`luaapi.h`)

Plain C, as the others: `md_screen_size`, `md_screen_layout` (a packed table of
rectangles, kinds, filters; returns 0 or a reason), `md_pane_print`, `md_pane_set`
(row, column, text, attribute), `md_pane_clear`, `md_pane_title`, `md_pane_scroll`
(page back and forth), and for tests `md_screen_hash` (a hash of the cell buffer) and
`md_screen_stats` (cells drawn, scrolls, the renderer's worst pass in µs).

## 4. The Lua side

- `screen.lua`: `screen.layout{ ... }`, pane objects (`pane:print(...)`,
  `pane:set(row, text, colour)`, `pane:clear()`), status helpers (`pane:field(row,
  label, value)`, a toggle, a bar), the palette by name.
- A setting in `minidexed.lua`, for instance:

  ```lua
  screen = {
    panes = {
      { name = "log",    kind = "log",  x = 0,   y = 0,  w = 100, h = 49 },
      { name = "lua",    kind = "log",  x = 100, y = 0,  w = 60,  h = 30, source = "lua" },
      { name = "status", kind = "text", x = 100, y = 30, w = 60,  h = 19 },
    },
  },
  ```

  with its rows in `configschema.lua`, `tools/schema.json` and `docs/configuring.md`, as
  every setting has.
- Hooks: a script gets its panes by name (`screen.pane("status")`); the menu could mirror
  the LCD into a pane later (§7).
- Errors in a script's screen calls are caught as every hook's are: the pane keeps what it
  had.

## 5. Stages

Each stage is tested and committed on its own, as usual.

1. **Measure today's screen.** On the Pi 4, at 1080p: the main loop's time spent in
   `mScreen.Update ()` with a busy log, and `tests/hw/load.sh` at 32 TGs with and without
   the log scrolling flat out. This is the baseline the new console must match or beat.
2. **The console with one pane.** The cell buffer, the renderer, the log's way in, one
   full-screen log pane; `CTerminalDevice` out. It must look like today's screen. QEMU
   test: the cell hash after a fixed log; a QEMU `screendump` by eye once.
3. **Panes and scrolling.** The pane table, the checks, log rings, coalesced scrolling,
   the flood path, filters by source and severity, text panes. QEMU tests: layouts
   refused and accepted, the hash after prints, a flood, wrapping and cutting.
4. **The Lua API and the setting.** `screen.lua`, the natives, the schema, the docs, a
   demo layout in `src/config/`. QEMU tests through Lua, as `configlua` does.
5. **Robustness.** Lua stopped, a reset, a panic, a script printing without end, bad
   layouts; the fuzz test given the new natives (`run-fuzzapi.sh`).
6. **Hardware.** On the Pi 4 with a monitor: the look (by eye: the user), the renderer's
   worst pass, `load.sh` at 32 TGs while two log panes scroll flat out.
   Pi 5's framebuffer checked too, if one is to hand.

Size: about 500 lines of C++ and 200 to 300 of Lua, plus tests.

## 6. Costs

- **Audio:** none of the audio cores' time; they share only memory bandwidth. Copying
  changed rows is tens of KB a frame; a full 1080p redraw is about 4 MB. Expected well
  under 1% on the load test; stage 6 measures it.
- **Core 0** (Lua, MIDI, menus): a status pane is cheap (ten lines at 10 Hz, about 1 ms a
  second). A scroll of a half-width, full-height pane is about 1.5 to 2.5 ms, most of it
  the copy to the framebuffer, hence the cap on scrolls a second. (A lower resolution
  would cut every cost by 2 to 3 times; 1080p is kept for the space, and the cap does
  the rest.)
- **Memory:** the cell buffer (31 KB), the off-screen pixels (4 MB at 1080p, as Circle's
  terminal has now), the log rings (a pool of, say, 64 KB).

## 7. Later, not in this plan

- The menu on HDMI (the other half of upstream #1049, `design.md` §"Not planned"): a
  display driver in `display.lua` that writes into a text pane what it writes to the LCD.
  Small once panes exist.
- A font setting: 8x16 (240×67) for a desk monitor, or 12x22 doubled for across a room;
  or a pane in large type (its text drawn doubled, over twice the cells).
- Paging a log pane back from the PC keyboard.

## 8. Open questions

- Whether `print` from a script goes to the system log as now (and so to every log pane
  that takes `lua`), or to a pane only when the script names one. The plan keeps both:
  `print` as now, `pane:print` to the pane only.
