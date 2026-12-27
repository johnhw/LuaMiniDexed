-- Test of the curves (src/audio/curves.cpp, lua/curves.lua). Run with the
-- console command "test curves".
--
-- Interpolation (md_curve_eval): every mode passes through the points and
-- holds the end values outside them; step holds the left point; linear is
-- the straight line; cubic is smooth (no jump between segments) and its
-- slope at a point is that of its neighbours; a loop repeats with its
-- length. 300 random tables, evaluated at random times, are hashed.
-- Then live, on the audio core: a linear cutoff curve over 300 ms (of audio
-- time) rises
-- while it runs, ends at its last value (applied to the TG), and stopping
-- it applies the setting again; bad curves are refused. A curve on another
-- TG parameter (pitch_bend.range); none on a switch (mono); a volume
-- curve's value kept when the expression moves. The natives
-- refuse a target's TG where it has none, and no TG where it has one.

local curves = require "curves"
local native = require "native"
local synth = require "synth"
local hash = require "tests.hash"

local M = {}

local function rng(seed)
  local s = seed
  return function()
    s = (s * 1103515245 + 12345) % 2147483648
    return s / 2147483648
  end
end

local function near(a, b, eps)
  return a and b and math.abs(a - b) <= (eps or 1e-4)
end

-- Waits until the curve's own time (audio time: in QEMU slower than the
-- clock) reaches ms, or it ended; at most 3 s
local function wait_curve(slot, ms)
  local t = tonumber(native.md_clock_us())
  while (tonumber(native.md_clock_us()) - t) % 4294967296 < 3000000 do
    local state, _, time = curves.state(slot)
    if state ~= "running" or time >= ms then return end
  end
