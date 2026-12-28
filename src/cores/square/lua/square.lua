-- square.lua (the core square): a pulse wave with one envelope. Data only: what each
-- field is for is in src/cores/api.md.
return {
  name = "square", label = "Pulse wave", draft = true, name_size = 10,
  uses = { "pitch_bend", "portamento", "mono", "detune", "tuning", "sustain", "sostenuto", "hold",
    "note_gain", "note_pitch", "overdrive" },
  controllers = { pitch = "Vibrato" },
  voice = {
    { "attack", "number", 5, min = 0, max = 99, label = "Attack" },
    { "decay", "number", 60, min = 0, max = 99, label = "Decay" },
    { "sustain", "number", 70, min = 0, max = 99, label = "Sustain" },
    { "release", "number", 30, min = 0, max = 99, label = "Release" },
    { "width", "number", 50, min = 1, max = 99, label = "Width", unit = "%", move = "audio" },
  },
  banks = {
    { name = "Square", voices = {
      { name = "Square" },
      { name = "Pulse", width = 20 },
      { name = "Organ", attack = 10, decay = 0, sustain = 99, release = 15 },
      { name = "Pluck", attack = 0, decay = 45, sustain = 0, release = 40, width = 30 },
      { name = "Pad", attack = 65, decay = 70, sustain = 80, release = 65, width = 40 },
    } },
  },
}
