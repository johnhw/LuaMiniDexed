# Pictures for the HDMI screen

ANSI art converted for the screen by [`tools/ansi2lua.py`](../../tools/ansi2lua.py): each `.lua` file is the cells
of its `.ans` (code page 437 characters and their colours). They go on the card as
`SD:/pictures/`, and a script draws one with

```lua
local screen = require "screen"
screen.blit(screen.pane("status"), 0, 20, screen.picture("SD:/pictures/banner.lua"))
```

| Picture | What |
|---|---|
| [`banner.ans`](banner.ans) | MiniDexed's name in block letters, 80 x 8 |
| [`title.ans`](title.ans) | LuaMiniDexed in thin letters, 49 x 3: the layout's Title panel ([`examples/scripts/hdmilayout.lua`](../scripts/hdmilayout.lua), tinted by the theme) |
| [`logo.ans`](logo.ans) | LuaMiniDexed in shaded letters, 129 x 10: the boot splash (`screen.splash`) |

To add one: `tools/ansi2lua.py art.ans` (it writes `art.lua`), then copy the `.lua` file
to `SD:/pictures/`. A UTF-8 file, as a modern terminal or a web generator writes,
needs `--utf8`; give `--width` more than the picture's width, so that a full line
does not wrap. The picture is as wide as the columns it writes. [`make.sh`](make.sh) makes the
ones here, each with its options (add a new one there); the `ansi` host test checks
that it makes the files committed.
[`tools/ans2png.py`](../../tools/ans2png.py) (the same options) draws `.ans` files as PNGs in the screen's font
and gives their sizes in cells.
