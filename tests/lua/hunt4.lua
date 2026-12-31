-- Test of the faults the fourth bug hunt found (December 2026), each as it
-- would have shown: run with the console command "test hunt4".
--
--   debug          a script's global "debug = true" (a flag): MIDI still
--                  plays, timed tasks still run, data files still read; and
--                  the main loop runs a pass with it set after the test (it
--                  halted the Pi: the next command never ran)
--   sched          a NaN time is refused; a task added after one is not
--                  held back
--   tempo          a tempo.after task due past a DAW's loop end (Song
--                  Position back to 0) still runs
--   scripts        an empty script sent (not read from the card) loads;
--                  one on the card that is empty, or cannot be read, gives
--                  way to its last good version
--
-- Leaves TG 1 as the performance had it, silent.

local N = require "native"
local S = require "synth"
local ffi = require "ffi"

local M = {}

local wait_ms = require("tests.pump").wait

-- The notes TG tg's voices sound, sorted
local function sounding(tg)
  local info, notes = ffi.new("md_voice"), {}
  for v = 1, N.md_tg_voices(tg) do
    if N.md_tg_voice_info(tg, v, info) ~= 0 and info.note >= 0 and info.sounding ~= 0
       and info.down ~= 0 then
      notes[#notes + 1] = info.note
    end
  end
  table.sort(notes)
  return table.concat(notes, " ")
end

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks.ok
  local function section(name, fn)
    local ok, err = pcall(fn)
    if not ok then check(false, name .. ": " .. tostring(err):gsub("^.-:%d+: ", "")) end
  end
  local sched = require "sched"

  section("debug", function()
    local events, datafile = require "events", require "datafile"
    local ch = S.get(1, "channel")
    ch = type(ch) == "number" and ch or 1
    local function inject(...)
      local bytes = { ... }
      local buf = ffi.new("uint8_t[?]", #bytes, bytes)
      assert(N.md_midi_inject("umidi1", buf, #bytes, 0) ~= 0)
      events.drain()
    end
    local now = 0
    local s = sched.new(function() return now end)
    local ran = false
    s:after(1, function() ran = true end)

    local saved = debug
    rawset(_G, "debug", true)
    local ok, heard, t = pcall(function()
      inject(0x90 + ch - 1, 62, 100)
      wait_ms(30)
      local notes = sounding(1)
      inject(0x80 + ch - 1, 62, 0)
      now = 2000
      s:run()
      return notes, datafile.run("return { a = 1 }", "x", {})
    end)
    rawset(_G, "debug", saved)
    wait_ms(30)
    check(ok, "debug: no error (" .. (ok and "" or tostring(heard):gsub("^.-:%d+: ", "")) .. ")")
    check(ok and heard == "62", "debug: a note on plays (" .. tostring(heard) .. ")")
    check(ran, "debug: a timed task runs")
    check(ok and type(t) == "table" and t.a == 1, "debug: a data file reads")
  end)

  section("sched", function()
    local now = 0
    local s = sched.new(function() return now end)
    local ran = false
    s:after(600000, function() end)
    local ok = pcall(s.after, s, 0 * math.huge, function() end)
    check(not ok, "sched: a NaN time refused")
    s:after(700000, function() end)
    s:after(10, function() ran = true end)
    now = 20000
    s:run()
    check(ran, "sched: a task after them runs on time")
  end)

  section("tempo", function()
    local tempo = require "tempo"
    local now = 0
    local t = tempo.new(function() return now end, function() end)
    t.source_set = "midi"
    local period = 60e6 / 120 / 24
    local k = 0
    local function clock() now = k * period t:midi(0xF8, now) t:run() k = k + 1 end
    t:midi(0xFA, 0)
    for _ = 0, 93 do clock() end               -- to beat 3.875
    local done = false
    t:after(0.25, function() done = true end)  -- at 4.125: past the loop's end
    local clocks
    for loop = 1, 2 do
      if not done then
        t:midi(0xF2, now, 0, 0)                -- back to 0
        for i = 1, 94 do
          clock()
          if done and not clocks then clocks = i + (loop - 1) * 94 end
        end
      end
    end
    check(done and clocks <= 8, "tempo: tempo.after past a loop's end runs (" ..
          tostring(clocks) .. " clocks on)")
  end)

  section("scripts", function()
    local scripts = require "scripts"
    local ok, err = scripts.load_file("hunt4_empty", "")
    check(ok == true, "scripts: an empty script sent loads (" .. tostring(err) .. ")")
    scripts.unload("hunt4_empty")
  end)

  do
    local scripts, lfs = require "scripts", require "lfs"
    local name = "hunt4_card"
    local path = scripts.Dir .. "/" .. name .. ".lua"
    local function put(text)
      local f = assert(io.open(path, "wb"))
      f:write(text)
      f:close()
    end
    local function from()
      local s = scripts.loaded[name]
      scripts.unload(name)
      return s and s.from or "none"
    end
    section("scripts", function()
      lfs.mkdir(scripts.Dir)
      put("return {}")
      check(scripts.load_file(name) == true, "scripts: one on the card loads, and is kept")
      local probation = scripts.Probation
      scripts.unload(name)
      scripts.Probation = 0.01
      scripts.load_file(name)
      scripts.Probation = probation
      require("tests.pump").wait(30, require("sched").run)
      require "tests.written"()
      check(scripts.load_file(name) == true and from() == path, "scripts: one on the card loads")
      put("")
      scripts.load_file(name)
      check(from() == path .. ".bak", "scripts: an empty one: the last good version loads")
      os.remove(path)
      lfs.mkdir(path)
      scripts.load_file(name)
      check(from() == path .. ".bak", "scripts: one that cannot be read: the last good version loads")
    end)
    lfs.rmdir(path)
    os.remove(path)
    os.remove(path .. ".bak")
    scripts.errors[name] = nil
  end

  -- After the test: the main loop runs its next pass with debug set (it
  -- halted the Pi: the suite's next command would not run), and this puts
  -- it back
  local saved = debug
  rawset(_G, "debug", true)
  sched.after(0, function() rawset(_G, "debug", saved) end)

  return checks.done()
end

return M
