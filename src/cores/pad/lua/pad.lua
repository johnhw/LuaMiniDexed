-- pad.lua (the core pad): long, soft waves, made from a sound's harmonics as PADsynth makes them.
-- Data only: what each field is for is in src/cores/api.md; the sounds, in this core's
-- README.md. The card's WAV files are samples.lua's: each is a voice in a bank after these.

return {
  name = "pad", label = "Pad", name_size = 20,
  envelopes = "dx7",                            -- (what else a voice has: src/lua/notemod.lua)
  controllers = { pitch = "Pitch", amplitude = "Level", eg_bias = "Cutoff" },
  code = "samples",
  voice = {
    -- (the wave is made of all of these, and the engine is only given its number)
    { group = "wave", label = "Wave",
      { "file", "string", "", list = "samples", size = 100, label = "File", doc = "a WAV in SD:/samples, whose harmonics it has; empty: the shape's" },
      { "shape", "choice", "saw", label = "Shape", made = true, move = "no", doc = "the harmonics, with no file",
        choices = { "saw", "square", "triangle", "pulse", "organ", "strings", "ah", "ee", "oo", "bell", "hollow" } },
      { "bandwidth", "number", 40, min = 0, max = 400, label = "Bandwidth", unit = "ct", made = true, move = "no", doc = "how wide a harmonic is: 0 a plain tone, 40 many players, 200 a breath" },
      { "spread", "number", 100, min = 0, max = 200, label = "Spread", unit = "%", step = 5, made = true, move = "no", doc = "how it grows with the harmonic: 0 all as wide in Hz, 100 in cents" },
      { "stretch", "number", 0, min = -100, max = 100, label = "Stretch", made = true, move = "no", doc = "the harmonics further apart (a bell), or closer" },
      { "tilt", "number", 0, min = -12, max = 12, label = "Tilt", unit = "dB", made = true, move = "no", doc = "dB an octave: brighter, or darker" },
      { "odd", "number", 0, min = -100, max = 100, label = "Odd/Even", unit = "%", made = true, move = "no", doc = "above 0 the even harmonics are softer, below 0 the odd ones" },
      { "formants", "number", 0, min = 0, max = 100, label = "Formants", unit = "%", step = 5, made = true, move = "no", doc = "100: what is loud stays at its frequency whatever the key, as a voice's does" },
      { "place", "number", 25, min = 0, max = 100, label = "Place", unit = "%", step = 5, made = true, move = "no", doc = "which part of the file is taken" },
      { "root", "number", 0, min = 0, max = 127, label = "Root", made = true, move = "no", doc = "the key of the file's sound; 0: it is found" } },
    { "level", "number", 0, min = -48, max = 24, label = "Level", unit = "dB", move = "note" },
    { "width", "number", 100, min = 0, max = 100, label = "Stereo Width", unit = "%", step = 5, move = "audio", doc = "0: mono" },
    { "coarse", "number", 0, min = -48, max = 48, label = "Coarse", unit = "st", move = "note" },
    { "fine", "number", 0, min = -100, max = 100, label = "Fine", unit = "ct", move = "note" },
    { group = "filter", label = "Note Filter",
      { "type", "choice", "low24", label = "Type", choices = { "off", "low12", "low24", "band", "high" }, texts = { "Off", "Lowpass 12", "Lowpass 24", "Bandpass", "Highpass" } },
      { "cutoff", "number", 135, min = 0, max = 135, label = "Cutoff", scale = "pitch", most = "Open", move = "note", doc = "as a key's number: 60 is middle C's 262 Hz, 135 all open" },
      { "resonance", "number", 0, min = 0, max = 99, label = "Resonance", move = "note" },
      { "track", "number", 0, min = 0, max = 100, label = "Key Track", unit = "%", step = 5, move = "audio" },
      { "velocity", "number", 0, min = 0, max = 99, label = "Velocity", doc = "how much darker a soft note is" } },
  },
  feel = { brighter = { ["filter.cutoff"] = { 40, unless = { ["filter.type"] = { "band", "high" } } } }, longer = { ["env.rate4"] = -35 } },
  cc = { [71] = "voice.filter.resonance", [72] = "-voice.env.rate4", [73] = "-voice.env.rate1", [74] = "voice.filter.cutoff" },
  banks = {
    { name = "Pads", voices = {
      { name = "Warm Strings", wave = { shape = "strings", bandwidth = 45, tilt = -1 }, filter = { cutoff = 108, track = 30 } },
      { name = "Slow Sweep", level = 3, wave = { bandwidth = 55 }, env = { rate1 = 45, rate4 = 46 }, filter = { cutoff = 54, resonance = 45, track = 50 }, eg1 = { rate1 = 26, rate2 = 48, rate3 = 34, rate4 = 51, level2 = 47, level3 = 30 }, route1 = { source = "eg1", target = "filter.cutoff", depth = 54 } },
      { name = "Choir Ah", wave = { shape = "ah", formants = 100, bandwidth = 35, spread = 80 }, level = 2, env = { rate1 = 54, rate4 = 60 }, lfo2 = { rate = 4.8 }, route1 = { source = "lfo2", target = "fine", depth = 7 } },
      { name = "Choir Oo", wave = { shape = "oo", formants = 100, bandwidth = 30, spread = 80 }, level = 2, env = { rate1 = 49 }, lfo2 = { rate = 4.4 }, lfo1 = { speed = 27 }, route1 = { source = "lfo2", target = "fine", depth = 6 } },
      { name = "Glass Bells", level = 6, wave = { shape = "bell", stretch = 62, bandwidth = 12 }, env = { rate1 = 99, rate2 = 39, rate3 = 39, rate4 = 45, level2 = 0, level3 = 0, velocity_sens = 4 } },
      { name = "Night Organ", wave = { shape = "organ", bandwidth = 18, spread = 60 }, env = { rate1 = 78, rate4 = 70 }, lfo2 = { rate = 5.6 }, lfo1 = { speed = 34 }, route1 = { source = "lfo2", target = "level", depth = 0.9 }, route2 = { source = "lfo2", target = "fine", depth = 3 } },
      { name = "Hollow Wind", wave = { shape = "hollow", bandwidth = 130, spread = 90, tilt = -3 }, env = { rate1 = 46, rate4 = 51 }, filter = { type = "band", cutoff = 78, resonance = 40, track = 70 }, level = 9, lfo2 = { rate = 0.15 }, route1 = { source = "lfo2", target = "filter.cutoff", depth = 14 } },
      { name = "Bright Ensemble", wave = { bandwidth = 60, tilt = 1 }, env = { rate1 = 65, rate4 = 63 }, filter = { cutoff = 116, velocity = 30 } },
      { name = "Soft Square", wave = { shape = "square", bandwidth = 28, tilt = -2 }, env = { rate4 = 59 }, filter = { type = "low12", cutoff = 92, track = 50 } },
      { name = "Dark Drone", wave = { shape = "pulse", bandwidth = 70, tilt = -4 }, coarse = -12, env = { rate1 = 35, rate4 = 39 }, filter = { cutoff = 74, resonance = 25 }, lfo2 = { rate = 0.08 }, route1 = { source = "lfo2", target = "filter.cutoff", depth = 18 } },
      { name = "Air", wave = { shape = "triangle", bandwidth = 300, spread = 100, tilt = 4 }, env = { rate1 = 49, rate4 = 54 }, filter = { type = "high", cutoff = 60, track = 100 }, level = 3 },
      { name = "Plucked Cloud", level = 8, wave = { shape = "pulse", bandwidth = 50 }, env = { rate1 = 99, rate2 = 51, rate3 = 51, rate4 = 51, level2 = 62, level3 = 62, velocity_sens = 4 }, filter = { cutoff = 60, resonance = 30, track = 60, velocity = 40 }, eg1 = { rate2 = 78, rate3 = 63, level2 = 32, level3 = 10 }, route1 = { source = "eg1", target = "filter.cutoff", depth = 48 } },
      { name = "Rising Fifth", wave = { shape = "strings", bandwidth = 50 }, env = { rate1 = 56, rate4 = 54 }, route1 = { source = "eg1", target = "coarse", depth = -7 }, filter = { cutoff = 100 } },
      { name = "Tremolo Strings", level = -2, wave = { shape = "strings", bandwidth = 38 }, env = { rate1 = 71, rate4 = 65 }, lfo2 = { rate = 6.5 }, lfo1 = { speed = 39 }, route1 = { source = "lfo2", target = "level", depth = 2.2 }, route2 = { source = "lfo2", target = "fine", depth = 4 }, filter = { cutoff = 110 } },
      { name = "Plain Tone", wave = { bandwidth = 0 }, width = 0, env = { rate1 = 85, rate4 = 79 }, filter = { cutoff = 90, resonance = 20, track = 60 } },
      { name = "Gong", level = 4, wave = { shape = "bell", stretch = -90, bandwidth = 90, spread = 130 }, coarse = -12, env = { rate1 = 99, rate2 = 29, rate3 = 29, rate4 = 35, level2 = 0, level3 = 0 }, filter = { cutoff = 84 }, eg1 = { rate1 = 71, rate2 = 60, rate3 = 46, rate4 = 49 }, route1 = { source = "eg1", target = "filter.cutoff", depth = 24 } },
      -- (these two with what a DX7's envelopes do and an attack, decay, sustain and release cannot: down and up again; the pitch bent into the note and out of it)
      { name = "Swell Back", wave = { shape = "strings", bandwidth = 48 }, level = 9, env = { rate1 = 85, rate2 = 42, rate3 = 24, rate4 = 48, level1 = 97, level2 = 45, level3 = 99 }, filter = { cutoff = 72, track = 40, velocity = 15 }, eg1 = { rate1 = 85, rate2 = 46, rate3 = 28, rate4 = 48, level1 = 90, level2 = 10, level3 = 99 }, route1 = { source = "eg1", target = "filter.cutoff", depth = 46 } },
      { name = "Scoop and Fall", wave = { shape = "ah", formants = 100, bandwidth = 35, spread = 80 }, level = 2, env = { rate1 = 66, rate4 = 50 }, pitch_eg = { rate1 = 82, rate2 = 60, rate3 = 50, rate4 = 38, level1 = 34, level2 = 53, level4 = 36 }, lfo1 = { speed = 34, delay = 45, pitch_depth = 8, pitch_mod_sens = 3 } },
    } },
  },
}
