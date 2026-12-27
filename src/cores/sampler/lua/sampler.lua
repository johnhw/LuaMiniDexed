-- sampler.lua (the core sampler): soundfonts, played in stereo by TinySoundFont. Data only: what
-- each field is for is in src/cores/api.md; the sounds, in this core's README.md. The
-- card's soundfonts are fonts.lua's: each is a voice bank after these.

return {
  name = "sampler", label = "Sampler", name_size = 20,
  editor = false,                               -- (not yet: notes/editor-cores.md)
  uses = { "pitch_bend", "portamento", "mono", "detune", "tuning", "sustain", "sostenuto", "hold",
    "note_gain", "note_pitch" },
  controllers = { pitch = "Vibrato", eg_bias = "Cutoff" },
  code = "fonts",
  voice = {
    { group = "font", label = "Soundfont",
      { "file", "string", "", list = "fonts", size = 100, label = "File", doc = "in SD:/soundfonts; empty: the one in the kernel" },
      { "bank", "number", 0, min = 0, max = 255, label = "Bank", move = "no", doc = "the file's own: 0, or a variation; 128 has the drums" },
      { "program", "number", 0, min = 0, max = 127, label = "Preset", move = "no" } },
    { "level", "number", 0, min = -48, max = 24, label = "Level", unit = "dB", move = "note" },
    { "width", "number", 100, min = 0, max = 200, label = "Stereo Width", unit = "%", step = 5, move = "audio", doc = "0: mono" },
    { "coarse", "number", 0, min = -48, max = 48, label = "Coarse", move = "no", doc = "semitones: the key it plays, so its samples may be others" },
    { "fine", "number", 0, min = -100, max = 100, label = "Fine", unit = "ct", move = "note" },
    { "velocity", "number", 99, min = 0, max = 99, label = "Velocity", doc = "how much softer a soft note is (99: as soundfonts have it)" },
    { group = "filter", label = "Filter",
      { "cutoff", "number", 0, min = -96, max = 96, label = "Cutoff", unit = "st", move = "note", doc = "semitones, added to the font's own" },
      { "resonance", "number", 0, min = 0, max = 36, label = "Resonance", unit = "dB", move = "note", doc = "added to the font's own" } },
    { group = "env", label = "Envelope",
      { "attack", "number", 0, min = -99, max = 99, label = "Attack", doc = "the font's own time, longer or shorter: 10 is twice as long" },
      { "decay", "number", 0, min = -99, max = 99, label = "Decay" },
      { "release", "number", 0, min = -99, max = 99, label = "Release" } },
  },
  cc = { [71] = "voice.filter.resonance", [72] = "voice.env.release", [73] = "voice.env.attack", [74] = "voice.filter.cutoff" },
  banks = {
    { name = "Built-in", voices = {
      { name = "Soft Piano" },
      { name = "Tine Piano", font = { program = 4 } },
      { name = "Bell", font = { program = 14 } },
      { name = "Drawbar Organ", font = { program = 16 } },
      { name = "Plucked", font = { program = 24 } },
      { name = "Finger Bass", font = { program = 32 }, level = -4 },
      { name = "Strings", font = { program = 48 } },
      { name = "Brass", font = { program = 61 } },
      { name = "Reed", font = { program = 64 } },
      { name = "Flute", font = { program = 72 } },
      { name = "Square Lead", font = { program = 80 } },
      { name = "Saw Lead", font = { program = 81 } },
      { name = "Warm Pad", font = { program = 88 } },
      { name = "Drums", font = { bank = 128 } },
      { name = "Filter Sweep", font = { program = 81 }, level = -5, filter = { cutoff = -30, resonance = 14 }, env = { release = 30 }, lfo1 = { shape = "triangle", rate = 0.2 }, route1 = { source = "lfo1", target = "filter.cutoff", depth = 24 } },
      { name = "Tremolo Piano", font = { program = 4 }, level = -3, lfo1 = { rate = 4.5 }, route1 = { source = "lfo1", target = "level", depth = 2.6 } },
    } },
  },
}
