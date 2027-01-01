-- Showcase 1: a split. Below middle C a bass, above it tines with a pad behind them, from one keyboard on any channel.
-- Shown: note limits, layers, unison, sends. What plays by itself: the script showcase.
local function eg(r1, r2, r3, r4, l1, l2, l3, l4)
  return { rates = { r1, r2, r3, r4 }, levels = { l1, l2, l3, l4 } }
end
local function op(t)            -- an operator: its EG from t.eg, the rest as given
  t.rates, t.levels, t.eg = t.eg.rates, t.eg.levels, nil
  return t
end
local off = { level = 0, on = false }

local bass = { name = "ROUND BASS", algorithm = 5,
  ops = {
    op { eg = eg(95, 40, 30, 62, 99, 92, 80, 0), level = 99, velocity_sens = 2 },
    op { eg = eg(96, 52, 30, 60, 99, 78, 40, 0), level = 74, velocity_sens = 5 },
    op { eg = eg(95, 40, 30, 62, 99, 90, 75, 0), level = 84, detune = 3 },
    op { eg = eg(99, 70, 40, 60, 99, 40, 0, 0), level = 62, coarse = 2, velocity_sens = 6 },
    off, off,
  } }
local tines = { name = "CLEAR TINES", algorithm = 5, feedback = 3, pitch_mod_sens = 2, lfo = { speed = 32, pitch_depth = 3, wave = "sine" },
  ops = {
    op { eg = eg(96, 28, 20, 50, 99, 82, 0, 0), level = 99, velocity_sens = 2, rate_scaling = 3 },
    op { eg = eg(96, 45, 22, 50, 99, 66, 30, 0), level = 74, velocity_sens = 6, rate_scaling = 3 },
    op { eg = eg(96, 28, 20, 50, 99, 82, 0, 0), level = 92, detune = 4, velocity_sens = 2, rate_scaling = 3 },
    op { eg = eg(99, 72, 40, 60, 99, 0, 0, 0), level = 60, coarse = 14, velocity_sens = 7, rate_scaling = 5 },
    off, off,
  } }
local pad = { name = "WIDE PAD", algorithm = 32,
  ops = {
    op { eg = eg(40, 25, 20, 34, 99, 95, 90, 0), level = 86, detune = -3, wave = "all", slope = 62, count = 16 },
    op { eg = eg(40, 25, 20, 34, 99, 95, 90, 0), level = 86, detune = 3, wave = "all", slope = 62, count = 16 },
    op { eg = eg(44, 25, 20, 34, 99, 95, 90, 0), level = 82, detune = 7, wave = "all", slope = 68, count = 12 },
    op { eg = eg(38, 25, 20, 34, 99, 95, 90, 0), level = 74, coarse = 2, detune = -5 },
    off, off,
  } }

return {
  name = "Two Hands",
  load_scripts = "showcase",
  tempo = 92,
  tg = {
    { voice_data = bass, channel = "omni", note_high = 59, volume = 98, pan = 52, detune = -4, reverb_send = 8 },
    { voice_data = tines, channel = "omni", note_low = 60, volume = 100, reverb_send = 35, delay_send = 12 },
    -- (the strings four times over, and the bass twice, each a little out of tune and to a side of its own)
    { voice_data = pad, channel = "omni", note_low = 60, volume = 62, pan = 10, cutoff = 76, detune = -11, reverb_send = 60 },
    { voice_data = pad, channel = "omni", note_low = 60, volume = 62, pan = 118, cutoff = 76, detune = 11, reverb_send = 60 },
    { voice_data = pad, channel = "omni", note_low = 60, volume = 60, pan = 46, cutoff = 72, detune = 4, reverb_send = 70 },
    { voice_data = pad, channel = "omni", note_low = 60, volume = 60, pan = 82, cutoff = 72, detune = -4, reverb_send = 70 },
    { voice_data = bass, channel = "omni", note_high = 59, volume = 98, pan = 76, detune = 4, reverb_send = 8 },
  },
  effects = {
    reverb = { type = "dattorro", size = 0.8, level = 0.45 },
    delay = { time_left = 489, time_right = 326, feedback = 0.35, tone = 5000, ping_pong = 1, level = 0.3 },
  },
  mod = { macros = { { name = "Pad" }, { name = "Brightness" } },
    routes = {
      { source = "macro1", target = "volume", tg = { 3, 4, 5, 6 }, depth = 40 },
      { source = "macro2", target = "cutoff", tg = { 3, 4, 5, 6 }, depth = 30 },
    } },
}
