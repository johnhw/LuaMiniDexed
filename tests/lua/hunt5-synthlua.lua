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
--
-- Puts the performance back as it was.

local N = require "native"
local S = require "synth"
local config = require "config"
local curves = require "curves"
local modmatrix = require "modmatrix"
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
    local start = MINIDEXED_START
    rawset(_G, "MINIDEXED_START", 2)
    local ok, err = pcall(S.boot, config.current)
    rawset(_G, "MINIDEXED_START", start)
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
    check("setting: moved", S.voice_get(1, "op3.level"), 80)
    check("setting: the voice's bytes", S.voice_bytes(1)[Level], 50)
    passes(20)
    require("actions").run("set:tg1.op3.level+1")
    passes(20)
    check("setting: stepped", S.voice_get(1, "op3.level"), 81)
    S.voice_set(1, "op3.level", 81)
    passes(20)
    check("setting: set to the value moved", S.voice_get(1, "op3.level"), 99)
    local voice = S.voice_bytes(1)
    passes(20)
    voice[Level] = 99
    S.voice_load(1, voice)
    passes(20)
    x = 0
    passes(20)
    check("setting: a voice of the value moved", S.voice_get(1, "op3.level"), 99)
    modmatrix.remove(r)
  end)

  performance.apply_table(before, where0)
  check("the performance back", settle(), true)
  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
