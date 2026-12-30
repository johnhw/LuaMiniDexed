-- Test of the menus' Screen (lua/menu/screen.lua): it is there as there is a screen; the theme, the blanking, the
-- margins and the dashboard change at once and are kept (asleft.lua). Not kept: margins the layout has no room for, which
-- go back; and a dashboard that shows no menus where there is no display. Run with the console command
-- "test screenmenu".

local asleft = require "asleft"
local config = require "config"
local datafile = require "datafile"
local jobs = require "jobs"
local menu = require "menu"
local panels = require "panels"
local scripts = require "scripts"
local themes = require "themes"
local view = require "menuview"
local screentest = require "tests.screentest"

local M = {}

function M.run(log)
  if not screentest.available(log) then return false end
  local check = require("tests.check").new(log)
  local file, dcfg = asleft.File, config.current.display
  local display_type, slow = dcfg.type, panels.SlowMs
  local before = {}
  local Paths = { "screen.dashboard", "screen.theme", "screen.blank_after_ms", "screen.margin_x", "screen.margin_y" }
  for _, path in ipairs(Paths) do before[path] = config.get(path) end
  local settled, quiet = asleft.SettledMs, asleft.QuietMs
  asleft.File, asleft.SettledMs, asleft.QuietMs = "SD:/test-asleft.txt", 0, 0
  panels.SlowMs = 1000
  os.remove(asleft.File)
  asleft.start()
  local function kept(path)
    asleft.look()
    while jobs.busy() do jobs.tick() end
    local t = datafile.read(asleft.File)
    return t and datafile.run(t, "as left", {}).left[path]
  end
  local function shown() return (select(3, menu.shown_text()):gsub("^[%s<]+", ""):gsub("[%s>]+$", "")) end
  local function to(item, text, event)          -- (steps until it shows text)
    menu.go("/Screen/" .. item)
    for _ = 1, 40 do
      if shown() == text then return true end
      menu.event(event or "up")
    end
    return shown()
  end

  check("there is a screen: Screen", menu.go("/Screen"), true)

  check("a theme", to("Theme", "ember", "down") == true and to("Theme", "neon"), true)
  check("a theme: set", config.get "screen.theme", "neon")
  check("a theme: kept", kept "screen.theme", "neon")

  check("blanking", to("Blank After", "Never", "down") == true and to("Blank After", "10 min"), true)
  check("blanking: set, kept", config.get "screen.blank_after_ms" == 600000 and kept "screen.blank_after_ms", 600000)
  config.set("screen.blank_after_ms", 90000)
  menu.go("/Screen/Blank After")
  check("a time that is not in the list: shown", shown(), "90 s")

  config.set("screen.margin_x", 4)
  menu.go("/Screen/Side Margin")
  menu.event("up")
  check("a margin: set, kept", config.get "screen.margin_x" == 5 and kept "screen.margin_x", 5)
  -- (182 columns within the margins, of 192: as wide as there is room for)
  local wide, why = panels.show { cols = { { size = 162, name = "a" }, { size = 20, name = "b" } } }
  check("a layout as wide as there is room for", wide or why, true)
  menu.event("up")
  check("no room: as it was, and kept so", config.get "screen.margin_x" .. " " .. tostring(kept "screen.margin_x"), "5 5")
  check("no room: the layout stays", panels.get("a") ~= nil, true)
  panels.stop()
  config.set("screen.margin_x", 0)
  menu.go("/Screen/Side Margin")
  for _ = 1, 45 do menu.event("up") end
  check("a margin: the most", config.get "screen.margin_x", 16)

  dcfg.type = "hd44780"
  check("a dashboard", to("Dashboard", "None (the log)", "down") == true and to("Dashboard", "hdmilayout"), true)
  check("a dashboard: loaded", scripts.is_loaded "hdmilayout" and view.views > 0, true)
  check("a dashboard: kept", kept "screen.dashboard" or config.given "screen.dashboard", "hdmilayout")
  check("another, with a display", to("Dashboard", "hdmistage"), true)
  check("another: loaded, kept", scripts.is_loaded "hdmistage" and kept "screen.dashboard", "hdmistage")
  check("back again", to("Dashboard", "hdmilayout", "down"), true)
  local last = kept "screen.dashboard"
  dcfg.type = "none"
  check("no display, no menus on it", to("Dashboard", "hdmistage"), true)
  check("... it is there", scripts.is_loaded "hdmistage", true)
  check("... not kept", kept "screen.dashboard", last)
  menu.event("down")
  check("... and a step takes it back", scripts.is_loaded "hdmistage", false)

  dcfg.type = display_type
  for _, path in ipairs(Paths) do config.set(path, before[path]) end
  os.remove(asleft.File)
  asleft.File, asleft.SettledMs, asleft.QuietMs, panels.SlowMs = file, settled, quiet, slow
  asleft.start()
  menu.event("home")
  check("themes are tables, Default a name", type(themes[themes.Default]), "table")
  return check.done()
end

return M
