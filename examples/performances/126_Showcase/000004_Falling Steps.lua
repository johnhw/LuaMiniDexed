-- Showcase 4: hold a chord, and it runs. The arpeggiator, in time with an echo that goes from side to side.
-- Shown: a script of the library that a performance brings along, the tempo. What plays by itself: the script showcase.
local function eg(r1, r2, r3, r4, l1, l2, l3, l4)
  return { rates = { r1, r2, r3, r4 }, levels = { l1, l2, l3, l4 } }
end
local function op(t)            -- an operator: its EG from t.eg, the rest as given
  t.rates, t.levels, t.eg = t.eg.rates, t.eg.levels, nil
  return t
end
local off = { level = 0, on = false }

local pluck = { name = "WIRE PLUCK", algorithm = 5, feedback = 5,
  ops = {
    op { eg = eg(99, 48, 30, 55, 99, 70, 0, 0), level = 99, velocity_sens = 2, rate_scaling = 3 },
    op { eg = eg(99, 62, 40, 55, 99, 55, 0, 0), level = 76, coarse = 3, velocity_sens = 4, rate_scaling = 4 },
    op { eg = eg(99, 44, 30, 55, 99, 72, 0, 0), level = 90, detune = 6, velocity_sens = 2, rate_scaling = 3 },
    op { eg = eg(99, 72, 40, 55, 99, 30, 0, 0), level = 66, coarse = 5, velocity_sens = 5, rate_scaling = 4 },
    off, off,
  } }

return {
  name = "Falling Steps",
  load_scripts = "showcase arpeggio",
  tempo = 112,
  tg = {
    { voice_data = pluck, channel = "omni", volume = 92, pan = 40, cutoff = 78, reverb_send = 30, delay_send = 70 },
    { voice_data = pluck, channel = "omni", volume = 74, pan = 88, note_shift = 12, detune = 6, cutoff = 84, reverb_send = 45, delay_send = 50 },
  },
  effects = {
    reverb = { type = "dattorro", size = 0.85, level = 0.4 },
    delay = { time_left = 402, time_right = 268, feedback = 0.5, tone = 5500, ping_pong = 1, level = 0.45 },
  },
  mod = { lfos = { { shape = "triangle", beats = 16 } }, routes = { { source = "lfo1", target = "cutoff", tg = { 1, 2 }, depth = 14 } } },
  scripts = { arpeggio = { mode = "Down", steps = 4, octaves = 3, gate = 55, hold = true } },
}
