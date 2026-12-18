-- Test of the equalizer's controls (fx.get, fx.set, fx.configure, the eq
-- settings). Run with the console command "test eq". The sound itself is
-- tested on the host (tests/host/eq/). Each check logs a line only if it
-- fails; the hash covers every check's name and result. Leaves the EQ as it
-- was.

local S = require "synth"
local fx = require "fx"
-- an effect's parameter: set (if v is given, clamped) and read
local function fx_param(e)
  return function(name, v)
    if v ~= nil then return fx.set(e, name, v) end
    return fx.get(e, name)
  end
end
local eq_param = fx_param "eq"
local config = require "config"
local hash = require "tests.hash"

local M = {}

local function f3(v)            -- a float to compare
  return v and ("%.3f"):format(v)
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
  for _, p in ipairs(fx.by_name.eq.params) do names[#names + 1] = p.name end
  for _, name in ipairs(names) do saved[name] = eq_param(name) end

  -- The defaults (the settings' are the class's): every band off
  check("low freq", f3(eq_param("low_freq")), "100.000")
  check("mid1 freq", f3(eq_param("mid1_freq")), "400.000")
  check("mid2 freq", f3(eq_param("mid2_freq")), "1500.000")
  check("mid3 freq", f3(eq_param("mid3_freq")), "5000.000")
  check("high freq", f3(eq_param("high_freq")), "8000.000")
  check("mid2 q", f3(eq_param("mid2_q")), "1.000")
  for _, name in ipairs(names) do
    if name:match("_gain$") then check(name .. " off", f3(eq_param(name)), "0.000") end
  end
  check("unknown", eq_param("mid4_gain"), nil)

  -- Clamped; NAN ignored
  check("gain high", f3(eq_param("low_gain", 40)), "24.000")
  check("gain low", f3(eq_param("low_gain", -40)), "-24.000")
  check("nan", eq_param("low_gain", 0 / 0), nil)
  check("nan: kept", f3(eq_param("low_gain")), "-24.000")
  check("freq low", f3(eq_param("high_freq", 1)), "20.000")
  check("freq high", f3(eq_param("high_freq", 30000)), "20000.000")
  check("q high", f3(eq_param("mid1_q", 50)), "10.000")
  check("q low", f3(eq_param("mid1_q", 0)), "0.100")

  -- The settings
  local c, w = config.resolve({ eq = { high_gain = -3, mid2_gain = 2.5, mid2_q = 2 } })
  check("settings warnings", #w, 0)
  fx.configure(c)
  check("settings high gain", f3(eq_param("high_gain")), "-3.000")
  check("settings high freq", f3(eq_param("high_freq")), "8000.000")
  check("settings mid2", f3(eq_param("mid2_gain")) .. " " .. f3(eq_param("mid2_q")), "2.500 2.000")
  check("settings low gain", f3(eq_param("low_gain")), "0.000")
  local _, w2 = config.resolve({ eq = { low_gain = "loud", mid4_gain = 1 } })
  table.sort(w2)
  check("bad settings", table.concat(w2, "; "),
        "eq.low_gain: \"loud\" is not a number from -24 to 24; eq.mid4_gain: not a setting")

  -- Put back
  fx.configure(config.current or config.resolve({}))
  for _, name in ipairs(names) do eq_param(name, saved[name]) end
  check("restored", f3(eq_param("high_gain")) .. " " .. f3(eq_param("mid2_q")),
        f3(saved.high_gain) .. " " .. f3(saved.mid2_q))

  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
