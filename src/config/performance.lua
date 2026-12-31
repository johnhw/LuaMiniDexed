-- MiniDexed's start-up performance: "First Light"
--
-- Sixteen TGs from one keyboard, on any channel: electric piano and pad in
-- one, a stereo saw pad made from harmonic series, a sub bass below E2,
-- breath, TX81Z-ratio bells and chimes that wake when you play hard, a
-- hollow tone an octave down, a pluck and its echo, alternate notes
-- thrown left and right, a high shimmer, low strings and wind; through
-- Dattorro's reverb, a ping-pong delay and a chorus. A Pi 2 or 3 plays
-- TGs 1-8 (a whole sound on its own), a Pi 1 TG 1.
--
-- Play with:
--   mod wheel     harmonics into the pad and the hollow tone; a swell
--   CC 74         brightness (every TG's filter; the settings' CC map)
--   aftertouch    more breath
--   CC 91         reverb send (every TG's; the settings' CC map)
--   CC 93         more chorus
--   CC 85         freezes the reverb's tail (hold a chord, freeze, play over it)
--   sustain       as usual
--
-- It changes on its own too: the pad's halves drift in tune, its filter
-- breathes every two bars, and the wind moves across the stereo field.
--
-- The format is in docs/configuring.md (Performances). A setting or a TG
-- left out has its default: src/lua/perffile.lua (tg_schema) lists every
-- one, with its range.

-- The voices, as voice tables (docs/configuring.md, Sound in a
-- performance), with the operators' waves ("all", "odds", "evens" and
-- "res" are harmonic series, "even", "odd" and "rich" blends, "noise" a
-- band of noise, tx81z the TX81Z's ratios). A local is shared by the TGs
-- that use it.

local function eg(r1, r2, r3, r4, l1, l2, l3, l4)
  return { rates = { r1, r2, r3, r4 }, levels = { l1, l2, l3, l4 } }
end
local function op(t)            -- an operator: its EG from t.eg, the rest as given
  t.rates, t.levels, t.eg = t.eg.rates, t.eg.levels, nil
  return t
end
local off = { level = 0, on = false }

-- Electric piano and pad in one: a tine on the attack, a warm sustain
local glass_keys = { name = "GLASS KEYS", algorithm = 5, feedback = 4, pitch_mod_sens = 2,
  lfo = { speed = 30, delay = 40, pitch_depth = 3, wave = "sine" },
  ops = {
    op { eg = eg(96, 30, 18, 50, 99, 85, 0, 0), level = 99, velocity_sens = 2, rate_scaling = 3 },
    op { eg = eg(96, 45, 20, 50, 99, 70, 40, 0), level = 72, velocity_sens = 6, rate_scaling = 3 },
    op { eg = eg(96, 30, 18, 50, 99, 85, 0, 0), level = 92, detune = 4, velocity_sens = 2, rate_scaling = 3 },
    op { eg = eg(99, 70, 40, 60, 99, 0, 0, 0), level = 58, coarse = 14, velocity_sens = 7, rate_scaling = 5 },
    op { eg = eg(45, 30, 25, 40, 99, 92, 88, 0), level = 78, detune = -4, wave = "even", amount = 50, velocity_sens = 1 },
    op { eg = eg(50, 30, 25, 40, 99, 85, 80, 0), level = 45, coarse = 2 },
  } }

-- Saws from harmonic series, an octave of odd harmonics and a sub; the mod
-- wheel adds harmonics to OP5 (the routes below)
local saw_pad = { name = "SAW PAD", algorithm = 32,
  ops = {
    op { eg = eg(38, 25, 20, 32, 99, 95, 90, 0), level = 90, detune = -3, wave = "all", slope = 70, count = 12, velocity_sens = 1 },
    op { eg = eg(38, 25, 20, 32, 99, 95, 90, 0), level = 90, detune = 3, wave = "all", slope = 70, count = 12, velocity_sens = 1 },
    op { eg = eg(38, 25, 20, 32, 99, 95, 90, 0), level = 72, coarse = 2, detune = 1, wave = "odds", slope = 60, count = 9, velocity_sens = 1 },
    op { eg = eg(38, 25, 20, 32, 99, 95, 90, 0), level = 70, coarse = 0, velocity_sens = 1 },
    op { eg = eg(38, 25, 20, 32, 99, 95, 90, 0), level = 80, wave = "rich", amount = 0, velocity_sens = 1 },
    off,
  } }

