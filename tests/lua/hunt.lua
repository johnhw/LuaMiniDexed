-- Test of the faults a bug hunt found (December 2026), each as it would
-- have shown: run with the console command "test hunt".
--
--   data files     a file that changes string.format changes its own
--   JSON           a table of a list and names, LFOs by number, an empty
--                  TG: written and read back the same
--   tuning         a mapping of a billion keys, a NaN reference: refused
--   NaN            the master volume and a target given NaN: unchanged
--   notes          a key up after the note shift or the note filter
--                  changed: the note ends
--   event queue    far-off notes filling a TG's pending list: a panic and
--                  a note after it still act at once
--   require        a module that failed once may load again
--   hooks          a hook that inputs a message: the later hooks see theirs;
--                  MiniDexed's handler running as a script loads: its own
--   directories    listings left with break: listing still works
--   names          a voice name with ESC: shown with a space
--   buttons        a double click whose second release comes late
--
-- Leaves TG 1 as the performance had it, silent.

local N = require "native"
local S = require "synth"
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
  -- a section that throws (the fault, as it was) fails, and the next runs
  local function section(name, fn)
    local ok, err = pcall(fn)
    if not ok then check(false, name .. ": " .. tostring(err):gsub("^.-:%d+: ", "")) end
  end

  -- TG 1 on a channel of its own: the MIDI checks play on it
  local midi = require "midi"
  local ch = S.get(1, "channel")
  ch = type(ch) == "number" and ch or 1
  S.set(1, "channel", ch)

  -- data files
  section("data files", function()
    local datafile = require "datafile"
    local t = datafile.run("string.format = function() return 'x' end; math.floor = nil; return { a = 1 }",
               "evil.lua", {})
    check(t and t.a == 1, "data file: runs")
    check(("%d"):format(5) == "5" and math.floor(1.5) == 1, "data file: the libraries are its own")
  end)

  -- JSON
  section("JSON", function()
    local perfjson, json = require "perfjson", require "json"
    local text = perfjson.text("performance", {
      tg = { { response = { velocity = { { 0, 10 }, { 64, 80 }, interp = "cubic" } } } },
      mod = { lfos = { [2] = { hz = 1 } } } })
    local back = perfjson.read(text, "performance")
    local v = back and back.tg[1].response.velocity
    check(v and v[1][2] == 10 and v[2][1] == 64 and v.interp == "cubic", "JSON: a list and names")
    check(back and back.mod.lfos[2] and back.mod.lfos[2].hz == 1, "JSON: LFOs by number")
    check(json.decode(perfjson.text("tg", json.object({}))) ~= nil, "JSON: an empty TG")
  end)

  -- tuning
  section("tuning", function()
    local tuning = require "tuning"
    local scl = "! x\nx\n1\n2/1\n"
    local t0 = N.md_clock_us()
    local ok = tuning.scala(scl, "1000000000\n0\n127\n60\n69\n440\n1\n")
    check(ok == nil and N.md_clock_us() - t0 < 100000, "tuning: a billion keys refused")
    check(tuning.scala(scl, "0\n0\n127\n60\n69\nnan\n1\n") == nil, "tuning: a NaN reference refused")
  end)

  -- NaN
  section("NaN", function()
    local volume = S.master_volume()
    S.set_master_volume(0 / 0)
    check(S.master_volume() == volume, "NaN: the master volume unchanged")
    check(require("actions").set("master_volume", 0 / 0) == nil, "NaN: a target refuses it")
    check(S.master_volume() == volume, "NaN: still unchanged")
  end)

  -- notes
  section("notes", function()
    N.md_tg_control(1, require("targets").Control.panic, 0)
    wait_ms(10)
    local shift = S.get(1, "note_shift")
    N.md_tg_keydown(1, 60, 100)
    wait_ms(10)
    S.set(1, "note_shift", 12)
    N.md_tg_keyup(1, 60)
    wait_ms(10)
    check(down(1) == 0, "notes: the shift changed, the key up ends the note")
    S.set(1, "note_shift", shift)
    local every, offset = S.tgs[1].note_every, S.tgs[1].note_offset
    midi.input("test", 0x90 + ch - 1, 61, 100)
    wait_ms(10)
    S.tgs[1].note_every, S.tgs[1].note_offset = 2, 0    -- (even notes only, as synth.note_filter keeps it)
    midi.input("test", 0x80 + ch - 1, 61, 0)
    wait_ms(10)
    check(down(1) == 0, "notes: the filter changed, the note off ends the note")
    S.tgs[1].note_every, S.tgs[1].note_offset = every, offset
  end)

  -- event queue
  section("event queue", function()
    for i = 1, 140 do N.md_tg_keys(require("ffi").new("int16_t[3]", 1, 30 + i % 60, 100), 1, 5000000) end
    wait_ms(10)
    N.md_tg_control(1, require("targets").Control.panic, 0)
    N.md_tg_keydown(1, 72, 100)
    wait_ms(30)
    check(down(1) == 1, "event queue: a note after far-off ones plays at once")
    N.md_tg_control(1, require("targets").Control.panic, 0)
    wait_ms(30)
    check(down(1) == 0, "event queue: the panic ends it")
  end)

  -- require
  section("require", function()
    package.preload["tests.hunt_bad"] = function() error("once") end
    local _, e1 = pcall(require, "tests.hunt_bad")
    package.preload["tests.hunt_bad"] = function() return { fine = true } end
    local ok2, m = pcall(require, "tests.hunt_bad")
    check(tostring(e1):find("once") and ok2 and m.fine, "require: a module that failed loads later")
    package.loaded["tests.hunt_bad"], package.preload["tests.hunt_bad"] = nil, nil
  end)

  -- hooks: a hook that inputs a message
  section("hooks", function()
    local hooks = require "hooks"
    local seen = {}
    local function a(_, note, _, msg)
      if msg.device == "test" then midi.input("virtual", 0x90 + ch - 1, note + 4, 100) end
    end
    local function b(_, note, _, msg) seen[#seen + 1] = msg.device .. " " .. note end
    hooks.on("midi.note_on", a, { name = "hunt a", order = 0 })
    hooks.on("midi.note_on", b, { name = "hunt b", order = 1 })
    midi.input("test", 0x90 + ch - 1, 60, 100)
    hooks.off("midi.note_on", "hunt a")
    hooks.off("midi.note_on", "hunt b")
    midi.input("test", 0x80 + ch - 1, 60, 0)
    midi.input("test", 0x80 + ch - 1, 64, 0)
    check(seen[#seen] == "test 60", "hooks: the later hook sees its own message (" .. tostring(seen[#seen]) .. ")")
    -- MiniDexed's handler running as a script loads
    local owner, current = hooks.owner, hooks.current
    hooks.owner, hooks.current = "script", false
    check(hooks.owner_now() == nil, "hooks: MiniDexed's handler makes MiniDexed's")
    hooks.current = nil
    check(hooks.owner_now() == "script", "hooks: the script loading makes its own")
    hooks.owner, hooks.current = owner, current
  end)

  -- directories
  section("directories", function()
    local lfs = require "lfs"
    for _ = 1, 12 do
      for _ in lfs.dir("SD:/") do break end
    end
    local n = 0
    local okd = pcall(function() for _ in lfs.dir("SD:/") do n = n + 1 end end)
    check(okd and n > 0, "directories: listing works after 12 left part way")
  end)

  -- names
  section("names", function()
    local voice = require("ffi").new("uint8_t[156]")
    N.md_tg_voice_get(1, voice)
    local saved = require("ffi").new("uint8_t[156]")
    require("ffi").copy(saved, voice, 156)
    voice[145], voice[146] = 27, 10
    S.voice_load(1, voice)
    check(not S.voice_name(1):find("[%c]"), "names: control characters shown as spaces")
    S.voice_load(1, saved)
  end)

  -- buttons
  section("buttons", function()
    local buttons = require "buttons"
    local btn = buttons.new { double = 400, long = 400, click = "click", double_click = "double",
            long_press = "long" }
    local fired = {}
    local function at(level, ms)
      local r = buttons.step(btn, level, ms)
      if r then fired[#fired + 1] = r end
    end
    at(1, 0); at(0, 1000); at(1, 1150); at(0, 1300)
    for ms = 1310, 1420, 10 do at(0, ms) end
    at(1, 1420)
    for ms = 1430, 2000, 10 do at(1, ms) end
    check(table.concat(fired, ",") == "double", "buttons: a late second release still double clicks (" ..
          table.concat(fired, ",") .. ")")
  end)

  N.md_tg_control(1, require("targets").Control.panic, 0)
  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
