-- dexed.lua (the core dexed): the DX7's engine, Synth_Dexed, described. Data only: what each
-- field is for is in src/cores/api.md. What is not data is in dx7.lua, and the modules it
-- names. The names are lua-1.6's (bare): a voice's "op3.level", a TG's "cutoff".
--
-- The voice's parameters are in the order of the menus. Their defaults are INIT VOICE's. The
-- voice itself is kept as the DX7's bytes (dx7store.lua), whose places are voices.lua's.

local function eg(what, n, default, label)      -- (one of the four rates or levels)
  return { what .. n, "number", default, min = 0, max = 99, label = label .. " " .. n }
end
local Curves = { "-lin", "-exp", "+exp", "+lin" }

return {
  name = "dexed", label = "DX7", bare = true, name_size = 10,
  detune_cents = 2,                             -- (a step of the TG's detune: saved ones sound as they did)
  per_bank = 32, max_bank = 16384,              -- (14 bits of bank select, from 1)
  uses = { "pitch_bend", "portamento", "mono", "detune", "tuning", "sustain", "sostenuto", "hold",
    "note_gain", "note_pitch" },
  controllers = { pitch = "Pitch", amplitude = "Amplitude", eg_bias = "EG Bias" },
  code = "dx7",

  voice = {
    { group = "op", count = 6, label = "OP%d", menu = "operator",
      { "level", "number", 0, min = 0, max = 99, each = { 99, 0, 0, 0, 0, 0 }, label = "Output Level" },
      { "wave", "string", "W1", list = "waves", size = 40, affects = true, label = "Wave" },
      { "p1", "number", 0, min = 0, max = 99, label = "Wave P1", doc = "the wave's own (waves.lua)" },
      { "p2", "number", 0, min = 0, max = 99, label = "Wave P2" },
      { "amount_velocity", "number", 0, min = 0, max = 7, label = "Amt Vel Sens" },
      { "coarse", "number", 1, min = 0, max = 31, label = "Freq Coarse" },
      { "fine", "number", 0, min = 0, max = 99, label = "Freq Fine" },
      { "detune", "number", 0, min = -7, max = 7, label = "Osc Detune" },
      { "mode", "choice", "ratio", choices = { "ratio", "fixed" }, move = "step", label = "Osc Mode" },
      { "tx81z.mode", "choice", "dx7", choices = { "dx7", "ratio", "fixed" }, move = "step", affects = true, label = "Freq System",
        doc = "the TX81Z's frequencies in place of the DX7's, which are set to the nearest" },
      { "tx81z.coarse", "number", 0, min = 0, max = 63, affects = true, label = "TX Coarse" },
      { "tx81z.fine", "number", 0, min = 0, max = 15, affects = true, label = "TX Fine" },
      { "tx81z.range", "number", 0, min = 0, max = 7, affects = true, label = "TX Range" },
      { "eg_shift", "choice", 96, choices = { 96, 48, 24, 12 }, move = "step", label = "EG Shift", doc = "dB, the envelope's range" },
      { "key_curve", "number", 0, min = 0, max = 16, label = "Key Curve" },
      eg("rate", 1, 99, "EG Rate"), eg("rate", 2, 99, "EG Rate"), eg("rate", 3, 99, "EG Rate"), eg("rate", 4, 99, "EG Rate"),
      eg("level", 1, 99, "EG Level"), eg("level", 2, 99, "EG Level"), eg("level", 3, 99, "EG Level"), eg("level", 4, 0, "EG Level"),
      { "breakpoint", "number", 0, min = 0, max = 99, label = "Break Point", doc = "39 is C3" },
      { "left_depth", "number", 0, min = 0, max = 99, label = "L Key Depth" },
      { "right_depth", "number", 0, min = 0, max = 99, label = "R Key Depth" },
      { "left_curve", "choice", "-lin", choices = Curves, move = "step", label = "L Key Scale" },
      { "right_curve", "choice", "-lin", choices = Curves, move = "step", label = "R Key Scale" },
      { "rate_scaling", "number", 0, min = 0, max = 7, label = "Rate Scaling" },
      { "amp_mod_sens", "number", 0, min = 0, max = 3, label = "A Mod Sens." },
      { "velocity_sens", "number", 0, min = 0, max = 7, label = "K Vel. Sens." },
      { "on", "bool", true, move = "step", label = "Enable" } },
    { "algorithm", "number", 1, min = 1, max = 128, label = "Algorithm", doc = "33 to 128: a script's" },
    { "feedback", "number", 0, min = 0, max = 7, label = "Feedback" },
    eg("pitch_eg.rate", 1, 99, "P EG Rate"), eg("pitch_eg.rate", 2, 99, "P EG Rate"),
    eg("pitch_eg.rate", 3, 99, "P EG Rate"), eg("pitch_eg.rate", 4, 99, "P EG Rate"),
    eg("pitch_eg.level", 1, 50, "P EG Level"), eg("pitch_eg.level", 2, 50, "P EG Level"),
    eg("pitch_eg.level", 3, 50, "P EG Level"), eg("pitch_eg.level", 4, 50, "P EG Level"),
    { "osc_sync", "bool", true, move = "step", label = "Osc Key Sync" },
    { "lfo.speed", "number", 35, min = 0, max = 99, label = "LFO Speed" },
    { "lfo.delay", "number", 0, min = 0, max = 99, label = "LFO Delay" },
    { "lfo.pitch_depth", "number", 0, min = 0, max = 99, label = "LFO PMD" },
    { "lfo.amp_depth", "number", 0, min = 0, max = 99, label = "LFO AMD" },
    { "lfo.sync", "bool", true, move = "step", label = "LFO Sync" },
    { "lfo.wave", "choice", "triangle", choices = { "triangle", "saw_down", "saw_up", "square", "sine", "sample_hold" },
      move = "step", label = "LFO Wave" },
    { "pitch_mod_sens", "number", 3, min = 0, max = 7, label = "P Mod Sens." },
    { "transpose", "number", 0, min = -24, max = 24, label = "Transpose" },
    { "random_pitch", "number", 0, min = 0, max = 7, label = "Random Pitch" },
    { "pitch_eg_range", "choice", 8, choices = { 8, 2, 1, 0.5 }, move = "step", label = "PEG Range", doc = "octaves" },
    { "pitch_eg_velocity", "bool", false, move = "step", label = "PEG Vel Sw" },
  },

  -- An operator's wave's amount and its level, moved from the voice's; never saved
  live = {
    { group = "op", count = 6,
      { "amount", "number", 0, min = -99, max = 99, move = "audio" },
      { "gain", "number", 0, min = -99, max = 99, move = "audio", doc = "steps of 0.75 dB" } },
  },

  tg = {
    { "overdrive", "number", 0, min = 0, max = 60, after = "detune", doc = "dB of gain into a warm saturation, on the TG's notes together, before its volume and filter; the level is made up again; 0: off" },
    { "cutoff", "number", 99, min = 0, max = 99 },
    { "resonance", "number", 0, min = 0, max = 99 },
    { "filter.mode", "choice", "classic", choices = { "classic", "svf", "ladder" }, doc = "the filter: \"classic\" (the OB-Xd's 4-pole lowpass, as before), \"svf\" (a state-variable filter whose resonance is held by the level) or \"ladder\" (four poles with a saturator in the resonance loop); cutoff and resonance work alike in each" },
    { "filter.drive", "number", 0, min = 0, max = 99, doc = "svf and ladder: how hard the resonance (svf) or the input (ladder) saturates; 0: linear, but for the top steps of resonance" },
    { "filter.output", "choice", "lowpass", choices = { "lowpass", "bandpass", "highpass", "notch" }, doc = "svf: its output" },
    { "filter.poles", "number", 4, min = 1, max = 4, doc = "ladder: its slope, 6 dB an octave a pole" },
    { "compressor.enabled", "bool", true, after = "delay_ms", doc = "the TG's compressor (Synth_Dexed's): on or off (an older file's compressor = true or false is read as this)" },
    { "compressor.pre_gain", "number", 0, min = -24, max = 24, doc = "dB before it" },
    { "compressor.threshold", "number", -20, min = -60, max = 0, doc = "dBFS: compression starts above it" },
    { "compressor.ratio", "number", 5, min = 1, max = 20, doc = "dB in for each dB out above the threshold (1: none)" },
    { "compressor.attack", "number", 5, min = 1, max = 1000, doc = "ms, its time constant down" },
    { "compressor.release", "number", 200, min = 10, max = 5000, doc = "ms, and up" },
    { "phase", "choice", "random", after = "polyphony", choices = { "random", "sync" }, doc = "where each note's oscillators start: \"random\", a random phase (at zero if the voice has oscillator key sync on); \"sync\", at zero, as with key sync, so TGs playing one note together (a unison) start in phase" },
  },

  cc = { [71] = "resonance", [74] = "cutoff" },
}
