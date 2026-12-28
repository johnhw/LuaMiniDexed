-- Test of what a script adds to the menus and controls with: its settings as
-- targets ("script.NAME.KEY": targets.lua, scriptdata.find) moved by set, a CC,
-- set:PATH and a CC map read before the script loaded; menu.settings with items
-- of the script's own, in their order; menu.value_item's choices; menu.add;
-- midi.release_own (lua/midi.lua); and the settings' script.NAME.KEY spelt
-- wrong, warned of at the boot's end (actions.check, targets.missing). Run with the console command "test scriptapi".
-- Its scripts are unloaded after, and the CC map put back.

local actions = require "actions"
local config = require "config"
local fault = require "fault"
local util = require "util"
local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"
local modmatrix = require "modmatrix"
local scripts = require "scripts"
local targets = require "targets"

local M = {}

local Script = [[
  local actions, hooks, menu, midi, performance =
    require "actions", require "hooks", require "menu", require "midi", require "performance"
  _G.test_api = { changed = "" }
  local cfg = performance.script_settings("t_api", {
    { "bars", "choice", 2, choices = { 1, 2, 4, 8 } },
    { "gate", "number", 50, min = 0, max = 100 },
    { "on", "bool", false },
  }, nil, function(_, key) _G.test_api.changed = _G.test_api.changed .. key .. " " end)
  _G.test_api.cfg = cfg
  _G.test_api.menu = menu.settings("API", cfg,
    { menu.command_item { name = "Go", run = function() end }, "on" })
  local n = 1
  _G.test_api.pick = menu.value_item { name = "Pick", choices = { "a", "b", "c" }, default = "b",
    get = function() return ({ "a", "b", "c" })[n] end,
    set = function(v) n = ({ a = 1, b = 2, c = 3 })[v] end,
    format = function(v) return v:upper() end }
  actions.register("t_api_play", function()
    midi.input("t_api_dev", 0x90, 60, 100)
    midi.input("t_api_dev", 0x90, 64, 100)
  end)
  actions.register("t_api_release", function() _G.test_api.released = { midi.release_own() } end)
]]

