-- Test of the chorus's controls (fx.get, fx.set, fx.configure, the chorus
-- settings) and of the output's fade (md_fade_set, which performance loads use).
-- Run with the console command "test chorus". The sound itself is tested on
-- the host (tests/host/chorus/). Each check logs a line only if it fails;
-- the hash covers every check's name and result. Leaves the chorus and the
-- fade as they were.

local S = require "synth"
local fx = require "fx"
-- an effect's parameter: set (if v is given, clamped) and read
local function fx_param(e)
  return function(name, v)
    if v ~= nil then return fx.set(e, name, v) end
    return fx.get(e, name)
  end
end
local chorus_param = fx_param "chorus"
local N = require "native"
local config = require "config"
local hash = require "tests.hash"

local M = {}

local function f3(v)            -- a float to compare
  return v and ("%.3f"):format(v)
end

-- Waits (at most 500 ms) for the audio to take the fade to want
local function fade_reaches(want)
  local limit = tonumber(N.md_clock_us()) + 500000
  while tonumber(N.md_clock_us()) < limit do
    if N.md_fade_get() == want then return true end
  end
  return false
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

  local saved = {}
  local names = {}
  for _, p in ipairs(fx.by_name.chorus.params) do names[#names + 1] = p.name end
  for _, name in ipairs(names) do saved[name] = chorus_param(name) end

  -- The defaults (the settings' are the class's): off
  check("rate", f3(chorus_param("rate")), "0.600")
  check("depth", f3(chorus_param("depth")), "2.000")
  check("delay", f3(chorus_param("delay")), "12.000")
  check("off", f3(chorus_param("level")), "0.000")
  check("unknown", chorus_param("speed"), nil)

  -- Clamped; NAN ignored
  check("rate high", f3(chorus_param("rate", 50)), "5.000")
  check("rate low", f3(chorus_param("rate", 0)), "0.050")
  check("nan", chorus_param("rate", 0 / 0), nil)
  check("nan: kept", f3(chorus_param("rate")), "0.050")
  check("depth high", f3(chorus_param("depth", 12)), "10.000")
  check("delay low", f3(chorus_param("delay", 1)), "5.000")
  check("level high", f3(chorus_param("level", 3)), "2.000")

  -- The settings
  local c, w = config.resolve({ chorus = { level = 0.5, rate = 1.5 } })
  check("settings warnings", #w, 0)
  fx.configure(c)
  check("settings level", f3(chorus_param("level")), "0.500")
  check("settings rate", f3(chorus_param("rate")), "1.500")
  check("settings delay", f3(chorus_param("delay")), "12.000")
  local _, w2 = config.resolve({ chorus = { level = "loud", width = 1 } })
  table.sort(w2)
  check("bad settings", table.concat(w2, "; "),
        "chorus.level: \"loud\" is not a number from 0 to 2; chorus.width: not a setting")

  -- Put back
  fx.configure(config.current or config.resolve({}))
  for _, name in ipairs(names) do chorus_param(name, saved[name]) end
  check("restored", f3(chorus_param("level")), f3(saved.level))

  -- The fade: at rest 1; out and in again as the audio runs
  check("fade at rest", f3(N.md_fade_get()), "1.000")
  N.md_fade_set(0, 5)
  check("fade out", fade_reaches(0), true)
  N.md_fade_set(1, 5)
  check("fade in", fade_reaches(1), true)
  N.md_fade_set(2, 0)               -- clamped
  check("fade high", fade_reaches(1), true)
  N.md_fx_clear()
  check("fx clear", true, true)       -- (only that it returned)

  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