-- A round bass with a soft square's growl on top
local sub_bass = { name = "SUB BASS", algorithm = 5,
  ops = {
    op { eg = eg(99, 35, 30, 55, 99, 90, 85, 0), level = 99, velocity_sens = 2 },
    op { eg = eg(99, 55, 30, 50, 99, 40, 20, 0), level = 60, velocity_sens = 5 },
    op { eg = eg(99, 35, 30, 55, 99, 90, 85, 0), level = 70, wave = "odds", slope = 40, count = 5, velocity_sens = 2 },
    off, off, off,
  } }

-- Breath: narrow bands of noise at the note and an octave up
local air = { name = "AIR", algorithm = 32,
  ops = {
    op { eg = eg(30, 25, 20, 30, 99, 90, 85, 0), level = 85, wave = "noise", amount = 99, width = 12, velocity_sens = 2 },
    op { eg = eg(30, 25, 20, 30, 99, 90, 85, 0), level = 70, coarse = 2, wave = "noise", amount = 99, width = 30, velocity_sens = 2 },
    off, off, off, off,
  } }

-- Bells on the TX81Z's inharmonic ratios (3.46, 5.19, 4.24), louder the
-- harder you play
local sparkle = { name = "SPARKLE", algorithm = 5,
  ops = {
    op { eg = eg(99, 32, 22, 30, 99, 60, 0, 0), level = 95, velocity_sens = 6 },
    op { eg = eg(99, 40, 25, 30, 99, 45, 0, 0), level = 65, velocity_sens = 7, tx81z = { mode = "ratio", coarse = 12 } },
    op { eg = eg(99, 32, 22, 30, 99, 60, 0, 0), level = 85, coarse = 2, detune = 3, velocity_sens = 6 },
    op { eg = eg(99, 50, 30, 40, 99, 30, 0, 0), level = 55, velocity_sens = 7, tx81z = { mode = "ratio", coarse = 17 } },
    op { eg = eg(99, 45, 30, 40, 99, 0, 0, 0), level = 70, velocity_sens = 7, tx81z = { mode = "ratio", coarse = 14 } },
    off,
  } }

-- A hollow, bowed tone from odd and even blends, with a late vibrato
local hollow = { name = "HOLLOW", algorithm = 5, pitch_mod_sens = 3,
  lfo = { speed = 32, delay = 60, pitch_depth = 3, wave = "sine" },
  ops = {
    op { eg = eg(55, 30, 25, 38, 99, 94, 90, 0), level = 92, wave = "odd", amount = 40, amount_velocity = 3, velocity_sens = 1 },
    op { eg = eg(50, 30, 25, 40, 99, 90, 85, 0), level = 50, velocity_sens = 2 },
    op { eg = eg(55, 30, 25, 38, 99, 94, 90, 0), level = 85, detune = 5, wave = "even", amount = 25, velocity_sens = 1 },
    op { eg = eg(50, 30, 25, 40, 99, 85, 80, 0), level = 35, coarse = 3 },
    off, off,
  } }

-- A pluck through a resonance around the 5th harmonic
local pluck = { name = "RES PLUCK", algorithm = 5,
  ops = {
    op { eg = eg(99, 42, 30, 45, 99, 40, 0, 0), level = 90, wave = "res", centre = 5, width = 25, velocity_sens = 4 },
    op { eg = eg(99, 60, 35, 50, 99, 20, 0, 0), level = 55, coarse = 2, velocity_sens = 6 },
    off, off, off, off,
  } }

