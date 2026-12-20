-- Test of the panels' colour themes (panels.theme, set_theme, role,
-- themes.lua). Run with the console command "test themes".
--
-- A theme by name gives the panels its colours (a panel's by its role, or
-- by its name over that, its accent on the frame and title; a panel's
-- spec still wins, its accent too), the menu,
-- the keys and the meters theirs, and colours by role, looked up as a
-- layout is shown (widgets made before it follow it); the defaults
-- (panels.Theme and the like) are not changed. "default" is
-- themes.Default; an unknown one, or one with a colour that is not
-- (anywhere in it), is refused and leaves the one before; none puts
-- every default back and gives its colours' palette places back. Each
-- theme in themes.lua shows a layout of every role it colours.
-- The hash covers each check's name and result.

local N = require "native"
local T = N.test
local screen = require "screen"
local panels = require "panels"
local config = require "config"
local themes = require "themes"
local view = require "menuview"
local hash = require "tests.hash"

local M = {}

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(what, got, want)
    local ok = got == want
    h:add(what .. (ok and " ok" or " FAILED"))
    if not ok then
      failed = failed + 1
      log(("FAILED: %s: %s (want %s)"):format(what, tostring(got), tostring(want)))
    end
  end
  local s = screen.stats()
  if s.available == 0 then
    log("no screen (screen.enabled false, or no framebuffer)")
    return false
  end
  T.md_test_screen_hold(1)
  T.md_test_screen_clear()
  config.set("screen.margin_x", 0)
  config.set("screen.margin_y", 0)
  local plain_bg, plain_menu = panels.Theme.bg, view.Theme.highlight_bg
  local tree = { cols = {
    { name = "audio", title = "Audio", role = "audio",
      widgets = { panels.keys { rows = 1 }, panels.vu("L", function() return 0 end) } },
    { name = "configuration", title = "Configuration", role = "settings",
      widgets = { panels.menu() } },
    { name = "other", title = "Other", border_fg = 9 } } }     -- (made before the theme)

  check("by name", panels.set_theme("ember"), true)
  check("its name", panels.theme(), "ember")
  check("the defaults kept", panels.Theme.bg .. " " .. view.Theme.highlight_bg,
        plain_bg .. " " .. plain_menu)
  check("a role's colour", panels.role("title", "red"), 208)
  check("a role it does not name: the default", panels.role("nosuch", "red"), "red")
  local ok = panels.show(tree)
  check("shown", ok, true)
  local audio, conf, other = panels.get("audio"), panels.get("configuration"), panels.get("other")
  check("an accent: the frame", audio.border_fg, 214)
  check("and the title", audio.title_fg, 214)
  check("the theme's background", audio.bg, screen.colour("em_bg"))
  check("a panel's own background", conf.bg, screen.colour("em_raised"))
  check("a panel with none of its own: the theme's", other.title_fg,
        screen.colour(panels.Theme.title_fg))
  check("the spec wins", other.border_fg, 9)
  local _, a = screen.background:read(audio.x, audio.y, 1)
  check("the frame drawn so", a[1], 214 + 256 * screen.colour("em_edge"))
  local keys, meter = tree.cols[1].widgets[1], tree.cols[1].widgets[2]
  local menu = tree.cols[2].widgets[1]
  check("the keys'", keys.c.down, 220)
  check("the meters': the defaults (the theme has none)", meter.unlit[1],
        screen.colour(panels.VuColours.dim[1]))
  check("the menu's", menu.style.highlight_bg, 214)

  check("another, shown at once", panels.set_theme("neon"), true)
  check("its background", panels.get("audio").bg, screen.colour("nn_bg"))
  check("ember's colours given back", screen.colours.em_bg, nil)
  check("the keys' made before it", keys.c.down, 51)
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
  check("none: no name", panels.theme(), nil)
  check("its colours given back", screen.colours.em_bg, nil)
  check("no roles", panels.role("title", "red"), "red")
  check("shown again: the defaults", panels.show(tree) and panels.get("audio").bg,
        screen.colour(plain_bg))
  check("the keys'", keys.c.down, screen.colour(panels.KeyColours.down))
  panels.stop()

  local names = {}
  for name, t in pairs(themes) do if type(t) == "table" then names[#names + 1] = name end end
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

  panels.stop()
  config.set("screen.margin_x", nil)
  config.set("screen.margin_y", nil)
  T.md_test_screen_clear()
  screen.reset()
  T.md_test_screen_hold(0)
  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
