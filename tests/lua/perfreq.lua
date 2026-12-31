-- Test of the performance requests (lua/performance.lua): done called once
-- with the result, a request replaced, a failed save, performance.wanted,
-- an undone load (performance.where), and what goes with a performance: a
-- script's settings (script_settings), the data of scripts that are not
-- loaded, TGs past this Pi's, a wave a library script defines. Run with
-- the console command "test perfreq". Its performances and script are
-- removed after, and the settings and the current performance put back.

local datafile = require "datafile"
local fault = require "fault"
local hooks = require "hooks"
local lfs = require "lfs"
local perffile = require "perffile"
local performance = require "performance"
local scripts = require "scripts"
local synth = require "synth"

local M = {}

local settle = require("tests.pump").settle

function M.run(log)
  local check = require("tests.check").new(log)
  -- What done was given, each call: "true nil" (joined)
  local told = {}
  local function done(key)
    return function(ok, why)
      told[key] = (told[key] and told[key] .. "; " or "") .. tostring(ok) .. " " .. tostring(why)
    end
  end

  settle()
  local before, where0 = performance.capture(), performance.where()
  local bank0 = performance.bank()

  -- done: once, with the result
  local id0 = performance.current()
  check("save_new: asked", performance.save_new("Req A", done "new"), true)
  check("save_new: not told yet", told.new, nil)
  settle()
  check("save_new: done", told.new, "true nil")
  local a = performance.current()
  check("save_new: the current one", a ~= id0 and performance.name(a), "Req A")
  local path_a = performance.where().path
  check("save_new: its file loads", perffile.load(path_a, 1) ~= nil, true)
  performance.save_as(false, done "first")
  performance.save_as(false, done "second")
  check("replaced: told at once", told.first, "nil another was asked for")
  settle()
  check("replaced: the later one done", told.second, "true nil")

  -- a save as new that fails: the performance stays the one it was
  local last, write = performance.last(), datafile.write
  datafile.write = function() return nil, "the card is full" end
  performance.save_new("Req Full", done "full")
  settle()
  datafile.write = write
  check("a full card: told", told.full, "nil the card is full")
  check("a full card: the current one stays", performance.current() == a and performance.where().path == path_a, true)
  check("a full card: not listed", performance.last(), last)

  -- the one asked for last
  performance.save_new("Req B")
  settle()
  local b, path_b = performance.current(), performance.where().path
  performance.select(a, done "select")
  check("wanted: asked for", performance.wanted() == a and performance.current() == b, true)
  settle()
  check("wanted: loaded", performance.wanted() == a and performance.current() == a, true)
  check("select: done", told.select, "true nil")
  performance.select(9999, done "none")
  settle()
  check("select: none there", told.none, "nil no performance 9999 in this bank")

  -- a load undone: the performance and its file go back, so a save writes there
  synth.set(1, "volume", 33)
  local cp, where = performance.capture(), performance.where()
  performance.select(b)
  settle()
  check("undo: the other loaded", performance.where().path, path_b)
  local text_b = datafile.read(path_b)
  performance.apply_table(cp, where, done "undo")
  settle()
  check("undo: done", told.undo, "true nil")
  check("undo: the performance", performance.current() == a and synth.get(1, "volume"), 33)
  performance.save_as()
  settle()
  check("undo: the other's file is as it was", datafile.read(path_b) == text_b, true)
  check("undo: saved in its own", perffile.load(path_a, 1).tg[1].volume, 33)
  performance.apply_table(cp)
  settle()
  check("apply_table: the file stays", performance.where().path, path_a)
  -- from another bank
  local other
  for n = 1, performance.last_bank() do
    if n ~= bank0 and performance.bank_valid(n) then other = n break end
  end
  performance.bank_select(other, done "bank")
  performance.first()
  settle()
  check("undo: another bank", told.bank == "true nil" and performance.loaded_bank() == other, true)
  performance.apply_table(cp, where)
  settle()
  check("undo: the bank too", performance.bank() == bank0 and performance.loaded_bank() == bank0
        and performance.current() == a and performance.name(a), "Req A")

  -- deleted; the default one refused, and said
  check("delete: asked", performance.delete(b, nil, done "delete"), true)
  settle()
  check("delete: done", told.delete, "true nil")
  if bank0 == 1 then performance.delete(1, nil, done "default") end
  settle()
  check("delete: the default", told.default, "nil the default performance cannot be deleted")

  -- the JSON export: gathered in steps, then written
  local json = performance.export_current(done "export")
  check("export: not at once", lfs.attributes(json), nil)
  local _, passes = settle()
  check("export: done", told.export, "true nil")
  check("export: in steps", passes > 2, true)
  check("export: the same", datafile.read(json) == performance.export_text(), true)
  os.remove(json)

  -- a script's settings
  _G.test_set = nil
  check("settings: the script", scripts.load("t_set", [[
    local performance = require "performance"
    _G.test_set = { applied = 0 }
    _G.test_set.cfg = performance.script_settings("t_set", {
      copies = { 0, 0, 7 }, rate = { 0.5, 0.1, 4 }, on = { false } },
      function(cfg) _G.test_set.applied, _G.test_set.copies = _G.test_set.applied + 1, cfg.copies end)
  ]]), true)
  local cfg = _G.test_set.cfg
  local function values() return ("%s %s %s"):format(cfg.copies, cfg.rate, tostring(cfg.on)) end
  check("settings: the defaults", values(), "0 0.5 false")
  check("settings: the defaults not saved", performance.capture().scripts, nil)
  cfg.rate, cfg.on = 2, true
  local saved = performance.capture().scripts.t_set
  check("settings: what differs saved", ("%s %s %s"):format(saved.copies, saved.rate, tostring(saved.on)), "nil 2 true")
  performance.apply_table { scripts = { t_set = { copies = 99, rate = "fast", on = true } } }
  settle()
  check("settings: held to their ranges", values(), "7 0.5 true")
  check("settings: apply run, with them", _G.test_set.applied .. " " .. _G.test_set.copies, "1 7")
  performance.apply_table { scripts = { t_set = { copies = 2.6 } } }
  settle()
  check("settings: whole", values(), "3 0.5 false")
  check("settings: the range", table.concat({ performance.setting_range(cfg, "copies") }, " "), "0 7 0")
  performance.apply_table {}
  settle()
  check("settings: a performance without them", values(), "0 0.5 false")

  -- the same in rows, with a menu made of them
  check("rows: the script", scripts.load("t_rows", [[
    local performance, menu = require "performance", require "menu"
    _G.test_rows = { changed = "" }
    _G.test_rows.cfg = performance.script_settings("t_rows", {
      { "mode", "choice", "Off", choices = { "Off", "Up", "Down" } }, { "hold", "bool", false },
      { "gate_time", "number", 50, min = 5, max = 100, label = "Gate" }, { "steps", "data", {} } },
      nil, function(_, key) _G.test_rows.changed = _G.test_rows.changed .. key .. " " end)
    _G.test_rows.menu = menu.settings("Rows", _G.test_rows.cfg)
  ]]), true)
  local r = _G.test_rows
  local function rows() return ("%s %s %s %d"):format(r.cfg.mode, tostring(r.cfg.hold), r.cfg.gate_time, #r.cfg.steps) end
  check("rows: the defaults, not saved", rows() .. tostring(performance.capture().scripts), "Off false 50 0nil")
  check("rows: the menu", #r.menu.menu .. " " .. r.menu.menu[1].name .. " " .. r.menu.menu[3].name, "3 Mode Gate")
  local item = r.menu.menu[1].handler
  item.set()(3)
  local shown = item.get({})
  check("rows: set in the menu", rows() .. " " .. shown.value .. " " .. shown.text, "Down false 50 0 3 Down")
  check("rows: set by name", performance.set_setting(r.cfg, "gate_time", 500) and r.cfg.gate_time .. " " .. r.changed, "100 mode gate_time ")
  check("rows: not one", select(2, performance.set_setting(r.cfg, "mode", "Sideways")), "mode: Sideways is not one of Off, Up, Down")
  r.cfg.steps[1] = 7
  local kept = performance.capture().scripts.t_rows
  r.cfg.steps[1] = 8
  check("rows: saved by name, the data as it was", kept.mode .. " " .. kept.steps[1], "Down 7")
  performance.apply_table { scripts = { t_rows = { mode = 2, hold = 1, steps = "none" } } }
  settle()
  check("rows: a switch as 0 or 1; a choice's place is not one of it", rows(), "Off true 50 0")
  performance.apply_table { scripts = { t_rows = { mode = "DOWN", steps = { 1, 2 } } } }
  settle()
  check("rows: read again", rows(), "Down false 50 2")
  scripts.unload("t_rows")
  _G.test_rows = nil

  -- data that cannot be written: dropped, and named; the rest saved
  cfg.copies = 4
  local n0 = fault.problem_count
  local bad = hooks.on("performance.save", function(_, extra)
    extra.t_bad = { fn = print }
    extra.t_loop = {}
    extra.t_loop.t = extra.t_loop
  end)
  local got = performance.capture().scripts
  check("bad data: the rest saved", got.t_set.copies == 4 and got.t_bad == nil and got.t_loop == nil, true)
  check("bad data: said", fault.problem_count - n0, 2)
  check("bad data: named", fault.problems[#fault.problems].text:match("^t_%a+") ~= nil, true)
  performance.capture()
  check("bad data: said once", fault.problem_count - n0, 2)
  hooks.off("performance.save", bad)

  -- the data of a script that is not loaded, and the TGs this Pi does not play
  local tgs, max = {}, synth.tg_count()
  for t = 1, max + 2 do tgs[t] = { channel = 1, volume = 40 + t } end
  performance.apply_table { tg = tgs, scripts = { t_set = { copies = 5 }, t_gone = { x = 1 } } }
  settle()
  scripts.unload("t_set")
  local c = performance.capture()
  check("not loaded: its data kept", c.scripts.t_set.copies == 5 and c.scripts.t_gone.x == 1, true)
  check("more TGs: kept", #c.tg == max + 2 and c.tg[max + 2].volume == 42 + max, true)
  performance.save_as()
  settle()
  local p = perffile.load(path_a, max + 2)
  check("saved: both", p.scripts.t_gone.x == 1 and p.tg[max + 2].volume == 42 + max, true)
  performance.apply_table { tg = { { channel = 1 } } }
  settle()
  c = performance.capture()
  check("the next performance: neither", #c.tg == max and c.scripts == nil, true)
  _G.test_set = nil

  -- a bank that is not on the card: bank 1, whatever was before, and said
  local missing = 999
  while synth.bank_valid(missing) do missing = missing + 1 end
  local two = synth.bank_next(1, true)
  synth.set(1, "bank", two)
  n0 = fault.problem_count
  performance.apply_table { tg = { { channel = 1, bank = missing, voice = 3 } } }
  settle()
  check("a missing bank: bank 1", synth.get(1, "bank"), 1)
  check("a missing bank: said", fault.problem_count - n0, 1)
  -- ... but with the voice in the file, as most performances have it: it plays as it was saved, no problem
  synth.voice_random(1)
  local own = synth.voice_hash(1)
  local whole = performance.capture()
  whole.tg[1].bank = missing
  n0 = fault.problem_count
  performance.apply_table(whole)
  settle()
  check("a missing bank, its voice there: the voice", synth.voice_hash(1), own)
  check("a missing bank, its voice there: no problem", fault.problem_count - n0, 0)
  -- a route that cannot be is dropped: a problem, not a line of the log alone
  whole.tg[1].bank = 1
  whole.mod = { routes = { { source = "mod_wheel", target = "cutof", amount = 1 } } }
  performance.apply_table(whole)
  settle()
  check("a route dropped: said", fault.problem_count - n0, 1)
  check("a route dropped: which", fault.problems[#fault.problems].text:match("^routes%[1%]") ~= nil, true)

  -- the console says what plays, by name, and how a load and a save ended (P17's display)
  do
    local hooks, console = require "hooks", require "console"
    local said = {}
    local function hear(text) said[#said + 1] = text end
    hooks.on("print", hear, { owner = false })
    local function ask(line)
      said = {}
      console.execute(line)
      settle()
      return table.concat(said, "|")
    end
    local now = performance.where()
    local name = performance.name()
    local where = ("%d %s, of bank %d "):format(now.id, name, now.bank)
    check("console: perf", ask("perf"):find("performance " .. where, 1, true) ~= nil, true)
    check("console: perf list", ask("perf list"):find(("%d %s"):format(now.id, performance.name(now.id)), 1, true) ~= nil, true)
    check("console: perf load", ask("perf load " .. now.id):find("perf: loaded: " .. now.id .. " ", 1, true) ~= nil, true)
    check("console: perf load, one that is not there", ask("perf load 9999"):find("perf: not loaded: no performance 9999", 1, true) ~= nil, true)
    check("console: perf save", ask("perf save"):find("perf: saved: " .. now.id .. " ", 1, true) ~= nil and said[#said]:find("(SD:/", 1, true) ~= nil, true)
    check("console: set", ask("set midi.program_change false"):find("applied, till power off", 1, true) ~= nil, true)
    console.execute("set midi.program_change default")
    hooks.off("print", hear)
  end

  -- its name, where the file has none: the start-up performance's, and what the patch editor sends
  do
    local file, was = perffile.DefaultFile, datafile.read(perffile.DefaultFile)
    local called = performance.name(a)
    performance.select(a)
    settle()
    performance.save_as(true)
    settle()
    check("start-up: called as it was", performance.name(), called)
    check("start-up: in bank 1's list too", performance.bank() == 1 and performance.name(1), called)
    check("start-up: in its file", perffile.load(file, 1).name, called)
    performance.reload()
    settle()
    check("start-up: loaded again", performance.name(), called)
    performance.bank_select(bank0)
    performance.select(a)
    settle()
    performance.apply_table { name = "Beat One", tg = { { channel = 1 } } }
    settle()
    check("sent: its name", performance.name(), "Beat One")
    check("sent: offered to a new one", performance.new_name(), "Beat One")
    check("sent: in what is got back", performance.capture().name, "Beat One")
    performance.save_as()
    settle()
    check("sent, saved over a file: called as that", performance.name() == called and perffile.load(path_a, 1).name, "")
    if was then datafile.write(file, was) else os.remove(file) end
    performance.select(1, nil, nil, 1)
    settle()
    performance.bank_select(bank0)
    performance.select(a)
    settle()
  end

  -- a voice on a wave that a script the performance loads defines
  lfs.mkdirs(scripts.LibraryDir)
  local lib = scripts.LibraryDir .. "/t_wave.lua"
  datafile.write(lib, 'assert(require("waves").define("t_glassy", function(n) return n < 4 and 1 / n or 0 end))\n')
  performance.apply_table { load_scripts = "t_wave",
    tg = { { channel = 1, voice_data = { ops = { { wave = "t_glassy" } } } } } }
  settle()
  check("a library script's wave", (synth.wave(1, 1)), "t_glassy")

  -- as it was
  performance.delete(a)
  settle()
  performance.apply_table(before, where0)
  settle()
  os.remove(lib)
  check("as it was", performance.current() == id0 and performance.where().path == where0.path, true)

  return check.done()
end

return M
