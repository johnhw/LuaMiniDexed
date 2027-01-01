# Make a stage display

Use the stage dashboard when you need to read the current performance and tempo
at a glance on a small HDMI monitor. It shows the clock source and whether the
transport is running. If a running MIDI clock drops out while MIDI is still
selected as the source, the clock badge flashes amber. A third badge turns red
and says `MUTED` while the output is muted.

![Stage dashboard showing the current performance, running transport, internal clock and tempo](images/hdmi_stage.png)

## Try it on your screen

In the menus, open **Screen**, then **Dashboard**, and turn to **Stage** (`hdmistage` in the settings). With an LCD or another display on the box, it is
there at the next start too. With none, it lasts until power off, as this dashboard shows no menus to go back by; ↓ or Ctrl+Z takes you back.

Or, in the [serial or telnet console](using_lua.md#the-serial-console), run the
command below. With a keyboard connected to the Pi, press **F11** and type
the command with a leading colon (`:set screen.dashboard hdmistage`).

```text
set screen.dashboard hdmistage
```

A dashboard set so lasts until power off.

To switch back, set `screen.dashboard` to `hdmilayout` or the name you were
using before. To start with the stage dashboard every time, set this in
`minidexed.lua`.

```lua
screen.dashboard = "hdmistage"
```

## Make it yours

Copy [`hdmistage.lua`](../examples/scripts/hdmistage.lua) to a new name
in `lua/library/` on the card, one that begins with `hdmi` (`hdmimine.lua`): it is then under **Screen → Dashboard** too, as *Mine*.
Or use that name in the console command or the setting. Edit its widgets to show a cue label, countdown, parameter value or
anything else your script can read. A single line of large text can take a
number, a string or a function that returns either. Give each widget enough
rows for its font and enough columns for the longest label you expect.

### Choose a font

| Font | Capital A in cells | Best fit |
| --- | --- | --- |
| `compact` | 5 × 6 | Light lettering for longer names or little horizontal space. |
| `block` | 9 × 7 | Bold lettering for performance and cue names. |
| `wide` | 11 × 5 | Low, extended lettering for a shallow panel. |
| `tall` | 5 × 9 | Narrow lettering for a tempo or counter you read from across the stage. |
| `outline` | 10 × 9 | Open lettering for a title against a plain background. |
| `shadow` | 8 × 8 | Warm lettering with an offset shadow for a heading. |

![LuaMiniDexed in compact, block, wide, tall, outline and shadow on the QEMU HDMI screen](images/hdmi_fonts.png)

| Font | Capital A in cells | Best fit |
| --- | --- | --- |
| `round` | 7 × 7 | Rounded lettering with open bowls for a friendly, readable heading. |
| `slab` | 9 × 8 | Lettering with small, squared serifs for performance titles. |
| `italic` | 7 × 7 | Slanted lettering with cursive lowercase forms for a secondary title. |
| `meter` | 6 × 5 | Short, sturdy figures with a slashed zero for parameter values and cue numbers. |
| `inline` | 9 × 8 | Bold sign lettering with a fine horizontal cut for a section title. |
| `signal` | 8 × 7 | White, cyan and teal lettering for a title that stands out in the dark. |

![LuaMiniDexed in round, slab, italic, meter, inline and signal on the QEMU HDMI screen](images/hdmi_fonts_more.png)

All 12 fonts draw printable ASCII. Letter widths vary, and digits share a
width within each font so a counter stays in place as it changes. The height
includes room for descenders. If space is tight, check the layout with the longest label
you use.

When text is too long, it ends in two dots. Use `smaller = { "compact" }` to
try a font that fits before shortening the text. The stage dashboard uses
this for the performance name. Its two fonts, for the name and the tempo, are in the main menu under **Stage Fonts**. Leave `fg` unset to keep the colours of
`shadow` and `signal`.

The following widgets can go inside a panel's `widgets` list. For example,
let your cue controls update `armed` and `cue_number`, then use the same
flag for a large readout and a small status badge.

```lua
local P = require "panels"
local armed, cue_number = false, 1

local cue = assert(P.big_text(function() return ("CUE %02d"):format(cue_number) end, {
  font = "wide", align = "centre", fg = "bright_white",
  highlight = { when = function() return armed end, fg = "black", bg = "bright_yellow" },
}))

local status = P.indicator("ARMED", function() return armed end, {
  off_text = "STANDBY", off_fg = "white", width = 16,
  highlight = { fg = "black", bg = "bright_yellow", period = 1000 },
})

assert(P.show { name = "cues", widgets = { P.gap(2), cue, P.gap(1), status } })
```

The cue highlights steadily while armed. The badge alternates between its
highlight and normal lit colours every half second. When a highlight turns
on, the highlighted phase comes first. Omit `period` for a steady highlight.
If you omit the highlight colours, the foreground and background swap.
The badge can use the same label in both states, or a second label through
`off_text`. Give it a `font` to draw its label in large text. A label change helps you read the state when the colours are hard
to see.

For options and drawing directly into a pane, see [the widgets](../src/lua/panels/widgets.lua), [the panels API](../src/lua/panels.lua)
and [the cell-font API](../src/lua/screenfont.lua).

## Import a TheDraw font

The [MOTD ANSI Logo Maker collection](https://github.com/N0NameN0/MOTD-ANSI-Logo-Maker)
contains TheDraw fonts from third-party archives. Check the licence and
provenance of a font before using or sharing it. LuaMiniDexed ships the
importer and its own fonts.

On your computer, use Python 3 and an internet connection. List the font files,
then replace `NAME.TDF` with an exact name from the list.

```sh
python3 tools/fetch-ansi-font.py --list
python3 tools/fetch-ansi-font.py NAME.TDF -o my-font.lua
```

For a file with several variants, add `--variant 1` for the second one.
Create a `fonts/` folder on your SD card and copy `my-font.lua` into it.
It is then beside the built-in fonts, by its file's name: choose it in the
main menu under **Stage Fonts** while the Stage dashboard is on (which looks
in the folder as it starts), or set
`font = "my-font"` in a widget of your own (`font = "SD:/other/place.lua"`
takes a file from elsewhere). The importer writes
a Lua data file and keeps the font's CP437 glyphs and VGA colours. Set
`fg` yourself to tint the glyphs, or leave it unset to keep their colours.
The widget's background shows through where the font specifies black.
Use a widget highlight when you want deliberate flashing.
