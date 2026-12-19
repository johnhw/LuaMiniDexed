# Pictures for the HDMI screen

ANSI art converted for the screen by `tools/ansi2lua.py`: each `.lua` file is the cells
of its `.ans` (code page 437 characters and their colours). They go on the card as
`SD:/pictures/`, and a script draws one with

```lua
local screen = require "screen"
screen.blit(screen.pane("status"), 0, 20, screen.picture("SD:/pictures/banner.lua"))
```

| Picture | What |
|---|---|
| `banner.ans` | MiniDexed's name in block letters, 80 x 8 |

To add one: `tools/ansi2lua.py art.ans` (it writes `art.lua`), then copy the `.lua` file
to `SD:/pictures/`.
