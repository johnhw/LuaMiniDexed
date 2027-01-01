-- Test of what a script adds to the menus and controls with: its settings as
-- targets ("script.NAME.KEY": targets.lua, scriptdata.find) moved by set, a CC,
-- set:PATH and a CC map read before the script loaded; menu.settings with items
-- of the script's own, in their order; menu.value_item's choices; menu.add;
-- midi.release_own (lua/midi.lua); a CC of a setting's own (its row's cc); and the settings' script.NAME.KEY spelt
-- wrong, warned of at the boot's end (actions.check, targets.missing). Run with the console command "test scriptapi".
-- Its scripts are unloaded after, and the CC map put back.

local actions = require "actions"
local datafile = require "datafile"
local config = require "config"
local fault = require "fault"
local util = require "util"
local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"
local modmatrix = require "modmatrix"
local scripts = require "scripts"
local nrpn = require "nrpn"
local learn = require "learn"
local targets = require "targets"

local M = {}

local menu_gate = { name = "Gate", path = "script.t_api.gate" }
local Script = [[
  local actions, hooks, menu, midi, performance =
    require "actions", require "hooks", require "menu", require "midi", require "performance"
  _G.test_api = { changed = "" }
  local cfg = performance.script_settings("t_api", {
    { "bars", "choice", 2, choices = { 1, 2, 4, 8 } },
    { "gate", "number", 50, min = 0, max = GATE_MAX },
    { "depth", "real", 0.5, min = 0, max = 1 },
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
  local nrpns = config.get("midi.nrpn")
  config.set("midi.nrpn", { ["9:1"] = "script.t_api.gate", ["9:2"] = "script.t_api.depth", ["9:3"] = "script.t_api.on",
    ["9:4"] = "script.t_api.bars" })
  local early = targets.find("script.t_api.gate")
  check("before: no position", targets.position(early), nil)
  local learn_was = { File = learn.File, pickup = learn.pickup }
  learn.File = "SD:/test/apilearn.txt"
  datafile.write(learn.File, [[return { { channel = 3, cc = 21, path = "script.t_api.gate" },
    { channel = 3, cc = 22, path = "script.t_api.gate", mode = "relative" } }]])
  learn.start()
  local menu_item = menu.target_item("Gate", "script.t_api.gate").handler
  check("before: a menu's item has none", menu_item.get({}, menu_gate), nil)
  check("before: found", early and early.kind, "script")
  check("before: set says why", select(2, early.set(nil, 10)),
    "t_api: no script's settings of that name (is the script loaded?)")
  midi.cc_any[20](127)                  -- (nothing to move: nothing done)

  check("the script", scripts.load("t_api", (Script:gsub("GATE_MAX", "100"))), true)
  local api = _G.test_api
  local cfg = api.cfg

  -- bound before it was there: its range is the one that it has now
  local function step(low, up)
    local from = nrpn.from("t_api_nrpn")
    nrpn.cc(1, 99, 9, from)
    nrpn.cc(1, 98, low, from)
    local e, v = nrpn.cc(1, up and 96 or 97, 0, from)
    e.set(v)
  end
  local function early_ones(max, what)
    early.set(nil, 10)
    check(what .. ": the early target's position", targets.position(early), math.floor(10 * 127 / max + 0.5))
    step(1, true)
    check(what .. ": an NRPN's step up", api.cfg.gate, 11)
    step(1, false)
    step(1, false)
    check(what .. ": and down", api.cfg.gate, 9)
    -- what was learnt before: a knob far from the value waits for it, an endless one goes on from it
    early.set(nil, 10)
    learn.pickup = true
    learn.cc(3, 21, 120)
    check(what .. ": learnt, the knob waits", api.cfg.gate, 10)
    learn.pickup = false
    learn.cc(3, 22, 127 / max < 1.5 and 1 or 7)
    check(what .. ": learnt, an endless knob goes on", api.cfg.gate, 11)
    early.set(nil, 10)
    local r = menu_item.get({}, menu_gate)
    check(what .. ": a menu's item", r and r.value .. " " .. r.p.min .. "-" .. r.p.max, "10 0-" .. max)
    early.set(nil, max)
    step(1, true)
    check(what .. ": no further than its top", api.cfg.gate, max)
    early.set(nil, 0)
    step(1, false)
    check(what .. ": nor its bottom", api.cfg.gate, 0)
    api.cfg.depth = 0.5
    step(2, true)
    check(what .. ": a real one's step, a controller's", math.abs(api.cfg.depth - 0.5 - 1 / 127) < 1e-6, true)
    step(3, true)
    check(what .. ": a switch on", api.cfg.on, true)
    step(3, false)
    check(what .. ": and off", api.cfg.on, false)
    step(4, true)
    check(what .. ": a choice to its last", api.cfg.bars, 8)
    step(4, false)
    check(what .. ": and its first", api.cfg.bars, 1)
  end
  early_ones(100, "early")
  cfg.gate, cfg.bars, cfg.depth = 50, 2, 0.5
  api.changed = ""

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
  check("a route moves a number, not a choice", modmatrix.movable(t) and not modmatrix.movable(bars), true)
  check("not a TG's", (targets.find("tg2.script.t_api.gate")), nil)

  -- the menu: the script's items first, in their order, then the settings not named
  local names = {}
  for i, it in ipairs(api.menu.menu) do names[i] = it.name end
  check("menu: in order", table.concat(names, " "), "Go On Bars Gate Depth")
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

  -- loaded again with another range: what was bound has that one
  check("again: loaded", scripts.load("t_api", (Script:gsub("GATE_MAX", "20"))), true)
  api = _G.test_api
  early_ones(20, "again")
  scripts.unload("t_api")
  check("again unloaded: no position", targets.position(early), nil)
  step(1, true)
  check("again unloaded: a step does nothing", api.cfg.gate, 0)

  check("again unloaded: a menu's item has none", menu_item.get({}, menu_gate), nil)

  -- a CC of its own (a row's cc): there with the script and gone with it, and the settings' map goes first
  local function own(name, cc)
    return ([[require("performance").script_settings("%s", { { "amount", "number", 0, min = 0, max = 100, cc = %d } })]]):format(name, cc)
  end
  local function amount(name) return targets.find("script." .. name .. ".amount").get() end
  midi.set_cc({ [21] = "volume" })
  scripts.load("t_own", own("t_own", 20))
  scripts.load("t_own2", own("t_own2", 21))
  check("its own CC", type(midi.cc_any[20]), "function")
  midi.cc_any[20](127)
  check("its own CC moves it", amount "t_own", 100)
  check("the user's CC stays the user's", midi.cc_any[21], nil)
  midi.set_cc({ [20] = "script.t_own2.amount" })
  midi.cc_any[20](127)
  check("the user's map goes first", amount "t_own2", 100)
  midi.set_cc({})
  check("with none of the user's, theirs", type(midi.cc_any[21]), "function")
  scripts.unload("t_own")
  check("gone with the script", midi.cc_any[20], nil)
  check("the other's is there still", type(midi.cc_any[21]), "function")
  scripts.unload("t_own2")
  check("and gone with it", midi.cc_any[21], nil)
  check("a CC that is none", (pcall(require("performance").script_settings, "t_own", { { "amount", "number", 0, cc = 120 } })), false)
  check("a write into the module fails aloud", (pcall(function() midi.cc[20] = "script.t_own.amount" end)), false)

  -- nothing of a script stays once it is gone (its settings did, some KB at each load, until December 2026)
  local gone = setmetatable({}, { __mode = "k" })
  for _ = 1, 5 do
    scripts.load("t_api", (Script:gsub("GATE_MAX", "20")))
    gone[_G.test_api.cfg] = true
    scripts.unload("t_api")
  end
  _G.test_api, api, cfg = nil, nil, nil
  collectgarbage()
  collectgarbage()
  local left = 0
  for _ in pairs(gone) do left = left + 1 end
  check("a script's settings go with it", left <= 1, true)     -- (one may still be on the stack)

  -- a menu item's name that is too long for a row: said in the log, once, in a submenu too
  do
    local menu, logging = require "menu", require "logging"
    local function item(name) return menu.command_item { name = name, run = function() end } end
    for _ = 1, 2 do menu.add({}, menu.submenu_item("Fourteen chars", { item("Fifteen letters"), item("Short") })) end
    local _, said = logging.recent():gsub('"Fifteen letters" has 15 letters: 14 fit', "")
    check("a long name in a menu: said once", said, 1)
    check("one that fits: not", logging.recent():find("Fourteen chars", 1, true), nil)
  end

  os.remove(learn.File)
  learn.File, learn.pickup = learn_was.File, learn_was.pickup
  learn.start()
  config.set("midi.nrpn", nrpns)
  midi.set_cc(cc_map)
  _G.test_api = nil
  return check.done()
end

return M
