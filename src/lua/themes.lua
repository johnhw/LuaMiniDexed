-- themes.lua: colour themes for the screen's panels (the setting
-- screen.theme; from a script, panels.set_theme(name)),
-- apart from what a layout shows and where. Change one here, or add one
-- (themes.mine = { ... } in a script, then panels.set_theme("mine")).
--
--   themes.Default   the theme's name screen.theme = "" and
--                    panels.set_theme("default") give
--                    (not a theme: every other entry is one)
--
-- A theme (every part optional; colours by name or number, as screen.lua's):
--   define   colours of its own by RGB: { name = 0xRRGGBB } (screen.define:
--            they take the palette's places from 255 down, so a theme with
--            them gives its own colours for what would use those greys;
--            given back when the theme goes)
--   panel    every panel's colours (panels.Theme's): fg, bg, label, on, off
--            (lit and unlit squares), active (those of a thing in use), error (a source's "err"), border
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
--            panels.named(name, default). hdmilayout.lua asks for title,
--            title_shade (its title picture), subtitle, hint (the "F1 for
--            help" line), highlight (the IP address), connected (a device or
--            service that is there: its square, in the panel's active
--            colour while in use) and idle (a TG's row while it
--            sounds no notes); a name a theme does not set is the
--            layout's default (these set no hint, connected or idle)
-- panels.set_theme checks every colour, and refuses a theme with one that
-- is not, or with a part that is none of these.
--
-- The dark themes below are made by dark(colours, t): seven colours of
-- their own by RGB (bg, edge, raised, text, label, dim, white), defined as
-- theme_bg, theme_edge, ..., and wired to the panels, the menu and the
-- keys alike (Dark); t gives the accents and what it changes. A new dark
-- theme is seven RGBs and its accents. (The same names in each, plain too: a switch
-- between them recolours the same palette places, and so the lines a log has already.)

local util = require "util"

local M = {}

M.Default = "ember"

-- How a dark theme's own colours are used: under what the theme gives
local Dark = {
  panel = { bg = "theme_bg", border_bg = "theme_edge", fg = "theme_text",
            label = "theme_label", off = "theme_dim" },
  menu = { bg = "theme_bg", path = "theme_label", bar_bg = "theme_edge",
           bar_empty = "theme_dim", choice = "theme_label", off = "theme_dim" },
  keys = { white = "theme_white", black = "theme_dim" },
  roles = { settings = { bg = "theme_raised" } },
}

-- t's tables with base's keys where t has none (copied)
local function under(t, base)
  for k, v in pairs(base) do
    if t[k] == nil then t[k] = util.copy(v)
    elseif type(v) == "table" and type(t[k]) == "table" then under(t[k], v) end
  end
  return t
end

-- A dark theme: colours { bg, edge, raised, text, label, dim, white } (0xRRGGBB
-- each), then t's own
local function dark(colours, t)
  t.define = {}
  for k, rgb in pairs(colours) do t.define["theme_" .. k] = rgb end
  return under(t, Dark)
end

-- panels.lua's and menuview.lua's own colours (grey), by the dark themes' names
M.plain = dark({ bg = 0x1C1C1C, edge = 0x000000, raised = 0x00005F, text = 0xFFFFFF,
                 label = 0x767676, dim = 0x444444, white = 0xC6C6C6 }, {
  panel = { off = 237 },
  menu = { path = 245, bar_bg = 235, bar_empty = 239, choice = 250 },
  names = { title = "bright_red", title_shade = "red", subtitle = 32 },
})

-- navy, an accent a role
M.midnight = dark({ bg = 0x101830, edge = 0x0A0F1E, raised = 0x17223F, text = 0xE6ECFF,
                    label = 0x8494BC, dim = 0x2C375A, white = 0xD8DEEA }, {
  panel = { on = 84 },
  roles = { audio = { accent = 84 }, messages = { accent = 80 }, console = { accent = 221 },
            title = { accent = 75 }, menu = { accent = 75 }, status = { accent = 215 },
            synth = { accent = 117 }, network = { accent = 141 },
            settings = { accent = 141 }, log = { accent = 103 } },
  menu = { submenu = 117, highlight_bg = 75, bar = 39, on = 84, field_bg = 24 },
  keys = { down = 84, black_down = 35, held = 75, black_held = 32 },
  names = { title = 203, title_shade = 131, subtitle = 75, highlight = 215 },
})

-- deep purple, pink and cyan
M.neon = dark({ bg = 0x1A0F2E, edge = 0x0D0718, raised = 0x24143F, text = 0xF3E8FF,
                label = 0x9C84C9, dim = 0x3A2758, white = 0xE8DDF5 }, {
  panel = { on = 51 },
  roles = { audio = { accent = 205 }, messages = { accent = 51 }, console = { accent = 228 },
            title = { accent = 205 }, menu = { accent = 51 }, status = { accent = 213 },
            synth = { accent = 219 }, network = { accent = 51 },
            settings = { accent = 213 }, log = { accent = 141 } },
  menu = { submenu = 51, highlight_bg = 205, changed = 228, bar = 205, on = 51, field_bg = 54 },
  keys = { down = 51, black_down = 37, held = 205, black_held = 162,
           release = { { 60, 53 }, { 100, 90 }, { 140, 134 }, { 255, 177 } } },
  names = { title = 205, title_shade = 162, subtitle = 51, highlight = 228 },
})

-- warm charcoal, amber and teal
M.ember = dark({ bg = 0x1C1714, edge = 0x0E0B09, raised = 0x2A211B, text = 0xF5E9DA,
                 label = 0xA08C76, dim = 0x40342A, white = 0xEDE3D3 }, {
  panel = { on = 214 },
  roles = { audio = { accent = 214 }, messages = { accent = 73 }, console = { accent = 186 },
            title = { accent = 208 }, menu = { accent = 214 }, status = { accent = 208 },
            synth = { accent = 173 }, network = { accent = 73 },
            settings = { accent = 179 }, log = { accent = 137 } },
  menu = { submenu = 222, highlight_bg = 214, bar = 208, on = 214, field_bg = 94 },
  keys = { down = 220, black_down = 178, held = 73, black_held = 30,
           release = { { 60, 52 }, { 100, 88 }, { 140, 130 }, { 255, 166 } } },
  names = { title = 208, title_shade = 130, subtitle = 73, highlight = 208 },
})

return M
