-- Showcase 2: one sound and four macros. Knobs 1 to 4 (Main menu, Macros; or those of a controller that the box knows) each do one clear thing.
-- Shown: macros, several targets to a knob. What plays by itself: the script showcase.
local function eg(r1, r2, r3, r4, l1, l2, l3, l4)
  return { rates = { r1, r2, r3, r4 }, levels = { l1, l2, l3, l4 } }
end
local function op(t)            -- an operator: its EG from t.eg, the rest as given
  t.rates, t.levels, t.eg = t.eg.rates, t.eg.levels, nil
  return t
end
local off = { level = 0, on = false }

local glass = { name = "GLASS", algorithm = 5,
  ops = {
    op { eg = eg(85, 30, 20, 42, 99, 88, 70, 0), level = 96, velocity_sens = 2 },
    op { eg = eg(90, 42, 24, 42, 99, 70, 45, 0), level = 62, coarse = 2, velocity_sens = 4 },
    op { eg = eg(70, 30, 20, 42, 99, 90, 80, 0), level = 88, detune = 5 },
    op { eg = eg(80, 50, 24, 42, 99, 60, 35, 0), level = 52, coarse = 7, velocity_sens = 4 },
    off, off,
  } }
local choir = { name = "ODD CHOIR", algorithm = 32, pitch_mod_sens = 2, lfo = { speed = 33, delay = 50, pitch_depth = 5, wave = "sine" },
  ops = {
    op { eg = eg(45, 25, 20, 36, 99, 96, 94, 0), level = 84, wave = "odds", slope = 72, count = 8, detune = -2 },
    op { eg = eg(45, 25, 20, 36, 99, 96, 94, 0), level = 84, wave = "odds", slope = 72, count = 8, detune = 3 },
    op { eg = eg(30, 25, 20, 36, 99, 90, 80, 0), level = 62, mode = "fixed", coarse = 3, fine = 10, wave = "noise", amount = 99, width = 60 },
    off, off, off,
  } }
local sub = { name = "SUB", algorithm = 32, ops = { op { eg = eg(60, 30, 20, 40, 99, 98, 96, 0), level = 99 }, off, off, off, off, off } }

return {
  name = "Four Knobs",
  load_scripts = "showcase",
  tempo = 72,
  tg = {
    { voice_data = glass, channel = "omni", volume = 90, pan = 40, detune = -5, reverb_send = 40, delay_send = 15 },
    { voice_data = choir, channel = "omni", volume = 0, pan = 20, detune = -6, reverb_send = 80 },
    { voice_data = choir, channel = "omni", volume = 0, pan = 108, detune = 7, note_shift = 12, reverb_send = 80 },
    { voice_data = sub, channel = "omni", note_high = 64, note_shift = -12, volume = 0 },
    -- (the glass and the choir once more, to the other side and a little out of tune: thicker than one)
    { voice_data = glass, channel = "omni", volume = 90, pan = 88, detune = 5, reverb_send = 40, delay_send = 15 },
    { voice_data = choir, channel = "omni", volume = 0, pan = 92, detune = 8, reverb_send = 80 },
    { voice_data = choir, channel = "omni", volume = 0, pan = 36, detune = -9, note_shift = 12, reverb_send = 80 },
  },
  effects = {
    reverb = { type = "dattorro", size = 0.95, level = 0.5 },
    delay = { time_left = 625, time_right = 417, feedback = 0.45, tone = 4500, ping_pong = 1, level = 0.35 },
    chorus = { level = 0, rate = 0.5 },
  },
  mod = {
    macros = { { name = "Choir" }, { name = "Depth" }, { name = "Motion" }, { name = "Space" } },
    lfos = { { shape = "smooth", rate = 0.4 } },
    routes = {
      { source = "macro1", target = "volume", tg = { 2, 3, 6, 7 }, depth = 86 },
      { source = "macro2", target = "volume", tg = 4, depth = 100 },
      { source = "lfo1", target = "pan", tg = 1, depth = 50, via = "macro3" },
      { source = "lfo1", target = "pan", tg = 5, depth = -50, via = "macro3" },
      { source = "macro3", target = "chorus.level", depth = 0.6 },
      { source = "macro4", target = "reverb_send", tg = { 1, 2, 3, 5, 6, 7 }, depth = 60 },
      { source = "macro4", target = "delay_send", tg = { 1, 5 }, depth = 70 },
    },
  },
}
