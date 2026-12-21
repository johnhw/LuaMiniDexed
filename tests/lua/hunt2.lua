-- Test of the faults the second bug hunt found (December 2026), each as it
-- would have shown: run with the console command "test hunt2".
--
--   sched          a task that unloads its own script stops; a System
--                  Reset keeps the tasks marked keep (MiniDexed's own)
--   hooks          hooks.off(point, nil) removes nothing; a script's
--                  hooks.off by name removes only its own
--   probation      a failure of a replaced script does not undo the
--                  version loaded after it
--   reset          the scripts the performance needs are loaded again
--   modulation     an infinite depth or LFO period: refused; no NaN
--   OSC            NaN to a mapped note: ignored, not an error
--   data files     a save cut short between its renames: the old file
--                  back; a key "goto": read back
--   JSON           a float written so that it reads back the same
--   performances   a performance that is not there: the current one stays
--   channels       a TG's channel changed with a key down: the note ends
--   PC keyboard    a key's note off where its note on went
--
-- Leaves TG 1 as the performance had it, silent.

local N = require "native"
local S = require "synth"
local ffi = require "ffi"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

local function down(tg) return select(2, S.voice_count(tg)) end

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(cond, what)
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end
  local function section(name, fn)
    local ok, err = pcall(fn)
    if not ok then check(false, name .. ": " .. tostring(err):gsub("^.-:%d+: ", "")) end
  end
  local hooks = require "hooks"
  local scripts = require "scripts"
  local fault = require "fault"

  section("sched", function()
    local sched = require "sched"
    local now = 0
    local s = sched.new(function() return now end)
    local runs = 0
    hooks.owner = "t_h2s"
    s:every(1, function()
      runs = runs + 1
      s:release("t_h2s")        -- (its script unloaded, from its own task)
    end)
    hooks.owner = nil
    for _ = 1, 3 do now = now + 1000; s:run() end
    check(runs == 1, "sched: a task that releases its own script stops")

    local kept, dropped = 0, 0
    s:after(1, function() kept = kept + 1 end).keep = true
    s:after(1, function() dropped = dropped + 1 end)
    s:reset()
    now = now + 2000; s:run()
    check(kept == 1 and dropped == 0, "sched: a reset keeps the tasks marked keep, only")
  end)

  section("hooks", function()
    local function a() end
    local function b() end
    hooks.on("t.h2", a, { owner = "t_h2a" })
    hooks.on("t.h2", b, { name = "n", owner = "t_h2b" })
    check(hooks.off("t.h2", nil) == false and #hooks.lists["t.h2"] == 2,
          "hooks: off(nil) removes nothing")
    hooks.owner = "t_h2a"
    check(not hooks.off("t.h2", "n") and #hooks.lists["t.h2"] == 2,
          "hooks: a script's off by name leaves another's")
    hooks.owner = nil
    hooks.remove_owner("t_h2a")
    hooks.remove_owner("t_h2b")
  end)

  section("probation", function()
    local bad = "require('hooks').on('t.h2u', function() error('t_h2u') end)\n"
    local good = "return {}\n"
    scripts.load("t_h2u", bad)
    scripts.load("t_h2u", bad .. "-- v2\n")
    hooks.run("t.h2u")          -- v2 fails: it would be undone at the next poll
    scripts.load("t_h2u", good) -- v3, before that poll
    scripts.poll()
    local s = scripts.loaded["t_h2u"]
    check(s ~= nil and s.source == good, "probation: a newer version is not undone")
    scripts.unload("t_h2u")
    scripts.errors["t_h2u"] = nil
  end)

  section("reset", function()
    local performance = require "performance"
    local saved = performance.load_scripts
    check(scripts.store("t_h2need", "return {}\n", true), "reset: a library script stored")
    performance.set_load_scripts("t_h2need")
    check(scripts.is_loaded("t_h2need"), "reset: the performance's script loaded")
    scripts.reset()
    check(scripts.is_loaded("t_h2need"), "reset: and loaded again after a System Reset")
    performance.set_load_scripts(saved)
    scripts.unload("t_h2need")
    scripts.delete("t_h2need")
  end)

  section("modulation", function()
    local mm = require "modmatrix"
    check(mm.route { source = "mod_wheel", target = "cutoff", depth = 1 / 0 } == nil,
          "modulation: an infinite depth is refused")
    check(mm.route { source = "mod_wheel", target = "cutoff", depth = 0 / 0 } == nil,
          "modulation: a NaN depth is refused")
    check(mm.lfo(1, { beats = 1 / 0 }) == nil, "modulation: an infinite LFO period is refused")
    check(mm.lfo(1, { rate = 1, phase = 0 / 0 }) == nil, "modulation: a NaN phase is refused")
    mm.lfo(1, nil)
  end)

  section("OSC", function()
    local osc = require "osc"
    local errors = 0
    for _, n in pairs(fault.counts) do errors = errors + n end
    osc.map["/t_h2/note"] = { note = 60 }
    osc.handle(osc.message("/t_h2/note", osc.float(0 / 0)), 0x7F000001, 9000)
    osc.map["/t_h2/note"] = nil
    local after = 0
    for _, n in pairs(fault.counts) do after = after + n end
    check(after == errors and down(1) == 0, "OSC: NaN to a mapped note is ignored")
  end)

  section("data files", function()
    local datafile = require "datafile"
    local path = "SD:/t_h2.lua"
    os.remove(path)
    local f = io.open(path .. datafile.Old, "wb")
    f:write("return { a = 1 }\n")
    f:close()
    check(datafile.read(path) == "return { a = 1 }\n", "data files: the old file back after a cut save")
    check(datafile.write(path, "return { a = 2 }\n") and datafile.write(path, "return { a = 3 }\n"),
          "data files: written over")
    check(io.open(path .. datafile.Old, "rb") == nil, "data files: no old file left")
    local t = datafile.run("return " .. datafile.serialize({ ["goto"] = 1, ["end"] = 2 }), "t_h2", {})
    check(type(t) == "table" and t["goto"] == 1 and t["end"] == 2, "data files: keys that are keywords")
    os.remove(path)
  end)

  section("JSON", function()
    local json = require "json"
    local v = 77 / 127
    local t = json.decode(json.encode({ v = v, big = 2 ^ 60 + 2 ^ 8 }))
    check(t.v == v and t.big == 2 ^ 60 + 2 ^ 8, "JSON: floats read back the same")
  end)

  section("performances", function()
    local performance = require "performance"
    local current = performance.current()
    performance.select(0)
    performance.select(9999)
    for _ = 1, 200 do
      if not performance.busy() then break end
      performance.tick()
    end
    check(performance.current() == current, "performances: one that is not there leaves the current one")
  end)

  section("channels", function()
    local ch = S.get(1, "channel")
    ch = type(ch) == "number" and ch or 1
    S.set(1, "channel", ch)
    N.md_tg_keydown(1, 60, 100)
    wait_ms(30)
    local held = down(1)
    S.set(1, "channel", ch % 16 + 1)
    wait_ms(30)
    check(held == 1 and down(1) == 0, "channels: a channel change ends the notes held")
    S.set(1, "channel", ch)
  end)

  section("PC keyboard", function()
    local pk = require "pckeyboard"
    local code, note
    for c, n in pairs(pk.Keys) do
      if not code or c < code then code, note = c, n end
    end
    local sent = {}
    local parse = pk.new(function(msg) sent[#sent + 1] = ("%02X %d"):format(msg[0], msg[1]) end)
    local report = ffi.new("uint8_t[7]")
    local played = pk.note(code)
    report[1] = code
    parse(report, 7)
    pk.Keys[code] = note + 1    -- (remapped while held)
    report[1] = 0
    parse(report, 7)
    pk.Keys[code] = note
    check(#sent == 2 and sent[2]:sub(-#tostring(played)) == tostring(played)
          and sent[2]:sub(1, 1) == "8", "PC keyboard: a note off where its note on went")
  end)

  N.md_tg_control(1, require("targets").Control.panic, 0)
  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
