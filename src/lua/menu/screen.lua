-- menu/screen.lua: the menus' Screen (H.screen): how the HDMI screen looks, kept on the card (asleft.lua).
--
--   screen.Dashboard        the scripts to choose from: those whose name begins so ("hdmi"), and the one in use
--   screen.Minutes          the times to choose from for Blank After (0: never)
--   screen.MostSide, .MostTop   the widest margins the menus set, columns and rows (the settings take more:
--                           the dashboard has no room for its panels then)
--   screen.install(H, E)    adds H.screen and H.screen_fill (E: the menu engine, menu.lua)
--
-- What would take the menus from whoever chose it is not kept: a dashboard that shows no menus, where there is no
-- display either, is there until power off. One that did not load, or margins that the layout has no room for, are not.

local asleft = require "asleft"
local config = require "config"
local fault = require "fault"
local scripts = require "scripts"
local themes = require "themes"
local util = require "util"
local log = util.logger("menu")
-- Menuview is looked for, where used: it requires menu.lua, and is there with panels alone.

local M = {}
M.Dashboard = "^hdmi"
-- A dashboard by the name the menu shows: these, or its file's without "hdmi" ("hdmimine": "Mine")
local Names = { [""] = "None (the log)", hdmilayout = "Standard" }
function M.dashboard_name(name)
  local rest = name:gsub(M.Dashboard, ""):gsub("^[_-]", "")
  return Names[name] or (rest ~= "" and rest or name):gsub("^%l", string.upper)
end
M.Minutes = { 0, 1, 2, 5, 10, 15, 30, 60 }
M.MostSide, M.MostTop = 16, 6

-- (the menus can be seen: on a display, or by a panel of the screen's)
local function menus_seen()
  local view = package.loaded.menuview
  return config.get("display.type") ~= "none" or type(view) == "table" and view.views > 0
end

function M.install(H, E)
  -- The card's dashboards, as the menu was opened ("": none, the log); and the one in use, whatever its name
  local dashboards
  local function find_dashboards()
    dashboards = { "" }
    local seen = { [""] = true }
    local function add(name)
      if not seen[name] then dashboards[#dashboards + 1] = name end
      seen[name] = true
    end
    for _, name in ipairs(scripts.library()) do if name:find(M.Dashboard) then add(name) end end
    add(config.default("screen.dashboard"))
    add(config.given("screen.dashboard"))
    add(config.get("screen.dashboard"))
  end
  function H.screen_fill() find_dashboards() end

  local function set_dashboard(name)
    local loaded, seen
    local ok, why = asleft.set("screen.dashboard", name, function()
      loaded, seen = name == "" or scripts.is_loaded(name), menus_seen()
      return loaded and seen
    end)
    if not ok then return E.refused(why) end
    if not loaded then E.menu.message("Dashboard", "Not loaded", name)
    elseif not seen then log("dashboard %s shows no menus, and there is no display: until power off", name) end
  end

  local function theme_names()
    local names = {}
    for name, t in pairs(themes) do if type(t) == "table" then names[#names + 1] = name end end
    table.sort(names)
    return names
  end
  local function theme()
    local name = config.get("screen.theme")
    return (name == "" or name == "default") and themes.Default or name
  end

  local times = {}
  local function blank_times()
    if #times == 0 then for i, n in ipairs(M.Minutes) do times[i] = n * 60000 end end
    return times
  end
  local function time_text(_, ms)
    if ms == 0 then return "Never" end
    return ms % 60000 == 0 and ("%d min"):format(ms / 60000) or ("%g s"):format(ms / 1000)
  end

  -- One of a list of names (menu.lua's names_item), kept; default: the one that Delete sets
  local function choice(names_of, get, set, label, default)
    local V = E.names_item(names_of, get, set, label, true)
    local read = V.get
    V.get = function(r, ...)
      read(r, ...)
      r.p.default = E.place(r.p.names, default())
      return r
    end
    return V
  end
  local function keep(path)
    return function(_, _, v)
      local ok, why = asleft.set(path, v)
      if not ok then E.refused(why) end
    end
  end

  local function margin(path, most)
    local p = { min = 0, max = most, step = 1, default = config.default(path) }
    return {
      get = function(r)
        r.p, r.value = p, config.get(path)
        r.text = tostring(r.value)
        return r
      end,
      set = function()
        return function(v)
          local was, problems = config.get(path), fault.problem_count
          -- (a layout with no room says so in the Problems, and stays as it was)
          local function fits() return fault.problem_count == problems end
          local ok, why = asleft.set(path, v, fits)
          if not ok then return E.refused(why) end
          if not fits() then
            config.set(path, was)
            E.menu.message("Screen", "Not set", "No room for it")
          end
        end
      end,
    }
  end

  H.screen = { by = {
    dashboard = choice(function()
      if not dashboards then find_dashboards() end
      return dashboards
    end, function() return config.get("screen.dashboard") end, function(_, _, v) set_dashboard(v) end,
      function(_, name) return M.dashboard_name(name) end,
      function() return config.default("screen.dashboard") end),
    theme = choice(theme_names, theme, keep "screen.theme", function(_, name) return name end,
      function() return themes.Default end),
    blank = choice(blank_times, function() return config.get("screen.blank_after_ms") end, keep "screen.blank_after_ms",
      time_text, function() return config.default("screen.blank_after_ms") end),
    side = margin("screen.margin_x", M.MostSide),
    top = margin("screen.margin_y", M.MostTop),
  } }
end

return M