-- High, slow and wide: even harmonics and a resonance
local shimmer = { name = "SHIMMER", algorithm = 32,
  ops = {
    op { eg = eg(28, 22, 20, 28, 99, 95, 90, 0), level = 88, wave = "evens", slope = 60, count = 10 },
    op { eg = eg(28, 22, 20, 28, 99, 95, 90, 0), level = 75, detune = 4, wave = "res", centre = 8, width = 30 },
    op { eg = eg(28, 22, 20, 28, 99, 95, 90, 0), level = 60, coarse = 2 },
    off, off, off,
  } }

-- Glassy and short: alternate notes go left and right (note_filter)
local ping = { name = "PING", algorithm = 5,
  ops = {
    op { eg = eg(99, 38, 26, 40, 99, 55, 0, 0), level = 92, velocity_sens = 3 },
    op { eg = eg(99, 55, 30, 45, 99, 25, 0, 0), level = 55, velocity_sens = 6, tx81z = { mode = "ratio", coarse = 9 } },
    op { eg = eg(99, 50, 30, 40, 99, 30, 0, 0), level = 50, coarse = 3, velocity_sens = 3 },
    off, off, off,
  } }

-- Long chimes high up, only when struck hard
local chime = { name = "CHIME", algorithm = 32,
  ops = {
    op { eg = eg(99, 25, 18, 20, 99, 40, 0, 0), level = 80, velocity_sens = 7, tx81z = { mode = "ratio", coarse = 12 } },
    op { eg = eg(99, 25, 18, 20, 99, 40, 0, 0), level = 65, velocity_sens = 7, tx81z = { mode = "ratio", coarse = 15 } },
    op { eg = eg(99, 25, 18, 20, 99, 40, 0, 0), level = 75, velocity_sens = 7 },
    off, off, off,
  } }

-- A swell the mod wheel brings in
local bloom = { name = "BLOOM", algorithm = 32,
  ops = {
    op { eg = eg(25, 20, 20, 25, 99, 96, 92, 0), level = 90, wave = "rich", amount = 60 },
    op { eg = eg(25, 20, 20, 25, 99, 96, 92, 0), level = 70, coarse = 2, wave = "all", slope = 55, count = 8 },
    op { eg = eg(25, 20, 20, 25, 99, 96, 92, 0), level = 55, coarse = 3 },
    off, off, off,
  } }

-- Wind: wide noise at a fixed 800 Hz, whatever the key
local wind = { name = "WIND", algorithm = 32,
  ops = {
    op { eg = eg(20, 20, 20, 22, 99, 90, 85, 0), level = 80, mode = "fixed", coarse = 2, fine = 90, wave = "noise", amount = 99, width = 80 },
    off, off, off, off, off,
  } }

