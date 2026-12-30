# Pictures for the HDMI screen

Use one of the supplied pictures as a boot splash or dashboard title.
The release card keeps the ready-to-use Lua pictures in `pictures/`.
For a splash, set `screen.splash` to a picture's path. A dashboard
script can draw a picture in a pane with code like this.

```lua
local screen = require "screen"
screen.blit(screen.pane("status"), 0, 20, screen.picture("SD:/pictures/banner.lua"))
```

| Picture | What |
|---|---|
| [`banner.ans`](banner.ans) | MiniDexed's name in block letters, 80 x 8 |
| [`title.ans`](title.ans) | LuaMiniDexed in thin letters, 49 x 3: the layout's Title panel ([`examples/scripts/hdmilayout.lua`](../scripts/hdmilayout.lua), tinted by the theme) |
| [`logo.ans`](logo.ans) | LuaMiniDexed in shaded letters, 129 x 10: the boot splash (`screen.splash`) |

To use your own ANSI drawing, run `python3 tools/ansi2lua.py art.ans`
to create `art.lua`. Copy the result to `pictures/` on the Pi's card.
Use `--utf8` for a UTF-8 drawing and set `--width` larger than the
drawing so a full line fits without wrapping. [`make.sh`](make.sh) makes the
ones here, each with its options (add a new one there); the `ansi` host test checks
that it makes the files committed.
[`tools/ans2png.py`](../../tools/ans2png.py) (the same options) draws `.ans` files as PNGs in the screen's font
and gives their sizes in cells.
