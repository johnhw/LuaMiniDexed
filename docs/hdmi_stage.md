# Make a stage display

Use the stage dashboard when you need to read the current performance and tempo
at a glance on a small HDMI monitor. It shows the clock source and whether the
transport is running. If a running MIDI clock drops out while MIDI is still
selected as the source, the clock badge flashes amber.

![Stage dashboard showing the current performance, running transport, internal clock and tempo](images/hdmi_stage.png)

## Try it on your screen

In the menus, open **Screen**, then **Dashboard**, and turn to **Stage** (`hdmistage` in the settings). With an LCD or another display on the box, it is
there at the next start too. With none, it lasts until power off, as this dashboard shows no menus to go back by; ↓ or Ctrl+Z takes you back.

Or, in the [serial or telnet console](using_lua.md#the-serial-console), run the
command below. With a keyboard connected to the Pi, press **F11** and type
the command with a leading colon (`:set screen.dashboard "hdmistage"`).

```text
set screen.dashboard "hdmistage"
```

To switch back, set `screen.dashboard` to `hdmilayout` or the name you were
using before. To start with the stage dashboard every time, set this in
`minidexed.lua`.

```lua
screen.dashboard = "hdmistage"
```

## Make it yours

Copy [`hdmistage.lua`](../examples/scripts/hdmistage.lua) to a new name
in `lua/library/` on the card. Use that name in the console command or dashboard
setting. Edit its widgets to show a cue label, countdown, parameter value or
anything else your script can read. A single line of large text can take a
number, a string or a function that returns either. Give each widget enough
rows for its font and enough columns for the longest label you expect.

| Font | Capital A in cells | Appearance |
| --- | --- | --- |
| `compact` | 6 × 6 | Light, upright letters for longer labels and smaller panels. |
| `block` | 10 × 7 | Bold lettering with squared ends for headings. |
| `wide` | 12 × 5 | Broad, low lettering for a shallow panel. |
| `tall` | 7 × 9 | Condensed lettering with prominent digits for tempo and counters. |
| `outline` | 11 × 9 | Hollow lettering for a large title. |
| `shadow` | 8 × 8 | Slanted lettering with gold highlights and a stippled shadow. |

![LuaMiniDexed rendered in compact, block, wide, tall, outline and shadow on the QEMU HDMI screen](images/hdmi_fonts.png)

All six fonts cover uppercase and lowercase Latin letters, digits, and common
punctuation. Letters take up different widths, while the digits are all the
same width within a font. The height includes space for descenders. When the
text is too long, it ends in two dots; `smaller = { "compact" }` names fonts, no higher than
the first, to try before that. The stage dashboard's performance name does so. Leave
`fg` unset to keep the shadow font's palette.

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

For options and drawing directly into a pane, see [the panels API](../src/lua/panels.lua)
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
Set `font = "SD:/fonts/my-font.lua"` in the widget. The importer writes
a Lua data file and keeps the font's CP437 glyphs and VGA colours. Set
`fg` yourself to tint the glyphs, or leave it unset to keep their colours.
The widget's background shows through where the font specifies black.
Use a widget highlight when you want deliberate flashing.
