-- Test of the panels' colour themes (panels.theme, set_theme, named,
-- themes.lua). Run with the console command "test themes".
--
-- A theme by name gives the panels its colours (a panel's by its role, or
-- by its name over that, its accent on the frame and title; a panel's
-- spec still wins, its accent too), the menu,
-- the keys and the meters theirs, and colours by name (panels.named),
-- looked up as a layout is shown (widgets made before it follow it, and a
-- theme set while shown recolours them); the defaults
-- (panels.Theme and the like) are not changed. "default" is
-- themes.Default; an unknown one, or one with a colour that is not
-- (anywhere in it), is refused and leaves the one before; nil puts
-- every default back and gives its colours' palette places back; the dark
-- themes share their colours' names, so a switch keeps the places. A
-- script's theme goes with it, and the one before it is back, whichever
-- script goes first; under them, the setting's (screen.theme).
-- screen.reset keeps the theme's colours. Each theme in themes.lua shows a layout of every role it colours.
-- The hash covers each check's name and result.

local N = require "native"
local T = N.test
local screen = require "screen"
local panels = require "panels"
local themes = require "themes"
local hooks = require "hooks"
local config = require "config"
local fault = require "fault"
local view = require "menuview"
local screentest = require "tests.screentest"

local M = {}

function M.run(log)
  local check = require("tests.check").new(log)
  if not screentest.available(log) then return false end
  screentest.held(function()
    local plain_bg, plain_menu = panels.Theme.bg, view.Theme.highlight_bg
    local tree = { cols = {
      { name = "audio", title = "Audio", role = "audio",
        widgets = { panels.keys { rows = 1 }, panels.vu("L", function() return 0 end) } },
      { name = "configuration", title = "Configuration", role = "settings",
        widgets = { panels.menu() } },
      { name = "other", title = "Other", border_fg = 9, widgets = {
        panels.label("T", { fg = panels.named("title", "red") }),
        panels.label("N", { fg = panels.named("nosuch", "red") }) } } } }  -- (before the theme)
    local titled, unnamed = tree.cols[3].widgets[1], tree.cols[3].widgets[2]

    check("by name", panels.set_theme("ember"), true)
    check("its name", panels.theme(), "ember")
    check("the defaults kept", panels.Theme.bg .. " " .. view.Theme.highlight_bg,
          plain_bg .. " " .. plain_menu)
    local ok = panels.show(tree)
    check("shown", ok, true)
    local audio, conf, other = panels.get("audio"), panels.get("configuration"), panels.get("other")
    check("an accent: the frame", audio.border_fg, 214)
    check("and the title", audio.title_fg, 214)
    check("the theme's background", audio.bg, screen.colour("theme_bg"))
    check("a panel's own background", conf.bg, screen.colour("theme_raised"))
    check("a panel with none of its own: the theme's", other.title_fg,
          screen.colour(panels.Theme.title_fg))
    check("the spec wins", other.border_fg, 9)
    check("a named colour", titled.fg, 208)
    check("a name it does not name: the default", unnamed.fg, screen.colour("red"))
    local _, a = screen.background:read(audio.x, audio.y, 1)
    check("the frame drawn so", a[1], 214 + 256 * screen.colour("theme_edge"))
    local keys, meter = tree.cols[1].widgets[1], tree.cols[1].widgets[2]
    local menu = tree.cols[2].widgets[1]
    check("the keys'", keys.c.down, 220)
    check("the meters': the defaults (the theme has none)", meter.unlit[1],
          screen.colour(panels.VuColours.dim[1]))
    check("the menu's", menu.style.highlight_bg, 214)

    local place = screen.colour("theme_bg")
    check("another, shown at once", panels.set_theme("neon"), true)
    check("its background", panels.get("audio").bg, screen.colour("theme_bg"))
    check("the same place, recoloured", screen.colour("theme_bg"), place)
    check("the keys' made before it", keys.c.down, 51)
    check("a named colour made before it", titled.fg, 205)
    panels.stop()

    check("default", panels.set_theme("default") and panels.theme(), themes.Default)
    check("an unknown one refused", panels.set_theme("nosuch"), nil)
    check("still the one before", panels.theme(), "ember")
    themes.broken = { panel = { bg = "nosuch" } }
    local got, why = panels.set_theme("broken")
    check("a colour that is not one refused",
          got == nil and tostring(why):find("panel.bg", 1, true) ~= nil, true)
    themes.broken = { vu = { colours = {} } }
    check("a meters' colours not a list refused", panels.set_theme("broken"), nil)
    themes.broken = { panell = { bg = 3 } }
    check("a section misspelt refused", panels.set_theme("broken"), nil)
    themes.broken = { roles = { audio = { acent = 3 } } }
    check("a panel's colour misspelt refused", panels.set_theme("broken"), nil)
    check("still the one before, again", panels.theme(), "ember")
    themes.broken = { roles = { audio = { accent = 50 } }, panels = { audio = { accent = 51 } } }
    check("a theme by name and role", panels.set_theme("broken"), true)
    check("shown", panels.show { cols = { { name = "audio", role = "audio" },
                                          { name = "x", role = "audio" },
                                          { name = "y", role = "audio", accent = 52 } } }, true)
    check("its name's over its role's", panels.get("audio").border_fg, 51)
    check("its role's", panels.get("x").title_fg, 50)
    check("a spec's accent", panels.get("y").border_fg, 52)
    panels.stop()
    check("not a theme: Default", panels.set_theme("Default"), nil)
    themes.broken = nil
    check("not a name refused", panels.set_theme(42), nil)
    check("none", panels.set_theme(nil), true)
    check("none: no name", panels.theme(), nil)           -- (no panels shown)
    check("its colours given back", screen.colours.theme_bg, nil)
    check("shown again: the defaults", panels.show(tree) and panels.get("audio").bg,
          screen.colour(plain_bg))
    check("the keys'", keys.c.down, screen.colour(panels.KeyColours.down))
    check("no names: the default", titled.fg, screen.colour("red"))

    -- every theme here has the same names: what a log's older lines are drawn with stays the theme's
    local function names_of(t)
      local names = {}
      for name in pairs(t.define or {}) do names[#names + 1] = name end
      table.sort(names)
      return table.concat(names, " ")
    end
    for _, name in ipairs { "plain", "midnight", "neon", "ember" } do
      check("the same names: " .. name, names_of(themes[name]), names_of(themes[themes.Default]))
    end

    -- two scripts' themes, over MiniDexed's own (none), the panels shown
    local function by(owner, name) return select(2, hooks.as(owner, panels.set_theme, name)) end
    local function frame() return panels.get("audio").border_fg end
    check("a script's theme", by("t_a", "ember"), true)
    check("another script's over it", by("t_b", "neon") and frame(), 205)
    hooks.release("t_b")
    check("it goes: the first's is back", panels.theme(), "ember")
    check("and shown", frame(), 214)
    by("t_a", "midnight")
    by("t_b", "neon")
    hooks.release("t_a")
    check("the one under goes: the other stays", panels.theme(), "neon")
    hooks.release("t_b")
    check("both gone: none", panels.theme(), "t_none")     -- (screentest's setting)
    check("the defaults shown", frame(), screen.colour(panels.Theme.border_fg))
    panels.stop()

    panels.set_theme("ember")
    screen.reset()
    T.md_test_screen_hold(1)
    check("screen.reset: the theme's colours again", screen.colours.theme_bg ~= nil, true)
    check("and a layout shown in it", panels.show(tree) and panels.get("audio").bg,
          screen.colours.theme_bg)
    panels.stop()
    panels.set_theme(nil)

    -- colours that a script gives to a name, and a place, of another's
    local rgb, set_rgb = {}, N.md_screen_palette
    N.md_screen_palette = function(n, v) rgb[n] = v set_rgb(n, v) end
    panels.set_theme("ember")
    local own = themes.ember.define.theme_bg
    hooks.as("t_a", screen.define, "theme_bg", 0xFF0000)
    check("a script recolours the theme's", rgb[screen.colours.theme_bg], 0xFF0000)
    hooks.as("t_b", screen.define, "theme_bg", 0x00FF00)
    hooks.release("t_a")
    check("another over it", rgb[screen.colours.theme_bg], 0x00FF00)
    hooks.release("t_b")
    check("both gone: the theme's again", rgb[screen.colours.theme_bg], own)
    hooks.as("t_a", screen.palette, "theme_bg", 0xFF0000)
    hooks.release("t_a")
    check("its place recoloured, and back", rgb[screen.colours.theme_bg], own)
    hooks.as("t_a", screen.palette, "red", 0x123456)
    hooks.as("t_b", screen.palette, "red", 0x654321)
    hooks.release("t_b")
    check("two on one place: the first's is back", rgb[1], 0x123456)
    hooks.release("t_a")
    check("then the palette's own", rgb[1], 0xFFFFFFFF)
    N.md_screen_palette = set_rgb
    panels.set_theme(nil)

    -- the setting: live, under a script's, a name not known a problem
    config.set("screen.theme", "neon")
    check("the setting: nothing in use with no panels", screen.colours.theme_bg, nil)
    local function used() return panels.theme() .. " " .. frame() end
    check("the setting's theme", panels.show(tree) and used(), "neon 205")
    config.set("screen.theme", "midnight")
    check("changed: drawn again", used(), "midnight 84")
    by("t_a", "ember")
    config.set("screen.theme", "neon")
    check("a script's stands over it", used(), "ember 214")
    hooks.release("t_a")
    check("the script gone: the setting's", used(), "neon 205")
    config.set("screen.theme", "nosuch")
    local p = fault.problems[#fault.problems]
    check("one not known: the default", panels.theme(), themes.Default)
    local want = "no theme nosuch (there are ember, midnight, neon, plain"
    check("a problem naming those there are",
          p and p.where == "screen.theme" and p.text:find(want, 1, true) ~= nil, true)
    local count = fault.problem_count
    panels.show(tree)
    check("told once", fault.problem_count, count)
    config.set("screen.theme", "")
    check("\"\": the default", panels.theme(), themes.Default)
    panels.stop()
    check("no panels: its colours given back", screen.colours.theme_bg, nil)
    config.set("screen.theme", "t_none")

    local names = {}
    for name, t in pairs(themes) do
      if name ~= "t_none" and type(t) == "table" then names[#names + 1] = name end
    end
    table.sort(names)
    for _, name in ipairs(names) do
      panels.set_theme(name)
      local tree = { cols = {} }
      local seen = {}
      for role in pairs(themes[name].roles or {}) do
        if role ~= "menu" then seen[#seen + 1] = role end
      end
      table.sort(seen)
      for i, role in ipairs(seen) do
        if i <= 12 then tree.cols[i] = { name = role, role = role, title = role, widgets = { panels.gap() } } end
      end
      tree.cols[#tree.cols + 1] = { name = "menu", role = "menu", widgets = { panels.menu() } }
      local shown, err = panels.show(tree)
      check("theme " .. name .. ": a layout shown", shown, true)
      if not shown then log(tostring(err)) end
      panels.stop()
      panels.set_theme(nil)
      screen.reset()
      T.md_test_screen_hold(1)
    end

  end, 0)
  return check.done()
end

return M
