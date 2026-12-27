-- pad.lua (the core pad): long, soft waves, made from a sound's harmonics as PADsynth makes them.
-- Data only: what each field is for is in src/cores/api.md; the sounds, in this core's
-- README.md. The card's WAV files are samples.lua's: each is a voice in a bank after these.

local function times(attack, decay, sustain, release)
  return { "attack", "number", attack, min = 0, max = 99, label = "Attack", doc = "1 ms to 30 s" },
    { "decay", "number", decay, min = 0, max = 99, label = "Decay" },
    { "sustain", "number", sustain, min = 0, max = 99, label = "Sustain" },
    { "release", "number", release, min = 0, max = 99, label = "Release" }
end

return {
  name = "pad", label = "Pad", name_size = 20,
  editor = false,                               -- (not yet: notes/editor-cores.md)
  uses = { "pitch_bend", "portamento", "mono", "detune", "tuning", "sustain", "sostenuto", "hold",
    "note_gain", "note_pitch" },
  controllers = { pitch = "Vibrato", eg_bias = "Cutoff" },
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
    { "velocity", "number", 50, min = 0, max = 99, label = "Velocity", doc = "how much softer a soft note is" },
    { group = "env", label = "Envelope", times(45, 60, 99, 60) },
    { group = "filter", label = "Filter",
      { "type", "choice", "low24", label = "Type", choices = { "off", "low12", "low24", "band", "high" } },
      { "cutoff", "number", 135, min = 0, max = 135, label = "Cutoff", unit = "st", move = "note", doc = "as a key's number: 60 is middle C's 262 Hz, 135 all open" },
      { "resonance", "number", 0, min = 0, max = 99, label = "Resonance", move = "note" },
      { "track", "number", 0, min = 0, max = 100, label = "Key Track", unit = "%", step = 5, move = "audio" },
      { "velocity", "number", 0, min = 0, max = 99, label = "Velocity", doc = "how much darker a soft note is" } },
  },
  cc = { [71] = "voice.filter.resonance", [72] = "voice.env.release", [73] = "voice.env.attack", [74] = "voice.filter.cutoff" },
  banks = {
    { name = "Pads", voices = {
      { name = "Warm Strings", wave = { shape = "strings", bandwidth = 45, tilt = -1 }, filter = { cutoff = 108, track = 30 } },
      { name = "Slow Sweep", level = 3, wave = { bandwidth = 55 }, env = { attack = 60, release = 70 }, filter = { cutoff = 54, resonance = 45, track = 50 }, eg1 = { attack = 78, decay = 80, sustain = 30, release = 70 }, route1 = { source = "eg1", target = "filter.cutoff", depth = 54 } },
      { name = "Choir Ah", wave = { shape = "ah", formants = 100, bandwidth = 35, spread = 80 }, level = 2, env = { attack = 50, release = 55 }, lfo1 = { rate = 4.8 }, route1 = { source = "lfo1", target = "fine", depth = 7 } },
      { name = "Choir Oo", wave = { shape = "oo", formants = 100, bandwidth = 30, spread = 80 }, level = 2, env = { attack = 55, release = 58 }, lfo1 = { rate = 4.4 }, route1 = { source = "lfo1", target = "fine", depth = 6 } },
      { name = "Glass Bells", level = 7, wave = { shape = "bell", stretch = 62, bandwidth = 12 }, velocity = 70, env = { attack = 0, decay = 78, sustain = 0, release = 72 } },
      { name = "Night Organ", wave = { shape = "organ", bandwidth = 18, spread = 60 }, env = { attack = 25, release = 45 }, lfo1 = { rate = 5.6 }, route1 = { source = "lfo1", target = "level", depth = 0.9 }, route2 = { source = "lfo1", target = "fine", depth = 3 } },
      { name = "Hollow Wind", wave = { shape = "hollow", bandwidth = 130, spread = 90, tilt = -3 }, env = { attack = 58, release = 66 }, filter = { type = "band", cutoff = 78, resonance = 40, track = 70 }, level = 9, lfo1 = { rate = 0.15 }, route1 = { source = "lfo1", target = "filter.cutoff", depth = 14 } },
      { name = "Bright Ensemble", wave = { bandwidth = 60, tilt = 1 }, env = { attack = 38, release = 52 }, filter = { cutoff = 116, velocity = 30 } },
      { name = "Soft Square", wave = { shape = "square", bandwidth = 28, tilt = -2 }, env = { attack = 42, release = 56 }, filter = { type = "low12", cutoff = 92, track = 50 } },
      { name = "Dark Drone", wave = { shape = "pulse", bandwidth = 70, tilt = -4 }, coarse = -12, env = { attack = 70, release = 78 }, filter = { cutoff = 74, resonance = 25 }, lfo1 = { rate = 0.08 }, route1 = { source = "lfo1", target = "filter.cutoff", depth = 18 } },
      { name = "Air", wave = { shape = "triangle", bandwidth = 300, spread = 100, tilt = 4 }, env = { attack = 55, release = 62 }, filter = { type = "high", cutoff = 60, track = 100 }, level = 3 },
      { name = "Plucked Cloud", level = 9, wave = { shape = "pulse", bandwidth = 50 }, velocity = 80, env = { attack = 5, decay = 65, sustain = 20, release = 66 }, filter = { cutoff = 60, resonance = 30, track = 60, velocity = 40 }, eg1 = { attack = 0, decay = 52, sustain = 10, release = 60 }, route1 = { source = "eg1", target = "filter.cutoff", depth = 48 } },
      { name = "Rising Fifth", wave = { shape = "strings", bandwidth = 50 }, env = { attack = 48, release = 62 }, route1 = { source = "eg1", target = "coarse", depth = -7 }, filter = { cutoff = 100 } },
      { name = "Tremolo Strings", level = -2, wave = { shape = "strings", bandwidth = 38 }, env = { attack = 30, release = 50 }, lfo1 = { rate = 6.5 }, route1 = { source = "lfo1", target = "level", depth = 2.2 }, route2 = { source = "lfo1", target = "fine", depth = 4 }, filter = { cutoff = 110 } },
      { name = "Plain Tone", wave = { bandwidth = 0 }, width = 0, env = { attack = 15, release = 35 }, filter = { cutoff = 90, resonance = 20, track = 60 } },
      { name = "Gong", level = 4, wave = { shape = "bell", stretch = -90, bandwidth = 90, spread = 130 }, coarse = -12, env = { attack = 4, decay = 88, sustain = 0, release = 82 }, filter = { cutoff = 84 }, eg1 = { attack = 30, decay = 70, sustain = 0, release = 70 }, route1 = { source = "eg1", target = "filter.cutoff", depth = 24 } },
    } },
  },
}