return {
  name = "First Light",
  tempo = 84,
  tg = {
    -- TGs 1-8: a whole sound on a Pi 2 or 3; TG 1 alone on a Pi 1
    { voice_data = glass_keys, channel = "omni", volume = 96, reverb_send = 45, delay_send = 15 },      -- 1
    { voice_data = saw_pad, channel = "omni", volume = 70, pan = 30, detune = -6,               -- 2
      cutoff = 62, resonance = 15, reverb_send = 70 },
    { voice_data = saw_pad, channel = "omni", volume = 70, pan = 98, detune = 6,                -- 3
      cutoff = 62, resonance = 15, reverb_send = 70 },
    { voice_data = sub_bass, channel = "omni", note_high = 52, volume = 92, reverb_send = 10 }, -- 4
    { voice_data = air, channel = "omni", volume = 50, pan = 80, reverb_send = 99 },    -- 5
    { voice_data = sparkle, channel = "omni", note_low = 60, note_shift = 12, volume = 72,      -- 6
      pan = 40, reverb_send = 99, delay_send = 80 },
    { voice_data = hollow, channel = "omni", note_high = 76, note_shift = -12, volume = 66,     -- 7
      cutoff = 80, reverb_send = 60 },
    { voice_data = pluck, channel = "omni", delay_ms = 140, volume = 90, pan = 100,             -- 8
      reverb_send = 50, delay_send = 60 },
    -- TGs 9-16: a Pi 4 or 5 adds these
    { voice_data = shimmer, channel = "omni", note_shift = 12, volume = 48, pan = 15,   -- 9
      detune = -12, cutoff = 70, reverb_send = 99 },
    { voice_data = shimmer, channel = "omni", note_shift = 12, volume = 48, pan = 112,  -- 10
      detune = 12, cutoff = 70, reverb_send = 99 },
    { voice_data = ping, channel = "omni", note_low = 55, note_filter = { every = 2, offset = 0 },      -- 11
      volume = 70, pan = 8, reverb_send = 60, delay_send = 50 },
    { voice_data = ping, channel = "omni", note_low = 55, note_filter = { every = 2, offset = 1 },      -- 12
      delay_ms = 90, volume = 70, pan = 119, reverb_send = 60, delay_send = 50 },
    { voice_data = saw_pad, channel = "omni", note_high = 67, note_shift = -12, volume = 66,    -- 13
      cutoff = 50, resonance = 10, reverb_send = 50 },
    { voice_data = chime, channel = "omni", note_low = 72, volume = 66, pan = 85,               -- 14
      reverb_send = 99, delay_send = 70 },
    { voice_data = bloom, channel = "omni", volume = 0, reverb_send = 90 },             -- 15
    { voice_data = wind, channel = "omni", volume = 62, reverb_send = 99 },                     -- 16
  },
  effects = {
    reverb = { type = "dattorro", size = 0.9, high_damp = 0.3, low_pass = 0.75, level = 0.55,
         dattorro = { predelay = 40, size = 1.5, tank_modulation = 3, low_cut = 120 } },
    delay = { time_left = 536, time_right = 357, feedback = 0.45, tone = 6000, ping_pong = 1,
        level = 0.3, reverb_send = 0.4 },
    chorus = { level = 0.3, rate = 0.4 },
  },
  mod = {
    lfos = {
      { shape = "smooth", rate = 0.13 },                        -- lfo1, lfo2: drifts
      { shape = "smooth", rate = 0.17, phase = 0.5 },
      { shape = "sine", rate = 0.06 },                  -- lfo3: a slow sweep
      { shape = "triangle", beats = 8 },                        -- lfo4: two bars a cycle
    },
    routes = {
      -- the pad's two halves drift apart and back; its filter breathes
      { source = "lfo1", target = "detune", tg = 2, depth = 5 },
      { source = "lfo2", target = "detune", tg = 3, depth = 5 },
      { source = "lfo4", target = "cutoff", tg = { 2, 3 }, depth = 8 },
      -- the wind moves across
      { source = "lfo3", target = "pan", tg = 16, depth = 50 },
      -- the mod wheel: harmonics into the pad and the hollow tone, and the swell
      { source = "mod_wheel", target = "op5.amount", tg = { 2, 3 }, depth = 90 },
      { source = "mod_wheel", target = "op1.amount", tg = 7, depth = 50 },
      { source = "mod_wheel", target = "volume", tg = 15, depth = 105 },
      -- aftertouch: more breath
      { source = "aftertouch", target = "volume", tg = 5, depth = 40 },
      -- CC 93 chorus (the General MIDI number), CC 85 freezes the reverb. (CC 74
      -- and 91 need no route: the settings' CC map, midi.cc, sends them to every
      -- TG's cutoff and reverb send)
      { source = "cc93", target = "chorus.level", depth = 0.5 },
      { source = "cc85", target = "dattorro.freeze", depth = 1 },
    },
  },
}
