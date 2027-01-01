-- drums.lua (the core drums): a kit of eight computed drums on one TG: each a tone whose pitch falls, moved by a second sine as a DX7's operator
-- is, and noise through a filter. Data only: what each field is for is in src/cores/api.md; what the drums are made of, in this core's
-- README.md.

-- The drums that several kits have: what is not as a plain kit has it (the defaults, below)
local Boom = { pitch = 31, bend = 24, strike_rate = 62, tone_rate = 28, level = 1 }
local HardKick = { bend = 42, strike_rate = 72, tone_rate = 47, noise = 70, noise_rate = 84, drive = 45 }
local FMSnare = { wave = "sine", pitch = 55, bend = 7, ratio = 1.7, mod = 84, strike_rate = 58, noise = 92, noise_rate = 50, cutoff = 92 }
local TightHat = { pitch = 68, noise_rate = 74, cutoff = 124 }
local TightOpen = { pitch = 68, noise_rate = 47, cutoff = 124 }
local WhiteHat = { source = "white", noise = 90, cutoff = 122, noise_rate = 70 }
local WhiteOpen = { source = "white", noise = 90, cutoff = 122, noise_rate = 44 }
local DeepTom = { pitch = 38, bend = 9, tone_rate = 38 }
local Wood = { tone = 99, wave = "sine", pitch = 84, ratio = 2.4, mod = 78, strike_rate = 74, tone_rate = 70, noise = 0, level = -7 }
local Gong = { tone = 92, pitch = 53, ratio = 1.41, mod = 92, strike_rate = 24, tone_rate = 20, noise = 0 }

