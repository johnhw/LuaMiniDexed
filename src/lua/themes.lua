-- themes.lua: colour themes for the screen's panels (panels.set_theme(name)),
-- apart from what a layout shows and where. Change one here, or add one
-- (themes.mine = { ... } in a script, then panels.set_theme("mine")).
--
--   themes.Default   the theme's name panels.set_theme("default") gives
--                    (not a theme: every other entry is one)
--
-- A theme (every part optional; colours by name or number, as screen.lua's):
--   define   colours of its own by RGB: { name = 0xRRGGBB } (screen.define:
--            they take the palette's places from 255 down, so a theme with
--            them gives its own colours for what would use those greys;
--            given back when the theme goes)
--   panel    every panel's colours (panels.Theme's): fg, bg, label, on, off
--            (lit and unlit squares), error (a source's "err"), border
--            ("single", "double"), border_fg, border_bg, title_fg, accent
--            (every frame and title)
--   roles    a panel's by its role (a layout's panel { role = ... }): the
--            same. The roles these themes colour: audio, messages,
--            console, title, menu, status, synth, network, settings, log
--   panels   a panel's own, by its name: the same (for one layout's
--            panels: a theme for every layout colours roles)
--   menu     the menu's (menuview.lua's Theme: bg, path, submenu, changed,
--            highlight_fg, highlight_bg, bar, bar_bg, bar_empty, choice, on,
--            off, field_bg, ...)
--   keys     the keyboard's (panels.KeyColours: white, black, down,
--            black_down, held, black_held, release)
--   vu       the meters' (panels.VuColours): colours ({ up to (0-1),
--            colour }, ...), dim (their unlit colours)
--   names    colours a layout's widgets ask for by name:
--            panels.role(name, default) (hdmilayout.lua: title,
--            title_shade, subtitle, highlight)
-- panels.set_theme checks every colour, and refuses a theme with one that
-- is not.

local M = {}

M.Default = "ember"

-- panels.lua's and menuview.lua's own colours (grey)
M.plain = {
  roles = { settings = { bg = 17 } },
  names = { title = "bright_red", title_shade = "red", subtitle = 32 },
}

-- navy, an accent a role
M.midnight = {
  define = { mn_bg = 0x101830, mn_edge = 0x0A0F1E, mn_raised = 0x17223F, mn_text = 0xE6ECFF,
             mn_label = 0x8494BC, mn_dim = 0x2C375A, mn_white = 0xD8DEEA },
  panel = { bg = "mn_bg", border_bg = "mn_edge", fg = "mn_text", label = "mn_label",
            off = "mn_dim", on = 84 },
  roles = { audio = { accent = 84 }, messages = { accent = 80 }, console = { accent = 221 },
            title = { accent = 75 }, menu = { accent = 75 }, status = { accent = 215 },
            synth = { accent = 117 },
            network = { accent = 141 }, settings = { accent = 141, bg = "mn_raised" },
            log = { accent = 103 } },
  menu = { bg = "mn_bg", path = "mn_label", submenu = 117, highlight_bg = 75, bar = 39,
           bar_bg = "mn_edge", bar_empty = "mn_dim", choice = "mn_label", off = "mn_dim",
           on = 84, field_bg = 24 },
  keys = { white = "mn_white", black = "mn_dim", down = 84, black_down = 35, held = 75,
           black_held = 32 },
  names = { title = 203, title_shade = 131, subtitle = 75 },
}

-- deep purple, pink and cyan
M.neon = {
  define = { nn_bg = 0x1A0F2E, nn_edge = 0x0D0718, nn_raised = 0x24143F, nn_text = 0xF3E8FF,
             nn_label = 0x9C84C9, nn_dim = 0x3A2758, nn_white = 0xE8DDF5 },
  panel = { bg = "nn_bg", border_bg = "nn_edge", fg = "nn_text", label = "nn_label",
            off = "nn_dim", on = 51 },
  roles = { audio = { accent = 205 }, messages = { accent = 51 }, console = { accent = 228 },
            title = { accent = 205 }, menu = { accent = 51 }, status = { accent = 213 },
            synth = { accent = 219 },
            network = { accent = 51 }, settings = { accent = 213, bg = "nn_raised" },
            log = { accent = 141 } },
  menu = { bg = "nn_bg", path = "nn_label", submenu = 51, highlight_bg = 205, changed = 228,
           bar = 205, bar_bg = "nn_edge", bar_empty = "nn_dim", choice = "nn_label",
           off = "nn_dim", on = 51, field_bg = 54 },
  keys = { white = "nn_white", black = "nn_dim", down = 51, black_down = 37, held = 205,
           black_held = 162, release = { { 60, 53 }, { 100, 90 }, { 140, 134 }, { 255, 177 } } },
  names = { title = 205, title_shade = 162, subtitle = 51 },
}

-- warm charcoal, amber and teal
M.ember = {
  define = { em_bg = 0x1C1714, em_edge = 0x0E0B09, em_raised = 0x2A211B, em_text = 0xF5E9DA,
             em_label = 0xA08C76, em_dim = 0x40342A, em_white = 0xEDE3D3 },
  panel = { bg = "em_bg", border_bg = "em_edge", fg = "em_text", label = "em_label",
            off = "em_dim", on = 214 },
  roles = { audio = { accent = 214 }, messages = { accent = 73 }, console = { accent = 186 },
            title = { accent = 208 }, menu = { accent = 214 }, status = { accent = 208 },
            synth = { accent = 173 },
            network = { accent = 73 }, settings = { accent = 179, bg = "em_raised" },
            log = { accent = 137 } },
  menu = { bg = "em_bg", path = "em_label", submenu = 222, highlight_bg = 214, bar = 208,
           bar_bg = "em_edge", bar_empty = "em_dim", choice = "em_label", off = "em_dim",
           on = 214, field_bg = 94 },
  keys = { white = "em_white", black = "em_dim", down = 220, black_down = 178, held = 73,
           black_held = 30, release = { { 60, 52 }, { 100, 88 }, { 140, 130 }, { 255, 166 } } },
  names = { title = 208, title_shade = 130, subtitle = 73 },
}

return M
