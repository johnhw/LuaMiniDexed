-- Test of the panels' colour themes (panels.theme, panels.colour,
-- themes.lua). Run with the console command "test themes".
--
-- A theme by name gives the panels its colours (a panel's own by its name,
-- its accent on the frame and title; a panel's spec still wins), the menu
-- and the keys theirs, and colours by role; "default" is its default; an
-- unknown one is refused; none puts every default back. Each theme in
-- themes.lua shows a layout of every panel name it colours.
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
  local plain_bg, plain_menu, plain_down = panels.Theme.bg, view.Theme.highlight_bg, panels.KeyColours.down

  check("by name", panels.theme("ember"), true)
  check("its panels' background", panels.Theme.bg, "em_bg")
  check("the menu's", view.Theme.highlight_bg, 214)
  check("the keys'", panels.KeyColours.down, 220)
  check("a role's colour", panels.colour("title", "red"), 208)
  check("a role it does not name: the default", panels.colour("nosuch", "red"), "red")
  local ok = panels.show { cols = {
    { name = "audio", title = "Audio", widgets = { panels.keys { rows = 1 } } },
    { name = "configuration", title = "Configuration" },
    { name = "other", title = "Other", border_fg = 9 } } }
  check("shown", ok, true)
  local audio, conf, other = panels.get("audio"), panels.get("configuration"), panels.get("other")
  check("an accent: the frame", audio.border_fg, 214)
  check("and the title", audio.title_fg, 214)
  check("the theme's background", audio.bg, screen.colour("em_bg"))
  check("a panel's own background", conf.bg, screen.colour("em_raised"))
  check("a panel with none of its own: the theme's", other.title_fg, screen.colour(panels.Theme.title_fg))
  check("the spec wins", other.border_fg, 9)
  local _, a = screen.background:read(audio.x, audio.y, 1)
  check("the frame drawn so", a[1], 214 + 256 * screen.colour("em_edge"))
  panels.stop()

  check("default", panels.theme("default") and panels.Theme.bg, "em_bg")
  check("an unknown one refused", pcall(panels.theme, "nosuch"), false)
  check("not a name or table refused", pcall(panels.theme, 42), false)
  check("none", panels.theme(nil), true)
  check("none: the panels' defaults", panels.Theme.bg, plain_bg)
  check("the menu's", view.Theme.highlight_bg, plain_menu)
  check("the keys'", panels.KeyColours.down, plain_down)
  check("no roles", panels.colour("title", "red"), "red")

  local names = {}
  for name, t in pairs(themes) do if type(t) == "table" then names[#names + 1] = name end end
  table.sort(names)
  for _, name in ipairs(names) do
    panels.theme(name)
    local tree = { cols = {} }
    local seen = {}
    for pname in pairs(themes[name].panels or {}) do
      if pname ~= "menu" then seen[#seen + 1] = pname end
    end
    table.sort(seen)
    for i, pname in ipairs(seen) do
      if i <= 12 then tree.cols[i] = { name = pname, title = pname, widgets = { panels.gap() } } end
    end
    tree.cols[#tree.cols + 1] = { name = "menu", widgets = { panels.menu() } }
    local shown, err = panels.show(tree)
    check("theme " .. name .. ": a layout shown", shown, true)
    if not shown then log(tostring(err)) end
    panels.stop()
    panels.theme(nil)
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
