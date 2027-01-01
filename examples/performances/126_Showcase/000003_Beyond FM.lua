-- Showcase 3: what a DX7 never had in its operators: whole harmonic series, noise, a TX81Z's ratios. The mod wheel opens them up.
-- Shown: waves, the mod wheel on an operator's wave. What plays by itself: the script showcase.
local function eg(r1, r2, r3, r4, l1, l2, l3, l4)
  return { rates = { r1, r2, r3, r4 }, levels = { l1, l2, l3, l4 } }
end
local function op(t)            -- an operator: its EG from t.eg, the rest as given
  t.rates, t.levels, t.eg = t.eg.rates, t.eg.levels, nil
  return t
end
local off = { level = 0, on = false }

local saws = { name = "HARMONIC SAWS", algorithm = 32,
  ops = {
    op { eg = eg(80, 30, 20, 45, 99, 94, 88, 0), level = 90, detune = -5, wave = "all", slope = 60, count = 16, velocity_sens = 2 },
    op { eg = eg(80, 30, 20, 45, 99, 94, 88, 0), level = 90, detune = 5, wave = "all", slope = 60, count = 16, velocity_sens = 2 },
    op { eg = eg(80, 30, 20, 45, 99, 94, 88, 0), level = 76, wave = "odds", slope = 50, count = 12 },
    op { eg = eg(99, 60, 30, 50, 99, 0, 0, 0), level = 70, mode = "fixed", coarse = 3, fine = 40, wave = "noise", amount = 99, width = 70, velocity_sens = 5 },
    off, off,
  } }
local open_up = { name = "RICH AND EVEN", algorithm = 32,
  ops = {
    op { eg = eg(55, 30, 20, 45, 99, 96, 92, 0), level = 92, wave = "rich", amount = 5 },
    op { eg = eg(55, 30, 20, 45, 99, 96, 92, 0), level = 76, coarse = 2, wave = "even", amount = 5, detune = 4 },
    off, off, off, off,
  } }
local low = { name = "LOW ODDS", algorithm = 32, ops = { op { eg = eg(90, 30, 20, 50, 99, 94, 88, 0), level = 99, wave = "odds", slope = 80, count = 6 }, off, off, off, off, off } }

-- (the wheel opens the waves, and nothing else: no vibrato with it)
local wheel = { pitch = false }

return {
  name = "Beyond FM",
  load_scripts = "showcase",
  tempo = 108,
  tg = {
    { voice_data = saws, channel = "omni", volume = 90, pan = 24, detune = -6, cutoff = 80, resonance = 15, reverb_send = 30, delay_send = 20, mod_wheel = wheel },
    { voice_data = open_up, channel = "omni", volume = 96, pan = 98, detune = -3, reverb_send = 45, mod_wheel = wheel },
    { voice_data = low, channel = "omni", note_high = 55, note_shift = -12, volume = 94, mod_wheel = wheel },
    { voice_data = saws, channel = "omni", volume = 90, pan = 104, detune = 6, cutoff = 80, resonance = 15, reverb_send = 30, delay_send = 20, mod_wheel = wheel },
    { voice_data = open_up, channel = "omni", volume = 96, pan = 30, detune = 4, reverb_send = 45, mod_wheel = wheel },
  },
  effects = {
    reverb = { type = "dattorro", size = 0.7, level = 0.4 },
    delay = { time_left = 417, time_right = 278, feedback = 0.35, tone = 5000, ping_pong = 1, level = 0.3 },
  },
  mod = {
    lfos = { { shape = "triangle", beats = 8 } },
    routes = {
      { source = "mod_wheel", target = "op1.amount", tg = { 2, 5 }, depth = 90 },
      { source = "mod_wheel", target = "op2.amount", tg = { 2, 5 }, depth = 80 },
      { source = "mod_wheel", target = "cutoff", tg = { 1, 4 }, depth = 22 },
      { source = "lfo1", target = "cutoff", tg = { 1, 4 }, depth = 10 },
    },
  },
}
