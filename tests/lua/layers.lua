-- Test of soft layers (lua/layers.lua; synth.note_gains, velocity_gains, layer_gain; the
-- gain of md_tg_keys). Run with the console command "test layers".
--
-- The curves and ranges by numbers; two TGs split at a key that cross over there, by
-- the gains their voices have; velocity layers; a note faded to nothing takes no
-- voice, and a key up finds the note whatever the settings are by then; poly aftertouch
-- multiplies; a script's own gains, and that they go with it; notes that scripts play; a
-- performance written and read. With every width 0 nothing is asked and the limits are as
-- they were. Leaves TGs 1 and 2 as it found them.

local N = require "native"
local S = require "synth"
local midi = require "midi"
local hooks = require "hooks"
local layers = require "layers"
local expression = require "expression"
local perffile = require "perffile"

local M = {}

local Paths = { "channel", "note_low", "note_high", "note_shift", "note_fade.width", "note_fade.curve",
                "velocity_low", "velocity_high", "velocity_fade.width", "velocity_fade.curve", "mono" }

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks.ok
  local function near(a, b, t) return type(a) == "number" and math.abs(a - b) <= (t or 1e-3) end
  local function wait_ms(ms)
    local t = N.md_clock_us()
    while N.md_clock_us() - t < ms * 1000 do end
  end

  -- the curves
  for _, name in ipairs(layers.Names) do
    local last, up = 0, true
    for i = 0, 100 do
      local g = layers.fade(i / 100, name)
      up, last = up and g >= last and g <= 1, g
    end
    check(up and layers.fade(0, name) == 0 and layers.fade(1, name) == 1 and layers.fade(-3, name) == 0
          and layers.fade(0 / 0, name) == 0, name .. ": from 0 up to 1")
  end
  check(near(layers.fade(0.5), math.sqrt(0.5)), "the default is as loud half way (equal_power)")
  check(layers.fade(0.3, function(x) return x * x end) == 0.09, "a function of a script's")
  check(layers.range(59, 0, 59, 0) == 1 and layers.range(60, 0, 59, 0) == 0, "width 0: all or nothing")
  check(layers.range(0, 0, 59, 20) == 1 and layers.range(127, 60, 127, 20) == 1, "the keyboard's ends do not fade")
  local power, sum = true, true
  for n = 0, 127 do
    local a, b = layers.range(n, 0, 59, 13), layers.range(n, 60, 127, 13)
    power = power and near(a * a + b * b, 1)
    a, b = layers.range(n, 0, 59, 13, "linear"), layers.range(n, 60, 127, 13, "linear")
    sum = sum and near(a + b, 1)
  end
  check(power, "a split: the powers add up to 1 at every key")
  check(sum, "linear: the gains do")
  check(layers.gains(function() return 1 end) == nil, "all 1: no table")
  local none, why = layers.gains(function(v) return v < 5 and 1 or "loud" end)
  check(none == nil and why ~= nil, "a gain that is no number", why)

  -- the TGs
  local was = {}
  for tg = 1, 2 do
    was[tg] = {}
    for _, p in ipairs(Paths) do was[tg][p] = S.get(tg, p) end
    S.silence(tg)
    for _, p in ipairs(Paths) do S.set(tg, p, perffile.by_path[p][3]) end
    S.set(tg, "channel", 16)
  end
  check(not S.note_gains[1] and not S.velocity_gains[1], "no fade: nothing to ask")
  local function voice(tg, note)
    for i = 1, N.md_tg_voices(tg) do
      local v = S.voice_info(tg, i)
      if v and v.down and v.note == note then return v end
    end
  end
  local function down(tg) wait_ms(15) return (select(2, S.voice_count(tg))) end
  -- the gain TG 1 and TG 2 have a note at, 0 if they do not play it
  local function strike(note, velocity)
    midi.input(nil, 0x9F, note, velocity or 100)
    wait_ms(15)
    local a, b = voice(1, note), voice(2, note)
    a, b = a and a.gain or 0, b and b.gain or 0
    midi.input(nil, 0x8F, note, 0)
    check(down(1) + down(2) == 0, ("key %d up"):format(note), down(1) + down(2))
    return a, b
  end

  S.set(1, "note_high", 59)
  S.set(2, "note_low", 60)
  local a, b = strike(59)
  check(a == 1 and b == 0, "a hard split below", a .. " " .. b)
  a, b = strike(60)
  check(a == 0 and b == 1, "and above", a .. " " .. b)
  for tg = 1, 2 do S.set(tg, "note_fade.width", 12) end
  local good = true
  for note = 52, 67 do
    a, b = strike(note)
    good = good and near(a * a + b * b, 1) and near(a, layers.range(note, 0, 59, 12))
  end
  check(good, "a soft split: both TGs' voices at the curve's gains, equal in power")
  a, b = strike(60)
  check(a > 0.6 and a < 0.7 and b > 0.7 and b < 0.8, "the limit is the middle of the fade", a .. " " .. b)
  a, b = strike(66)
  check(a == 0 and b == 1, "past the fade: no voice", a .. " " .. b)
  S.set(1, "note_shift", -12)
  midi.input(nil, 0x9F, 60, 100)
  wait_ms(15)
  local v = voice(1, 48)
  check(v and near(v.gain, layers.range(60, 0, 59, 12)), "a shift: by the key as played", v and v.gain)
  -- the key up finds it, though the TG now has no such key
  S.set(1, "note_fade.width", 0)
  S.set(1, "note_high", 20)
  midi.input(nil, 0x8F, 60, 0)
  check(down(1) == 0, "the key up finds the note after a change")
  S.set(1, "note_shift", 0)
  S.set(1, "note_high", 59)
  S.set(1, "note_fade.width", 12)

  -- poly aftertouch multiplies
  midi.input(nil, 0x9F, 60, 100)
  wait_ms(15)
  expression.note_gain(1, 60, 0.5)
  v = voice(1, 60)
  check(v and near(v.gain, 0.5 * layers.range(60, 0, 59, 12)), "its own gain multiplies", v and v.gain)
  midi.input(nil, 0x8F, 60, 0)

  -- notes that scripts play
  S.note_on(1, 62, 100)
  wait_ms(15)
  v = voice(1, 62)
  check(v and near(v.gain, layers.range(62, 0, 59, 12)), "synth.note_on fades too", v and v.gain)
  S.note_off(1, 62)
  S.note_on(1, 80, 100)
  check(down(1) == 0, "and not past the fade", down(1))

  -- velocities
  for tg = 1, 2 do
    S.set(tg, "note_fade.width", 0)
    S.set(tg, "note_low", 0)
    S.set(tg, "note_high", 127)
  end
  check(not S.note_gains[1], "width 0 again: nothing to ask")

  -- the note filter: of notes that come in and of those scripts play
  S.set(1, "note_filter.every", 2)
  S.set(1, "note_filter.offset", 1)
  for _, play in ipairs { function(n) S.note_on(1, n, 100) end, function(n) midi.input(nil, 0x9F, n, 100) end } do
    play(60)
    play(61)
    wait_ms(15)
    check(not voice(1, 60) and voice(1, 61) ~= nil, "the note filter")
    for tg = 1, 2 do S.silence(tg) end
    wait_ms(15)
  end
  S.set(1, "note_filter.every", 1)
  check(not S.note_gains[1] and S.get(1, "note_filter.offset") == 0, "and off again")
  S.set(1, "velocity_high", 63)
  S.set(2, "velocity_low", 64)
  for tg = 1, 2 do
    S.set(tg, "velocity_fade.width", 40)
    S.set(tg, "velocity_fade.curve", "linear")
  end
  good = true
  for _, x in ipairs { 1, 30, 43, 44, 50, 63, 64, 80, 84, 85, 127 } do
    a, b = strike(60, x)
    good = good and near(a + b, 1) and near(b, layers.range(x, 64, 127, 40, "linear"))
  end
  check(good, "velocity layers, linear: the gains add up to 1")
  a, b = strike(60, 40)
  check(a == 1 and b == 0, "soft: the first alone", a .. " " .. b)

  -- a script's own
  S.set(2, "velocity_fade.width", 0)
  S.set(2, "velocity_low", 1)
  S.set(1, "velocity_fade.width", 0)
  S.set(1, "velocity_high", 127)
  hooks.as("layers test", function()
    check(S.layer_gain(1, "note", function(n) return n % 12 == 0 and 0.25 or 0 end), "a script's own")
  end)
  a = strike(60)
  check(near(a, 0.25), "its gain", a)
  a, b = strike(61)
  check(a == 0 and b == 1, "0: not played", a)
  S.set(1, "note_high", 59)
  check(strike(60) == 0 and near(strike(48), 0.25), "the limits still hold")
  S.set(1, "note_high", 127)
  local ok
  ok, why = S.layer_gain(1, "note", function() error "no" end)
  check(ok == nil and why ~= nil, "a function that fails is refused", why)
  check(S.layer_gain(1, "colour", print) == nil and S.layer_gain(99, "note", print) == nil, "nor what is no layer, or no TG")
  hooks.release("layers test")
  check(strike(61) == 1 and not S.note_gains[1], "it goes with its script")

  -- mono: a key faded lower takes the note over at its own gain
  S.set(1, "mono", true)
  S.set(1, "note_high", 59)
  S.set(1, "note_fade.width", 12)
  midi.input(nil, 0x9F, 50, 100)
  wait_ms(15)
  midi.input(nil, 0x9F, 62, 100)
  wait_ms(15)
  v = voice(1, 62)
  check(v and near(v.gain, layers.range(62, 0, 59, 12)), "mono: the key that takes over", v and v.gain)
  midi.input(nil, 0x8F, 62, 0)
  wait_ms(15)
  v = voice(1, 50)
  check(v and v.gain == 1, "and back", v and v.gain)
  midi.input(nil, 0x8F, 50, 0)
  S.set(1, "mono", false)

  -- a file
  S.set(1, "velocity_fade.width", 21)
  S.set(1, "velocity_fade.curve", "s-curve")
  local text = require("performance").text()
  local read = loadstring(text)
  local t = read and read().tg[1]
  check(t and t.note_fade.width == 12 and t.note_fade.curve == nil and t.velocity_fade.width == 21
        and t.velocity_fade.curve == "s-curve", "a performance keeps them, the default left out")
  local p, _, warnings = perffile.parse({ tg = { { note_fade = { width = 900, curve = "steep" } } } }, 1)
  check(p.tg[1].note_fade.width == 64 and p.tg[1].note_fade.curve == layers.Curve, "held to its range")
  check(#warnings == 2, "and a curve that is none: said", #warnings)

  -- the time a table takes (for the notes, not checked)
  local t0 = N.md_clock_us()
  for i = 1, 100 do S.set(1, "note_fade.width", 12 + i % 2) end
  log(("a TG's fade set: %.0f us"):format((N.md_clock_us() - t0) / 100))

  for tg = 1, 2 do
    S.silence(tg)
    for _, x in ipairs(Paths) do S.set(tg, x, was[tg][x]) end
  end
  return checks.done()
end

return M
