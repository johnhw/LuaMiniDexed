-- Test of the faults the fifth bug hunt found in the Lua over the sound
-- (December 2026), each as it would have shown: run with the console
-- command "test hunt5-synthlua".
--
--   reset          after a full reset the engine has every TG setting at its
--                  default, as the menus show, with no performance that loads
--   route          a route's target moved again once a setting or a voice
--                  was applied over it, its source still
--   setting        what a route moves in steps is stored, dumped, captured,
--                  stepped and set as its setting
--   program        a bank select and program change on the performance
--                  channel, together, load that bank's performance
--   load           a performance whose response has a point left out, and a
--                  section that fails: the rest is loaded all the same; one
--                  that fails before it is applied leaves the current one's file
--   checkpoint     one asked for while a performance loads has all of it
--   panic          loading a performance is no MIDI panic (which stops the
--                  saving of a recording)
--   fade           a load, or a System Reset, that no chunk of audio saw (the
--                  gain still 1) fades the output back in: it was left silent
--   wave           a script's wave loaded again with other harmonics plays them
--   bank           a bank received is compared with those read, not with
--                  every file on the card
--   tuning         an MTS note change put back puts back the notes it moved
--   gains          a System Reset takes a script's operator gains away
--   master         the master compressor is a target, and its menu works
--   detune         turned down past its lowest by a relative encoder: stays there
--   midifile       a recording's MIDI file made in steps is the one made at once
--   reload         the current performance loaded again as its file has it, by
--                  the action perf_reload
--   delete         the current performance deleted, in a bank with no number
--                  1: the bank's first is loaded; the last one: none is
--
-- Puts the performance back as it was.

local N = require "native"
local S = require "synth"
local config = require "config"
local curves = require "curves"
local datafile = require "datafile"
local lfs = require "lfs"
local midi = require "midi"
local modmatrix = require "modmatrix"
local perffile = require "perffile"
local performance = require "performance"
local hash = require "tests.hash"

local M = {}

-- The main loop's passes that matter here, for ms or until done() is true
-- (in 10 s, or never)
local function passes(ms, done)
  local t0 = N.md_clock_us()
  local limit = done and 10000 or ms
  repeat
    N.md_watchdog_kick()
    modmatrix.run()
    performance.tick()
    if done and done() then return true end
  until N.md_clock_us() - t0 > limit * 1000
  return not done
end
local function settle() return passes(0, function() return not performance.busy() end) end

