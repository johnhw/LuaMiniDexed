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
local native = require "native"
local perffile = require "perffile"
local performance = require "performance"
local scripts = require "scripts"
local synth = require "synth"
local hash = require "tests.hash"

local M = {}

local function settle()                 -- the passes it took, or nil
  local limit, n = native.md_clock_us() + 10000000, 0
  while performance.busy() do
    if native.md_clock_us() > limit then return nil end
    native.md_watchdog_kick()
    performance.tick()
    n = n + 1
  end
  return n
end

function M.run(log)
  local h = hash.new()
  local count, failed = 0, 0
  local function check(name, got, want)
    count = count + 1
    if got ~= want then
      failed = failed + 1
      log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
    end
    h:add(name):add(tostring(got))
  end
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
  local last, replace = performance.last(), datafile.replace
  datafile.replace = function(tmp) os.remove(tmp) return nil, "the card is full" end
  performance.save_new("Req Full", done "full")
  settle()
  datafile.replace = replace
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
  local passes = settle()
  check("export: done", told.export, "true nil")
  check("export: in steps", passes > synth.tg_count(), true)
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

  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
