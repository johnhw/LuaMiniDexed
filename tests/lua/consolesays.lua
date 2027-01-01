-- Test of what the console answers to those who have no display: run with the console command "test consolesays".
--
--   menu, menu up, menu goto    the item that shows, and its value
--   synths 1 NAME, script load  say what they did; a script of the library too
--   set                         takes a text with no quotes
--   Performance > Scripts       says At start for a script loaded from SD:/lua/scripts, and setting it changes nothing
--   Record > Drive              has no drive that is not plugged in, but the one that is set

local config = require "config"
local console = require "console"
local datafile = require "datafile"
local hooks = require "hooks"
local logging = require "logging"
local menu = require "menu"
local perfs = require "performance"
local pump = require "tests.pump"
local sched = require "sched"
local scripts = require "scripts"

local M = {}

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks.ok
  -- (what came into the log since the command was echoed there)
  local function says(command)
    console.execute(command)
    local text, at = logging.recent(), 1
    repeat
      local found = text:find("> " .. command, at, true)
      at = found and found + #command + 2 or at
    until not found
    return text:sub(at)
  end

  local function has(command, text)
    local got = says(command)
    check(got:find(text, 1, true) ~= nil, command .. ": " .. text, got)
  end
  has("menu goto /TG1/Volume", "| Volume |")
  has("menu up 1", "| Volume |")
  has("menu", "TG1")
  menu.event("home")
  has("set unit.name Gig Box", 'unit.name = "Gig Box"')
  config.set("unit.name", nil)
  has("synths 1 " .. require("cores").first.Name, "TG1 plays")

  local path = scripts.Dir .. "/zzstart.lua"
  require("lfs").mkdirs(scripts.Dir)
  assert(datafile.write(path, "return {}"))
  has("script load zzstart", "script zzstart: loaded")
  check(menu.go("/Performance/Scripts/zzstart"), "a script of lua/scripts is in the menu")
  check(select(3, menu.shown_text()):find("At start", 1, true) ~= nil, "it says At start", select(3, menu.shown_text()))
  local before = perfs.load_scripts
  menu.event("up")
  check(perfs.load_scripts == before, "turned: nothing is set", perfs.load_scripts)
  scripts.unload("zzstart")
  os.remove(path)

  -- (a hook more, or less, and the menus are made again)
  local hook
  local function remake()
    if hook then hooks.off("menu.build", hook) hook = nil
    else
      hook = function() end
      hooks.on("menu.build", hook)
    end
    pump.settle(sched.run)
  end
  local target = config.get("record.target")
  local mode = config.get("record.mode")
  config.set("record.mode", "once")
  remake()
  config.set("record.target", "USB2:")
  if check(menu.go("/Record/Drive"), "the Record menu") ~= false then
    check(select(3, menu.shown_text()):find("USB2?", 1, true) ~= nil, "a drive that is set and not there", select(3, menu.shown_text()))
    local seen = {}
    for _ = 1, 8 do menu.event("up") seen[select(3, menu.shown_text()):gsub("%s+$", "")] = true end
    for _ = 1, 8 do menu.event("down") seen[select(3, menu.shown_text()):gsub("%s+$", "")] = true end
    check(not seen["USB3?"] and not seen["USB3: no name"], "no port without a drive")
    check(seen["Auto"] and seen["SD card"] or false, "Auto and the card")
  end
  config.set("record.target", target)
  config.set("record.mode", mode)
  remake()
  menu.event("home")
  pump.settle()
  return checks.done()
end

return M