function M.run(log)
  local h = hash.new()
  local failed, count = 0, 0
  local function check(what, got, want)
    count = count + 1
    local ok = got == want
    h:add(what .. (ok and " ok" or " FAILED"))
    if not ok then
      failed = failed + 1
      log(("FAILED %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
    end
  end
  local function section(name, fn)
    local ok, err = pcall(fn)
    if not ok then check(name .. ": " .. tostring(err):gsub("^.-:%d+: ", ""), "failed", "run") end
  end

  settle()
  local before, where0 = performance.capture(), performance.where()

  section("reset", function()
    S.set(1, "volume", 0)
    S.set(1, "cutoff", 5)
    S.set(1, "mono", true)
    S.set(1, "note_high", 10)
    S.param(1, "expression", 0)
    require("native").restarted = true
    local ok, err = pcall(S.boot, config.current)
    require("native").restarted = false
    check("reset: no error", ok or err, true)
    for _, name in ipairs { "volume", "cutoff" } do
      check("reset: " .. name, curves.applied(name, 1), S.params[name].default)
    end
    check("reset: expression", curves.value(curves.TargetTGParam, 1, S.params.expression.id, 1, true), 127)
    check("reset: mono", S.get(1, "mono"), false)
    check("reset: note_high", S.get(1, "note_high"), 127)
  end)

  local x = 1                           -- the routes' source
  local function source() return x end

  section("route", function()
    S.set(1, "cutoff", 80)
    local r1 = assert(modmatrix.route { source = source, target = "cutoff", tg = 1, depth = 40 })
    local r2 = assert(modmatrix.route { source = source, target = "op1.gain", tg = 1, depth = -60 })
    passes(60)
    check("route: moved", curves.applied("cutoff", 1), 99)
    S.set(1, "cutoff", 70)
    passes(60)
    check("route: after the setting", curves.applied("cutoff", 1), 99)
    S.voice_select(1, 5)
    passes(60)
    check("route: after a voice load", curves.applied("op1.gain", 1), -60)
    modmatrix.remove(r1)
    modmatrix.remove(r2)
    check("route: gone", curves.applied("cutoff", 1), 70)
    check("route: polyphony refused", modmatrix.route { source = source, target = "polyphony", tg = 1 }, nil)
    check("route: a wave refused", modmatrix.route { source = source, target = "op2.wave", tg = 1 }, nil)
  end)

  section("setting", function()
    local Level = (6 - 3) * 21 + 16             -- (OP3's output level in a voice)
    S.voice_set(1, "op3.level", 50)
    local r = assert(modmatrix.route { source = source, target = "op3.level", tg = 1, depth = 30 })
    passes(20)
    check("setting: moved", S.voice_applied(1, "op3.level"), 80)
    check("setting: the voice's bytes", S.voice_bytes(1)[Level], 50)
    passes(20)
    require("actions").run("set:tg1.op3.level+1")
    passes(20)
    check("setting: stepped", S.voice_applied(1, "op3.level"), 81)
    S.voice_set(1, "op3.level", 81)
    passes(20)
    check("setting: set to the value moved", S.voice_applied(1, "op3.level"), 99)
    local voice = S.voice_bytes(1)
    passes(20)
    voice[Level] = 99
    S.voice_load(1, voice)
    passes(20)
    check("setting: a voice loaded, moved again", S.voice_applied(1, "op3.level"), 99)
    x = 0
    passes(20)
    check("setting: a voice of the value moved", S.voice_applied(1, "op3.level"), 99)
    -- (a write to the card, or anything else that is done in steps, does not stop it)
    S.voice_set(1, "op3.level", 50)
    x = 1
    local done = false
    require("jobs").add { kind = "test", fn = function()
      while not done do coroutine.yield("test") end
      return true
    end }
    passes(20)
    check("setting: moved while a job runs", performance.busy() and S.voice_applied(1, "op3.level"), 80)
    done = true
    passes(20)
    modmatrix.remove(r)
    check("setting: the route gone", S.voice_applied(1, "op3.level"), 50)
  end)

  section("wave", function()
    local hooks, waves = require "hooks", require "waves"
    local function define(h)
      hooks.as("hunt5", function() assert(waves.define("hunt5", function() return h end)) end)
      S.set_wave(1, 2, "hunt5")
      return waves.table_keys()[N.md_tg_op_table_get(1, 2)]
    end
    local first = define { 1, 0.5 }
    waves.release("hunt5")
    local again = define { 1, 0, 0.9 }
    S.set_wave(1, 2, "W1")
    waves.release("hunt5")
    check("wave: another table", first ~= nil and again ~= nil and first ~= again, true)
  end)

  section("bank", function()
    local voices = require "voices"
    local data, dir0 = ("\1"):rep(voices.BankSize), voices.Dir
    local read = {}
    local banks = { file = { "000001_a.syx", "000002_received.syx" }, dir = { "x", "x" }, highest = 2, count = 2,
                    data = setmetatable({}, { __index = function(_, i) read[#read + 1] = i return i == 2 and data or nil end }) }
    voices.Dir = "SD:/hunt5"                    -- (not there: nothing is written)
    local lfs = require "lfs"
    local absent = lfs.absent
    lfs.absent = function(path) if path:sub(1, 2) == "x/" then return false end return absent(path) end     -- (the banks' files are)
    check("bank: the same one", voices.add(banks, data, "received"), 2)
    voices.Dir, lfs.absent = dir0, absent
    check("bank: the files read", table.concat(read, " "), "2")
  end)

  section("tuning", function()
    local tuning, ffi = require "tuning", require "ffi"
    tuning.set("all", nil)
    local function note(n, to)                  -- note n tuned to note to
      tuning.mts(ffi.new("uint8_t[12]", { 0xF0, 0x7F, 0x7F, 8, 2, 0, 1, n, to, 0, 0, 0xF7 }), 12)
    end
    local before64 = tuning.get(1)[64]
    note(60, 72)
    check("tuning: kept ascending", tuning.get(1)[64], tuning.get(1)[60])
    note(60, 60)
    check("tuning: put back", tuning.get(1)[64], before64)
    tuning.start(config.current)
  end)

  section("gains", function()
    S.op_gain(1, 1, -99)
    S.amount_offset(1, 2, 40)
    for _, r in ipairs(require("hooks").resets()) do if r[1] == "operators" then r[2]() end end
    check("gains: gone", curves.applied("op1.gain", 1), 0)
    check("gains: the amounts too", curves.applied("op2.amount", 1), 0)
  end)

  section("master", function()
    local fx, targets, menu = require "fx", require "targets", require "menu"
    local was, tg = fx.get("compressor", "ratio"), S.get(1, "compressor.ratio")
    check("master: set", targets.find("master.compressor.ratio").set(nil, 7), true)
    check("master: the effect's", fx.get("compressor", "ratio"), 7)
    check("master: not the TG's", S.get(1, "compressor.ratio"), tg)
    menu.go("/Effects/Compressor/Ratio")
    menu.event("up")
    check("master: a menu step", fx.get("compressor", "ratio") > 7, true)
    menu.go("/")
    fx.set("compressor", "ratio", was)
  end)

  section("detune", function()
    local learn, midi = require "learn", require "midi"
    local file, detune, ch = learn.File, S.get(1, "detune"), S.get(1, "channel")
    learn.File = "SD:/hunt5-learn.lua"          -- (the user's left alone)
    datafile.write(learn.File, 'return { { channel = 2, cc = 74, path = "tg1.detune", mode = "relative" } }')
    learn.start(config.current)
    S.set(1, "channel", 2)
    S.set(1, "detune", -96)
    for _ = 1, 5 do midi.input("virtual", 0xB1, 74, 127) end
    check("detune: at its lowest", S.get(1, "detune"), -99)
    os.remove(learn.File)
    learn.File = file
    learn.start(config.current)
    S.set(1, "channel", ch)
    S.set(1, "detune", detune)
  end)

  section("midifile", function()
    local recmidi, midi = require "recmidi", require "midi"
    local ffi = require "ffi"
    if midi.capture then return end             -- (a recording runs)
    recmidi.start(true, true, false)
    for i = 0, 9 do
      midi.capture("hunt5", 0, ffi.new("uint8_t[3]", { i % 2 == 0 and 0x90 or 0x80, 60 + i / 2, 100 }), 3)
    end
    recmidi.pause()
    local all = recmidi.smf(-1e12, 1e12, 1)
    local size, steps = recmidi.StepEvents, 0
    recmidi.StepEvents = 1
    local co, out = coroutine.create(function() return recmidi.smf(-1e12, 1e12, 1, nil, coroutine.yield) end)
    repeat steps, out = steps + 1, select(2, coroutine.resume(co)) until coroutine.status(co) == "dead"
    recmidi.StepEvents = size
    recmidi.stop()
    check("midifile: in steps", steps > 10, true)
    check("midifile: the same", out == all and #all > 60, true)
  end)

  -- Two banks of performances: { [bank] = { [number] = a TG's settings } }
  local Banks = {
    [120] = { "volume = 11", "volume = 12" },
    [121] = { [3] = "volume = 23", [7] = "volume = 27, response = { velocity = { nil, { 127, 127 } } }" },
  }
  local function dir(b) return ("SD:/performance/%03d_Hunt5"):format(b) end
  local function file(b, n) return ("%s/%06d_P%d.lua"):format(dir(b), n, n) end
  local function volumes()
    local t = {}
    for tg = 1, math.min(N.md_tg_count(), 4) do t[tg] = S.get(tg, "volume") end
    return t[1] == t[#t] and t[1] or table.concat(t, " ")
  end
  local channel = performance.select_channel()
  section("banks", function()
    for b, list in pairs(Banks) do
      lfs.mkdirs(dir(b))
      for n, tg in pairs(list) do
        local f = assert(io.open(file(b, n), "wb"))
        f:write("return { tg = {", (" { channel = 1, " .. tg .. " },"):rep(N.md_tg_count()), " } }\n")
        f:close()
      end
    end
    performance.start(config.current)
    settle()
    performance.state.select_channel = 16
    performance.choose_bank(120)
    settle()
    performance.program(1)
    settle()
    check("program: a performance", volumes(), 12)
  end)

  section("program", function()
    performance.choose_bank(121)
    performance.program(6)
    settle()
    check("program: with its bank select", performance.where().path, file(121, 7))
    check("load: a point left out", volumes(), 27)
  end)

  section("load", function()
    table.insert(performance.Sections, 1, { "hunt5", apply = function() error("hunt5: meant", 0) end,
                                             gather = function() end })
    local ok, err = pcall(function()
      performance.choose_bank(120)
      performance.program(0)
      settle()
    end)
    table.remove(performance.Sections, 1)
    check("load: a section that fails", ok and volumes() or err, 11)
    local parse = perffile.parse
    perffile.parse = function() error("hunt5: meant", 0) end
    performance.program(1)
    settle()
    perffile.parse = parse
    check("load: one that fails is not the current one", performance.where().path, file(120, 1))
    check("load: nor applied", volumes(), 11)
  end)

  section("checkpoint", function()
    local checkpoint = require "checkpoint"
    performance.program(1)
    local tg = 1
    local first = require("cores").of(1).settings.voice_data
    local set = first.set
    first.set = function(...)           -- (asked for part way: at TG 2)
      if tg and (...) == 2 then tg = nil checkpoint.save("hunt5") end
      return set(...)
    end
    settle()
    first.set = set
    passes(100)
    require("sched").run()
    settle()
    local path = checkpoint.Dir .. "/hunt5.lua"
    local cp = datafile.run(datafile.read(path) or "return { performance = { tg = {} } }", path, {})
    local whole = tg == nil
    for t = 1, N.md_tg_count() do whole = whole and (cp.performance.tg[t] or {}).volume == 12 end
    check("checkpoint: the whole performance", whole, true)
    os.remove(path)
  end)

  section("panic", function()
    local panic, count = N.md_midi_panic, 0
    N.md_midi_panic = function(...) count = count + 1 return panic(...) end
    local fade = performance.fade_ms
    performance.fade_ms = 5
    performance.program(0)
    settle()
    performance.fade_ms = fade
    N.md_midi_panic = panic
    check("panic: loaded", volumes(), 11)
    check("panic: none sent", count, 0)
  end)

  section("fade", function()
    local get, set, fade, back = N.md_fade_get, N.md_fade_set, performance.fade_ms, nil
    N.md_fade_get = function() return 1 end         -- (as the gain is while no chunk has run)
    N.md_fade_set = function(v, ms) back = v return set(v, ms) end
    local ok, err = pcall(function()
      performance.fade_ms = 5
      performance.program(0)
      settle()
      check("fade: back in after a load", back, 1)
      S.set_fade(0, 0)
      back = nil
      for _, step in ipairs(midi.ResetSteps) do
        if type(step) == "table" and step[1] == "fade" then step[2]() end
      end
      check("fade: back in after a System Reset", back, 1)
    end)
    N.md_fade_get, N.md_fade_set, performance.fade_ms = get, set, fade
    S.set_fade(1, 0)
    assert(ok, err)
  end)

  section("reload", function()
    performance.choose_bank(121)
    performance.program(6)
    settle()
    local saved = volumes()
    for tg = 1, N.md_tg_count() do S.set(tg, "volume", 0) end
    require("actions").run("perf_reload")
    settle()
    check("reload: as its file has it", volumes(), saved)
    check("reload: its file", performance.where().path, file(121, 7))
  end)

  section("delete", function()
    performance.choose_bank(121)
    performance.program(6)
    settle()
    performance.delete(7)
    settle()
    check("delete: the first is loaded", performance.where().path, file(121, 3))
    check("delete: and plays", volumes(), 23)
    performance.delete(3)
    settle()
    check("delete: the last: no file", performance.where().path, nil)
    check("delete: Save says so", performance.save_as(false, function(ok) check("delete: not saved", ok, nil) end), true)
    settle()
  end)
  for b, list in pairs(Banks) do
    for n in pairs(list) do os.remove(file(b, n)) end
    lfs.rmdir(dir(b))
  end
  performance.start(config.current)
  settle()
  performance.state.select_channel = channel

  if where0.bank ~= performance.bank() then performance.bank_select(where0.bank) end
  performance.apply_table(before, where0)
  check("the performance back", settle(), true)
  check("its file", performance.where().path, where0.path)
  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