end

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(cond, what)
    if not cond then
      failed = failed + 1
      if failed <= 20 then log("FAILED " .. what) end
    end
  end
  local eval = curves.eval

  local pts = { { 0, 0 }, { 100, 1 }, { 300, 0.5 }, { 400, 0.5 } }
  for _, mode in ipairs { "step", "linear", "cubic" } do
    for _, p in ipairs(pts) do
      check(near(eval(pts, mode, false, p[1]), p[2]), mode .. " through point " .. p[1])
    end
    check(near(eval(pts, mode, false, -5), 0), mode .. " before the start")
    check(near(eval(pts, mode, false, 1000), 0.5), mode .. " after the end")
    check(near(eval(pts, mode, true, 450), eval(pts, mode, true, 50)), mode .. " loop")
  end
  check(near(eval(pts, "step", false, 99), 0), "step holds the left point")
  check(near(eval(pts, "linear", false, 50), 0.5), "linear midpoint")
  check(near(eval(pts, "linear", false, 200), 0.75), "linear second segment")
  check(near(eval({ { 0, 0.3 } }, "cubic", false, 10), 0.3), "one point")
  -- cubic: continuous at a point, slope there (100: neighbours 0 and 0.5
  -- over 300 ms) matches the difference quotient
  local e = 1e-2
  check(near(eval(pts, "cubic", false, 100 - e), eval(pts, "cubic", false, 100 + e), 1e-3),
        "cubic continuous")
  local slope = (eval(pts, "cubic", false, 100 + e) - eval(pts, "cubic", false, 100 - e)) / (2 * e)
  check(near(slope, 0.5 / 300, 1e-3), "cubic slope " .. slope)

  local rnd = rng(4)
  for _ = 1, 300 do
    local n, t, p = 1 + math.floor(rnd() * 10), 0, {}
    for i = 1, n do
      p[i] = { t, math.floor(rnd() * 1000) / 1000 }
      t = t + math.floor(rnd() * 200)
    end
    local mode = ({ "step", "linear", "cubic" })[1 + math.floor(rnd() * 3)]
    local loop = rnd() < 0.5
    for _ = 1, 10 do
      local v = eval(p, mode, loop, math.floor(rnd() * t * 1.5))
      h:add(("%.4f"):format(v))
    end
  end

  -- refused
  check(curves.play { target = "nothing", points = { { 0, 1 } } } == nil, "unknown target")
  check(curves.play { target = "cutoff", points = { { 0, 1 } } } == nil, "a per-TG target needs its TG")
  check(curves.play { target = "cutoff", points = {} } == nil, "no points")
  check(curves.play { target = "cutoff", points = { { 10, 1 }, { 5, 1 } } } == nil,
        "times must ascend")

  -- live
  local setting = curves.setting("cutoff", 1)
  local slot = curves.play { target = "cutoff", tg = 1, interp = "linear",
           points = { { 0, 10 }, { 300, 90 } } }
  check(slot ~= nil, "play")
  if slot then
    wait_curve(slot, 50)
    local s1, v1 = curves.state(slot)
    wait_curve(slot, 150)
    local s2, v2 = curves.state(slot)
    check(s1 == "running" and s2 == "running", "running: " .. tostring(s1) .. " " .. tostring(s2))
    check(v1 and v2 and v2 > v1 and v1 > 10 and v2 < 90, ("rising: %s %s"):format(v1, v2))
    check(near(curves.applied("cutoff", 1), v2, 5), "applied to the TG")
    wait_curve(slot, 1e9)               -- to its end
    local s3, v3, t3 = curves.state(slot)
    check(s3 == "ended" and near(v3, 90, 1e-3),
          ("ended at its last value: %s %s at %s ms"):format(s3, v3, t3))
    check(near(curves.applied("cutoff", 1), 90, 1e-3), "the last value stays")
    check(curves.stop(slot) and curves.state(slot) == nil, "stopped")
    check(near(curves.applied("cutoff", 1), setting, 1e-3), "the setting again")
  end

  -- any TG parameter the engine takes (CCurves::TargetTGParam), in its
  -- own units: pitch_bend.range, whole steps
  local range = curves.setting("pitch_bend.range", 1)
  local pb = curves.play { target = "tg1.pitch_bend.range", points = { { 0, 7 } } }
  check(pb ~= nil, "a curve on pitch_bend.range")
  if pb then
    wait_curve(pb, 1e9)
    check(curves.applied("pitch_bend.range", 1) == 7, "pitch_bend.range applied: 7")
    check(curves.setting("pitch_bend.range", 1) == range, "pitch_bend.range: the setting kept")
    curves.stop(pb)
    check(curves.applied("pitch_bend.range", 1) == range, "pitch_bend.range: the setting again")
  end

  -- Volume and expression make one gain: a curve's value stays when the
  -- other moves (a CC 11), and so does a modulation source's switch
  local ffi = require "ffi"
  local dump = ffi.new "char[1024]"
  local function engine(pattern)
    native.test.md_test_engine(1, dump, 1024)
    return tonumber(ffi.string(dump):match(pattern))
  end
  local function gain() return engine "gain (%-?%d+)" / 1e6 end
  local function cc11(v)
    native.md_midi_inject("umidi1", ffi.new("uint8_t[3]", 0xB0, 11, v), 3, 0)
    require("events").drain()
  end
  local ducked = curves.play { target = "tg1.volume", points = { { 0, 20 } } }
  wait_curve(ducked, 1e9)
  check(near(gain(), 20 / 127, 1e-3), "a volume curve: the gain " .. gain())
  cc11(64)
  check(near(gain(), 20 * 64 / 127 ^ 2, 1e-3), "CC 11 keeps the volume curve's value: " .. gain())
  curves.stop(ducked)
  check(near(gain(), curves.setting("volume", 1) * 64 / 127 ^ 2, 1e-3), "the volume's setting again")
  cc11(127)
  -- (Lua offers no curve on a switch: the native itself)
  local switch = native.constants.CurveSlots
  native.md_curve_start(switch, curves.TargetTGParam, 1, synth.params["foot_control.pitch"].id,
                        0, 0, 1, ffi.new("float[1]", 0), ffi.new("float[1]", 1))
  wait_curve(switch, 1e9)
  check(engine "fc %d+ (%d+)" == 1, "a curve on foot_control.pitch reaches the engine")
  native.md_curve_stop(switch, 1)
  check(engine "fc %d+ (%d+)" == 0, "foot_control.pitch: the setting again")

  check(curves.play { target = "tg1.mono", points = { { 0, 1 } } } == nil, "a switch: no curve")

  -- The natives take a TG exactly where the target is a TG's, and no
  -- argument for an operator's (else the number names another target)
  local t1, v1 = require("ffi").new("float[1]", 0), require("ffi").new("float[1]", 0)
  local function start(target, tg, arg)
    return native.md_curve_start(1, target, tg, arg, 1, 0, 1, t1, v1) ~= 0
  end
  check(not start(curves.TargetTGParam, 0, 5), "a TG parameter: no TG refused")
  check(not start(curves.TargetFX, 1, 0), "an effect parameter: a TG refused")
  check(not start(curves.Targets.master_volume, 1, 0), "master_volume: a TG refused")
  check(not start(curves.Targets["op1.amount"], 0, 1), "an operator: no TG refused")
  check(not start(curves.Targets["op1.amount"], 1, 1), "an operator: an argument refused")
  check(native.md_curve_target(curves.TargetTGParam, 0, 5, 0) ~= native.md_curve_target(curves.TargetTGParam, 0, 5, 0),
        "md_curve_target: no TG is NaN")
  check(curves.state(1) == nil, "none started")

  -- stop_all leaves the matrix's: its route, from a source that stands still, goes on
  local modmatrix, sched = require "modmatrix", require "sched"
  local mine, matrix = modmatrix.Owner, modmatrix.get()
  modmatrix.set { macros = { { value = 127 } }, routes = { { source = "macro1", target = "pan", tg = 1, depth = -20 } } }
  modmatrix.run(sched.now() + 1e9)
  local slot, theirs = curves.play { target = "cutoff", tg = 1, points = { { 0, 0 }, { 60000, 99 } } }, nil
  curves.stop_all()
  for n = 1, curves.Slots do if curves.state(n) then theirs = n end end
  local taken = curves.claim("test")
  check(slot and curves.state(slot) == nil and theirs and taken ~= theirs, "stop_all: a script's, not the " .. mine .. "'s")
  curves.stop(taken)
  modmatrix.set(matrix)

  -- System Reset (FF) stops every curve and applies the settings again
  local loop = curves.play { target = "cutoff", tg = 1, loop = true,
           points = { { 0, 0 }, { 100, 99 }, { 200, 0 } } }
  wait_curve(loop, 50)
  synth.set_master_volume(0)            -- silent (a CC 7, OSC): a trap
  native.md_midi_inject("umidi1", ffi.new("uint8_t[1]", 0xFF), 1, 0)
  require("events").drain()
  check(loop and curves.state(loop) == nil, "System Reset stops a curve")
  check(synth.master_volume() == require("config").get("sound.master_volume"),
        "System Reset: the master volume's setting again")
  check(near(curves.applied("cutoff", 1), curves.setting("cutoff", 1), 1e-3),
        "System Reset: the setting again")

  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
