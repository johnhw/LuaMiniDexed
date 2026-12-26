-- Test of the feedback delay's controls (fx.get, fx.set, fx.configure, the
-- delay settings). Run with the console command "test delay". The sound
-- itself is tested on the host (tests/host/delay/). Each check logs a line
-- only if it fails; the hash covers every check's name and result. Leaves
-- the delay as it was.

local S = require "synth"
local fx = require "fx"
-- an effect's parameter: set (if v is given, clamped) and read
local function fx_param(e)
  return function(name, v)
    if v ~= nil then return fx.set(e, name, v) end
    return fx.get(e, name)
  end
end
local delay_param = fx_param "delay"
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
  for _, p in ipairs(fx.by_name.delay.params) do names[#names + 1] = p.name end
  for _, name in ipairs(names) do saved[name] = delay_param(name) end

  -- The defaults (the settings' are the class's): off
  check("time left", f3(delay_param("time_left")), "375.000")
  check("time right", f3(delay_param("time_right")), "500.000")
  check("feedback", f3(delay_param("feedback")), "0.500")
  check("tone", f3(delay_param("tone")), "10000.000")
  check("ping pong", f3(delay_param("ping_pong")), "0.000")
  check("off", f3(delay_param("level")), "0.000")
  check("reverb send", f3(delay_param("reverb_send")), "0.000")
  check("unknown", delay_param("echo"), nil)
  check("unknown set", delay_param("echo", 1), nil)

  -- Clamped; NAN ignored
  check("time high", f3(delay_param("time_left", 5000)), "2000.000")
  check("time low", f3(delay_param("time_left", 0)), "1.000")
  check("nan", delay_param("time_left", 0 / 0), nil)
  check("nan: kept", f3(delay_param("time_left")), "1.000")
  check("feedback high", f3(delay_param("feedback", 1)), "0.950")
  check("tone low", f3(delay_param("tone", 10)), "100.000")
  check("level high", f3(delay_param("level", 5)), "4.000")

  -- In time with the tempo: names, as the menus and a file have them
  check("sync", delay_param("sync_left", "1/8d"), 8)
  check("sync: a file's", fx.value("delay", "sync_left"), "1/8d")
  check("sync: shown", fx.text(fx.by_name.delay.by.sync_left, 8), "1/8 dotted")
  check("sync: triplet", fx.text(fx.by_name.delay.by.sync_left, 7), "1/4 triplet")
  check("sync: no such", delay_param("sync_right", "1/7"), nil)
  check("sync: off", delay_param("sync_left", "off"), 0)

  -- The settings
  local c, w = config.resolve({ delay = { level = 0.5, time_left = 250, ping_pong = 1 } })
  check("settings warnings", #w, 0)
  fx.configure(c)
  check("settings level", f3(delay_param("level")), "0.500")
  check("settings time", f3(delay_param("time_left")), "250.000")
  check("settings ping pong", f3(delay_param("ping_pong")), "1.000")
  check("settings feedback", f3(delay_param("feedback")), "0.500")
  local _, w2 = config.resolve({ delay = { level = "loud", echo = 1 } })
  table.sort(w2)
  check("bad settings", table.concat(w2, "; "),
        "delay.echo: not a setting; delay.level: \"loud\" is not a number from 0 to 4")

  -- Put back
  fx.configure(config.current or config.resolve({}))
  for _, name in ipairs(names) do delay_param(name, saved[name]) end
  check("restored", f3(delay_param("level")), f3(saved.level))

  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