return {
  name = "drums", label = "Drums", draft = true, name_size = 20, struck = true,
  controllers = { pitch = "Pitch" },
  voice = {
    { "play", "choice", "kit", choices = { "kit", "drum1", "drum2", "drum3", "drum4", "drum5", "drum6", "drum7", "drum8" }, label = "Play",
      doc = "kit: each drum on its own keys; or one drum over the whole keyboard, at the key's pitch, middle C as it is" },
    { "gate", "bool", false, label = "Keys End It", doc = "off: a drum sounds to its end, as drums do; on: only while its key is down (a bass, a held cymbal)" },
    { "tune", "number", 0, min = -48, max = 48, label = "Tune", unit = "st", move = "audio", doc = "of all" },
    { "decay", "number", 0, min = -99, max = 99, label = "Decay", move = "audio", doc = "of all: 8 is twice as long" },
    { "noise", "number", 0, min = -48, max = 24, label = "All Noise", unit = "dB", move = "audio", doc = "of all: brighter, or only the tones" },
    { "level", "number", 0, min = -48, max = 24, label = "Level", unit = "dB", move = "audio" },
    { group = "drum", count = 8, label = "Drum", short = "D",
      { "key", "number", 60, each = { 35, 37, 42, 46, 41, 39, 56, 49 }, min = 0, max = 127, label = "Key", doc = "the first that plays it (as General MIDI has them: 36 a kick, 38 a snare, 42 and 46 the hi-hats)" },
      { "last", "number", 60, each = { 36, 40, 44, 46, 50, 39, 56, 59 }, min = 0, max = 127, label = "Last Key", doc = "where two drums have a key, the one that begins there plays, else the one with fewer" },
      { "choke", "number", 0, each = { 0, 0, 1, 1, 0, 0, 0, 0 }, min = 0, max = 4, label = "Choke Group", doc = "those of one group end each other, as a closed hi-hat ends the open one; 0: none" },
      { "wave", "choice", "sine", each = { "sine", "triangle", "sine", "sine", "sine", "sine", "square", "sine" }, choices = { "sine", "triangle", "square" }, label = "Wave" },
      { "pitch", "real", 60, each = { 33, 54, 60, 60, 41, 60, 73, 56 }, min = 0, max = 127, label = "Pitch", unit = "st", step = 0.5, move = "audio", doc = "as a key's number: 60 is middle C's 262 Hz; of metal, its lowest" },
      { "track", "number", 0, each = { 0, 0, 0, 0, 100, 0, 0, 20 }, min = 0, max = 100, label = "Key Track", unit = "%", step = 5, move = "audio", doc = "how far its pitch goes up with its keys, from the first: so one drum is all the toms" },
      { "bend", "number", 0, each = { 30, 5, 0, 0, 7, 0, 0, 0 }, min = -96, max = 96, label = "Bend", unit = "st", move = "audio", doc = "how far above its pitch it begins; below 0: under it" },
      { "strike_rate", "number", 66, each = { 66, 66, 66, 66, 50, 66, 40, 66 }, min = 0, max = 99, label = "Strike Rate", move = "audio", doc = "how soon the bend and the modulator are over: 99 at once, as a DX7's rates" },
      { "ratio", "real", 1, each = { 1, 1, 1, 1, 1, 1, 1.48, 1 }, min = 0.1, max = 32, label = "Ratio", step = 0.01, move = "audio", doc = "the modulator's pitch: 2 is an octave above the drum's; between whole numbers it rings like metal" },
      { "mod", "number", 0, each = { 0, 0, 0, 0, 0, 0, 62, 0 }, min = 0, max = 99, label = "Modulator", move = "audio", doc = "how far a second sine moves the first, as the output level of a DX7's modulator" },
      { "tone", "number", 0, each = { 99, 90, 0, 0, 98, 0, 88, 0 }, min = 0, max = 99, label = "Tone Level", move = "audio", doc = "0.75 dB a step; 0: none" },
      { "tone_rate", "number", 50, each = { 42, 60, 50, 50, 45, 50, 50, 50 }, min = 0, max = 99, label = "Tone Rate", move = "audio", doc = "how fast it dies away: 99 at once, 60 in 0.1 s, 40 in 0.8, 20 in 5" },
      { "source", "choice", "white", each = { "white", "white", "metal", "metal", "white", "white", "white", "metal" }, choices = { "white", "metal" }, label = "Noise Kind", doc = "metal: six square waves out of tune, as the cymbals of old drum machines" },
      { "noise", "number", 0, each = { 0, 90, 94, 94, 0, 99, 0, 96 }, min = 0, max = 99, label = "Noise Level", move = "audio" },
      { "noise_rate", "number", 60, each = { 80, 55, 68, 42, 60, 50, 60, 32 }, min = 0, max = 99, label = "Noise Rate", move = "audio" },
      { "claps", "number", 1, each = { 1, 1, 1, 1, 1, 4, 1, 1 }, min = 1, max = 6, label = "Claps", doc = "how often the noise is struck, close together: several hands" },
      { "filter", "choice", "high", each = { "low", "high", "high", "high", "low", "band", "low", "high" }, choices = { "off", "low", "band", "high" }, label = "Noise Filter" },
      { "cutoff", "number", 100, each = { 100, 90, 118, 118, 90, 84, 100, 112 }, min = 0, max = 135, label = "Cutoff", unit = "st", move = "audio", doc = "the noise's alone, as a key's number" },
      { "resonance", "number", 0, each = { 0, 0, 20, 20, 0, 25, 0, 10 }, min = 0, max = 99, label = "Resonance", move = "audio" },
      { "drive", "number", 0, min = 0, max = 99, label = "Drive", move = "audio", doc = "dense, and then square: harder as it is struck, and cleaner as it dies away" },
      { "velocity", "number", 3, min = 0, max = 7, label = "K Vel. Sens." },
      { "level", "number", 0, each = { 2, 0, 0, 0, 0, 5, -1, -3 }, min = -48, max = 24, label = "Level", unit = "dB", move = "audio" },
      { "pan", "number", 0, each = { 0, 0, 20, 20, -25, 15, 35, -35 }, min = -100, max = 100, label = "Pan", step = 5, move = "audio" } },
  },
  feel = { brighter = { noise = 12 }, longer = { decay = 30 } },
  cc = { [72] = "voice.decay", [74] = "voice.noise" },
  banks = {
    { name = "Kits", voices = {
      { name = "Plain Kit" },
      { name = "Boom Kit", level = -3, drum1 = Boom, drum2 = { noise_rate = 48 }, drum5 = DeepTom, drum6 = { noise_rate = 43 } },
      { name = "Hard Kit", level = -4, drum1 = HardKick, drum2 = { noise = 96, tone_rate = 56, drive = 35, bend = 12 }, drum3 = TightHat, drum4 = TightOpen, drum5 = { drive = 30, bend = 14 }, drum8 = { noise_rate = 26 } },
      { name = "Operator Kit", drum1 = { ratio = 0.5, mod = 82, strike_rate = 60 }, drum2 = FMSnare, drum3 = WhiteHat, drum4 = WhiteOpen, drum5 = { ratio = 1.5, mod = 80 }, drum7 = Wood, drum8 = Gong },
      { name = "Small Kit", level = 2, tune = 7, decay = -14, drum1 = { tone_rate = 52 }, drum3 = WhiteHat, drum4 = WhiteOpen, drum7 = Wood },
      { name = "Brushes", level = 2, drum1 = { bend = 12, tone_rate = 50, level = -3 }, drum2 = { tone = 70, noise = 86, noise_rate = 40, filter = "band", cutoff = 94 }, drum3 = { source = "white", noise = 82, noise_rate = 58 },
        drum4 = { source = "white", noise = 82, noise_rate = 38 }, drum5 = { tone_rate = 36, bend = 3, level = -2 }, drum8 = { noise_rate = 22, noise = 90 } },
      { name = "Metal Works", level = -3, drum1 = { ratio = 1.41, mod = 88, strike_rate = 55, drive = 40 }, drum2 = { source = "metal", pitch = 62, mod = 90, ratio = 3.3, noise = 96 }, drum3 = TightHat, drum4 = TightOpen,
        drum5 = { ratio = 2.76, mod = 86, strike_rate = 35 }, drum6 = { source = "metal", pitch = 74, level = -4 }, drum7 = { wave = "sine", ratio = 3.53, mod = 85, strike_rate = 30, tone_rate = 38 }, drum8 = Gong },
      { name = "Wood and Skin", drum1 = { pitch = 38, bend = 10, tone_rate = 44 }, drum2 = Wood, drum3 = { source = "white", noise = 84, filter = "band", cutoff = 116, resonance = 50, noise_rate = 66 }, drum4 = { source = "white", noise = 84, filter = "band",
        cutoff = 114, resonance = 50, noise_rate = 50 }, drum5 = { bend = 3, ratio = 1.59, mod = 60, tone_rate = 48 }, drum6 = { claps = 2, cutoff = 92 }, drum7 = { wave = "sine", pitch = 90, mod = 0, tone_rate = 66 }, drum8 = { noise_rate = 50 } },
      { name = "Broken Machine", level = -8, drum1 = { wave = "square", drive = 70, bend = 60, strike_rate = 76 }, drum2 = { drive = 80, noise_rate = 62, filter = "band", cutoff = 104, resonance = 45 }, drum3 = { drive = 60, noise_rate = 78 }, drum4 = { drive = 60, noise_rate = 52 },
        drum5 = { wave = "square", bend = -24, drive = 50 }, drum6 = { claps = 6, drive = 50 }, drum7 = { ratio = 7.1, mod = 90 }, drum8 = { pitch = 73, drive = 40 } },
      { name = "Boom Bass", level = -11, play = "drum1", gate = true, drum1 = { pitch = 60, bend = 12, strike_rate = 72, tone_rate = 20, drive = 20 } },
      { name = "Tuned Toms", level = -5, play = "drum5", drum5 = { pitch = 60, bend = 4, pan = 0, tone_rate = 38 } },
      { name = "Tuned Metal", play = "drum7", drum7 = { wave = "sine", pitch = 60, ratio = 3.5, mod = 80, strike_rate = 34, tone_rate = 28, level = -2, pan = 0 } },
    } },
  },
}