function M.run(log)
  local check = require("tests.check").new(log)
  local cc_map = config.get("midi.cc")

  -- a CC map that names a script's setting before the script is loaded
  midi.set_cc({ [20] = "script.t_api.gate" })
  check("before: the CC map took it", type(midi.cc_any[20]), "function")
  local early = targets.find("script.t_api.gate")
  check("before: found", early and early.kind, "script")
  check("before: set says why", select(2, early.set(nil, 10)),
    "t_api: no script's settings of that name (is the script loaded?)")
  midi.cc_any[20](127)                  -- (nothing to move: nothing done)

  check("the script", scripts.load("t_api", Script), true)
  local api = _G.test_api
  local cfg = api.cfg

  -- the target
  midi.cc_any[20](127)
  check("the early CC map moves it now", cfg.gate, 100)
  local t = targets.find("script.t_api.gate")
  check("kind", t.kind, "script")
  check("set", t.set(nil, 70), true)
  check("set: the value", cfg.gate, 70)
  check("set: held to its range", t.set(nil, 500) and cfg.gate, 100)
  check("set: changed run", api.changed, "gate gate gate ")
  t.set(nil, 50)
  check("position", targets.position(t), 64)
  targets.cc(t)(0)
  check("a CC: its bottom", cfg.gate, 0)
  local bars = targets.find("script.t_api.bars")
  targets.cc(bars)(127)
  check("a CC on a choice: its last", cfg.bars, 8)
  targets.cc(bars)(0)
  check("a CC on a choice: its first", cfg.bars, 1)
  check("set: by action", actions.run("set:script.t_api.gate=30"), true)
  check("set: by action, the value", cfg.gate, 30)
  check("set: not one of the choices", (bars.set(nil, 5)), nil)
  check("set: a number that is no choice is not its place", (bars.set(nil, 3)), nil)
  check("set: by action, not a place", select(2, actions.set("script.t_api.bars", 3)) ~= nil, true)
  check("set: still", cfg.bars, 1)

  -- names spelt wrong in the settings: a problem each, once the boot has loaded the scripts
  check("missing: there", targets.missing("script.t_api.gate"), nil)
  check("missing: not a script's", targets.missing("cutoff"), nil)
  check("missing: no such script", targets.missing("script.t_apu.gate"),
    "t_apu: no script's settings of that name (is the script loaded?)")
  check("missing: no such setting", targets.missing("script.t_api.gait"),
    "t_api has no setting gait that a knob can move")
  local c = util.copy(config.current)
  c.controls.buttons = { { pin = 99, click = "set:script.t_api.gaet+1", long_press = "set:script.t_api.gate=3" } }
  c.controls.encoders = {}
  c.gamepad.bindings = {}
  c.midi.cc = { [20] = "script.t_api.gate", [21] = "script.lopper.bars", [22] = "cutoff" }
  c.midi.nrpn = { ["1:20"] = "script.t_api.bras" }
  local n0 = fault.problem_count
  actions.check(c)
  local said = {}
  for i = n0 + 1, fault.problem_count do said[#said + 1] = fault.problems[#fault.problems - fault.problem_count + i].text end
  table.sort(said)
  check("missing: warned, each", #said, 3)
  check("missing: the set action's", (said[1] or ""):match("gaet") ~= nil, true)
  check("missing: the CC's", (said[2] or ""):match("lopper") ~= nil, true)
  check("missing: the NRPN's", (said[3] or ""):match("bras") ~= nil, true)
  check("not a setting of it", (targets.find("script.t_api.nothing").set(nil, 1)), nil)
  check("no route moves it", (modmatrix.movable(t)), nil)
  check("not a TG's", (targets.find("tg2.script.t_api.gate")), nil)

  -- the menu: the script's items first, in their order, then the settings not named
  local names = {}
  for i, it in ipairs(api.menu.menu) do names[i] = it.name end
  check("menu: in order", table.concat(names, " "), "Go On Bars Gate")
  local item = api.menu.menu[3].handler            -- Bars
  local r = item.get({})
  check("menu: a choice shown", r.value .. " " .. r.text, "1 1")
  check("menu: a choice's default", r.p.default, 2)
  item.set()(4)
  check("menu: a choice set", cfg.bars, 8)
  check("menu: a switch's default", api.menu.menu[2].handler.get({}).p.default, 1)

  -- value_item with choices
  local pick = api.pick.handler
  r = pick.get({})
  check("choices: shown", r.value .. " " .. r.text .. " " .. r.p.min .. "-" .. r.p.max .. " " .. r.p.default, "1 A 1-3 2")
  pick.set()(3)
  r = pick.get({})
  check("choices: set", r.value .. " " .. r.text, "3 C")

  -- menu.add
  local list = { { name = "A" }, { name = "B" } }
  menu.add(list, { name = "X" }, "A")
  menu.add(list, { name = "Y" })
  check("add: returns the item", menu.add(list, { name = "Z" }, "no such").name, "Z")
  names = {}
  for i, it in ipairs(list) do names[i] = it.name end
  check("add: placed", table.concat(names, " "), "A X B Y Z")

  -- midi.release_own: the script's notes let go, once
  local offs = {}
  local function seen(_, note, _, m)
    if m.device == "t_api_dev" then offs[#offs + 1] = note end
  end
  hooks.on("midi.note_off", seen)
  actions.run("t_api_play")
  actions.run("t_api_release")
  table.sort(offs)
  check("release_own: true", api.released[1], true)
  check("release_own: its notes let go", table.concat(offs, " "), "60 64")
  offs = {}
  actions.run("t_api_release")
  check("release_own: none the second time", #offs, 0)
  check("release_own: not as a script", select(2, midi.release_own()), "midi.release_own: not called as a script")
  hooks.off("midi.note_off", seen)

  -- unloaded: its setting is no longer there
  scripts.unload("t_api")
  check("unloaded: set says why", (targets.find("script.t_api.gate").set(nil, 10)), nil)
  midi.cc_any[20](0)
  check("unloaded: the CC moves nothing", cfg.gate, 30)

  midi.set_cc(cc_map)
  _G.test_api = nil
  return check.done()
end

return M
