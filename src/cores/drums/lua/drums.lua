-- drums.lua (the core drums): a kit of up to sixteen computed drums on one TG. Each is a tone whose pitch falls, moved by a second sine as a DX7's
-- operator is, and noise, through a filter that moves, with a decay each for pitch, filter and volume; and one may be struck with another, as its layer.
-- Data only: what each field is for is in src/cores/api.md; what the drums are made of, in this core's README.md.

-- The drums that several kits have: what is not as a plain kit has it (the defaults, below). Drums 9 to 14 are layers there: the kick's click,
-- the snare's wires, the two hi-hats' sticks, the tom's stick and the cymbal's wash
local Boom = { pitch = 30, bend = 30, bend_time = 50, time = 80, curve = 50, drive = 15, level = 3 }
local HardKick = { bend = 48, bend_time = 40, bend_curve = 90, time = 60, curve = 15, drive = 50 }
local HardClick = { noise = 96, cutoff = 108, time = 22, drive = 30, level = 1 }
local FMSnare = { wave = "sine", pitch = 55, bend = 9, ratio = 1.7, mod = 84, bend_time = 55, tone = 90 }
local TightHat = { pitch = 66, time = 45, cutoff = 117 }
local TightOpen = { pitch = 66, time = 62, cutoff = 116 }
local WhiteHat = { source = "white", noise = 92, cutoff = 112, time = 48 }
local WhiteOpen = { source = "white", noise = 92, cutoff = 110, time = 64 }
local None = { noise = 0 }
local DeepTom = { pitch = 38, bend = 12, time = 72 }
local Wood = { tone = 99, wave = "sine", pitch = 84, ratio = 2.4, mod = 78, bend_time = 42, time = 46, curve = 60, noise = 0, level = -7 }
local Gong = { tone = 92, pitch = 53, ratio = 1.41, mod = 92, bend_time = 88, time = 91, curve = 60, noise = 0 }

-- What General MIDI has on a key: a drum is called by what most of its keys are
local Names = { [54] = "Tambourine", [56] = "Cowbell", [58] = "Vibraslap", [69] = "Cabasa", [70] = "Maracas", [75] = "Claves",
  [37] = "Side stick", [39] = "Clap", [42] = "Closed hat", [44] = "Closed hat", [46] = "Open hat" }
for name, keys in pairs { Kick = { 35, 36 }, Snare = { 38, 40 }, Tom = { 41, 43, 45, 47, 48, 50 }, Cymbal = { 49, 51, 52, 53, 55, 57, 59 }, Bongo = { 60, 61 },
  Conga = { 62, 63, 64 }, Timbale = { 65, 66 }, Agogo = { 67, 68 }, Whistle = { 71, 72 }, Guiro = { 73, 74 }, ["Wood block"] = { 76, 77 }, Cuica = { 78, 79 },
  Triangle = { 80, 81 } } do
  for _, key in ipairs(keys) do Names[key] = name end
end

return {
  name = "drums", label = "Drums", draft = true, name_size = 20, struck = true, code = "drumkeys",
  controllers = { pitch = "Pitch" },
  voice = {
    { "play", "choice", "kit", choices = { "kit", "drum1", "drum2", "drum3", "drum4", "drum5", "drum6", "drum7", "drum8", "drum9", "drum10", "drum11", "drum12", "drum13", "drum14", "drum15", "drum16" }, label = "Play",
      texts = { "Kit", "Drum 1", "Drum 2", "Drum 3", "Drum 4", "Drum 5", "Drum 6", "Drum 7", "Drum 8", "Drum 9", "Drum 10", "Drum 11", "Drum 12", "Drum 13", "Drum 14", "Drum 15", "Drum 16" },
      doc = "kit: each drum on its own keys; or one drum, with its layers, over the whole keyboard, at the key's pitch, middle C as it is" },
    { "gate", "bool", false, label = "Keys End It", doc = "off: a drum sounds to its end, as drums do; on: only while its key is down (a bass, a held cymbal)" },
    { "tune", "number", 0, min = -48, max = 48, label = "Tune", unit = "st", move = "audio", doc = "of all" },
    { "decay", "number", 0, min = -99, max = 99, label = "Decay", move = "audio", doc = "of all: 7.5 is twice as long" },
    { "noise", "number", 0, min = -48, max = 24, label = "All Noise", unit = "dB", move = "audio", doc = "of all: brighter, or only the tones" },
    { "level", "number", 0, min = -48, max = 24, label = "Level", unit = "dB", move = "audio" },
    { group = "drum", count = 16, label = "Drum", short = "D", by = 4,
      called = { from = "key", to = "last", layer = "layer", sounds = { "tone", "noise" }, names = Names },
      { "on", "bool", true, move = "step", label = "On", doc = "off: silent, with its keys still its own; its layers sound" },
      { "key", "number", 60, each = { 35, 37, 42, 46, 41, 39, 56, 49, 60, 60, 60, 60, 60, 60, 60, 60 }, min = 0, max = 127, label = "Key", scale = "note", doc = "the first that plays it (as General MIDI has them: 36 a kick, 38 a snare, 42 and 46 the hi-hats)" },
      { "last", "number", 60, each = { 36, 40, 44, 46, 50, 39, 56, 59, 60, 60, 60, 60, 60, 60, 60, 60 }, min = 0, max = 127, label = "Last Key", scale = "note", doc = "where two drums have a key, the one that begins there plays, else the one with fewer" },
      { "layer", "number", 0, each = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4, 5, 8, 0, 0 }, min = 0, max = 16, label = "Layer Of", least = "None", doc = "struck with the drum of that number, whatever its own keys are; 0: a drum by itself" },
      { "choke", "number", 0, each = { 0, 0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }, min = 0, max = 4, label = "Choke Group", least = "None", doc = "those of one group end each other, with their layers, as a closed hi-hat ends the open one; 0: none" },
      { "velocity", "number", 3, min = 0, max = 7, label = "K Vel. Sens." },
      { "tone", "number", 0, each = { 99, 92, 0, 0, 98, 0, 88, 0, 0, 0, 0, 0, 0, 0, 0, 0 }, min = 0, max = 99, label = "Tone Level", page = "Pitch", least = "Off", move = "audio", doc = "0.75 dB a step; 0: none. A drum with neither tone nor noise is not there" },
      { "wave", "choice", "sine", each = { "sine", "triangle", "sine", "sine", "sine", "sine", "square", "sine", "sine", "sine", "sine", "sine", "sine", "sine", "sine", "sine" }, choices = { "sine", "triangle", "square" }, label = "Wave", page = "Pitch" },
      { "fixed", "bool", false, label = "Fixed", page = "Pitch", doc = "on: its tone is at Frequency, whatever key, bend or Tune there is" },
      { "hz", "real", 100, min = 10, max = 16000, log = true, label = "Frequency", page = "Pitch", unit = "Hz", move = "audio", when = { "fixed", true } },
      { "pitch", "real", 60, each = { 33, 54, 58, 58, 41, 60, 73, 54, 60, 60, 60, 60, 60, 60, 60, 60 }, min = 0, max = 127, label = "Pitch", page = "Pitch", scale = "note", when = { "fixed", false }, step = 0.5, move = "audio", doc = "as a key's number: 60 is middle C's 262 Hz; of metal, its lowest" },
      { "track", "number", 0, each = { 0, 0, 0, 0, 100, 0, 0, 20, 0, 0, 0, 0, 0, 0, 0, 0 }, min = 0, max = 100, label = "Key Track", page = "Pitch", unit = "%", when = { "fixed", false }, step = 5, move = "audio", doc = "how far its pitch goes up with its keys, from the first: so one drum is all the toms" },
      { "bend", "number", 0, each = { 40, 10, 0, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }, min = -96, max = 96, label = "Bend", page = "Pitch", unit = "st", move = "audio", doc = "how far above its pitch it begins; below 0: under it" },
      { "bend_time", "number", 50, each = { 46, 36, 50, 50, 56, 50, 72, 50, 50, 50, 50, 50, 50, 50, 50, 50 }, min = 0, max = 99, label = "Bend Time", page = "Pitch", scale = "time", move = "audio", doc = "until the bend and the modulator are over" },
      { "bend_curve", "number", 70, each = { 85, 70, 70, 70, 70, 70, 70, 70, 70, 70, 70, 70, 70, 70, 70, 70 }, min = -99, max = 99, label = "Bend Curve", page = "Pitch", move = "audio", doc = "-99 holds, then drops; 0 a straight line; 70 as a string dies away; 99 falls at once, with a long tail" },
      { "ratio", "real", 1, each = { 1, 1, 1, 1, 1, 1, 1.48, 1, 1, 1, 1, 1, 1, 1, 1, 1 }, min = 0.1, max = 32, label = "Ratio", page = "Pitch", step = 0.01, move = "audio", doc = "the modulator's pitch: 2 is an octave above the drum's; between whole numbers it rings like metal" },
      { "mod", "number", 0, each = { 0, 0, 0, 0, 0, 0, 62, 0, 0, 0, 0, 0, 0, 0, 0, 0 }, min = 0, max = 99, label = "Modulator", page = "Pitch", move = "audio", doc = "how far a second sine moves the first, as the output level of a DX7's modulator" },
      { "noise", "number", 0, each = { 0, 0, 95, 95, 0, 99, 0, 96, 92, 95, 90, 88, 84, 92, 0, 0 }, min = 0, max = 99, label = "Noise Level", page = "Noise", move = "audio" },
      { "source", "choice", "white", each = { "white", "white", "cymbal", "cymbal", "white", "white", "white", "cymbal", "white", "white", "white", "white", "white", "white", "white", "white" }, choices = { "white", "metal", "cymbal" }, label = "Noise Kind", page = "Noise", doc = "metal: six square waves out of tune, as the cymbals of old drum machines; cymbal: twelve, and some white noise" },
      { "claps", "number", 1, each = { 1, 1, 1, 1, 1, 4, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1 }, min = 1, max = 6, label = "Claps", page = "Noise", doc = "how often it is struck, close together: several hands" },
      { "filter", "choice", "off", each = { "off", "off", "high", "high", "off", "band", "low", "high", "low", "high", "band", "band", "band", "high", "off", "off" }, choices = { "off", "low", "band", "high" }, texts = { "Off", "Lowpass", "Bandpass", "Highpass" }, label = "Filter", page = "Filter", doc = "of all of it, tone and noise" },
      { "cutoff", "number", 100, each = { 100, 100, 110, 109, 100, 84, 112, 103, 100, 78, 104, 104, 90, 114, 100, 100 }, min = 0, max = 135, label = "Cutoff", page = "Filter", scale = "pitch", most = "Open", move = "audio", doc = "as a key's number" },
      { "resonance", "number", 0, each = { 0, 0, 10, 10, 0, 25, 0, 5, 0, 10, 10, 10, 20, 0, 0, 0 }, min = 0, max = 99, label = "Resonance", page = "Filter", move = "audio" },
      { "sweep", "number", 0, each = { 0, 0, -10, -12, 0, 0, 0, -16, 0, -10, 0, 0, 0, 0, 0, 0 }, min = -135, max = 135, label = "Sweep", page = "Filter", unit = "st", move = "audio", doc = "how far above its cutoff the filter begins; below 0: under it" },
      { "sweep_time", "number", 50, each = { 50, 50, 36, 50, 50, 50, 50, 64, 50, 44, 50, 50, 50, 50, 50, 50 }, min = 0, max = 99, label = "Sweep Time", page = "Filter", scale = "time", move = "audio" },
      { "sweep_curve", "number", 70, min = -99, max = 99, label = "Sweep Curve", page = "Filter", move = "audio", doc = "as the bend's" },
      { "level", "number", 0, each = { 2, 3, 2, 1, 1, 7, 3, -3, -3, 2, -2, -5, -3, -7, 0, 0 }, min = -48, max = 24, label = "Level", page = "Volume", unit = "dB", move = "audio" },
      { "time", "number", 50, each = { 63, 53, 51, 67, 66, 60, 62, 86, 18, 59, 35, 52, 24, 75, 50, 50 }, min = 0, max = 99, label = "Time", page = "Volume", scale = "time", move = "audio", doc = "until it is silent" },
      { "curve", "number", 70, each = { 30, 40, 55, 50, 40, 65, 65, 65, 40, 50, 55, 60, 50, 65, 70, 70 }, min = -99, max = 99, label = "Curve", page = "Volume", move = "audio", doc = "as the bend's: a lower one has more body, and ends sooner" },
      { "drive", "number", 0, each = { 25, 12, 0, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }, min = 0, max = 99, label = "Drive", page = "Volume", move = "audio", doc = "dense, and then square: harder as it is struck, and cleaner as it dies away" },
      { "pan", "number", 0, each = { 0, 0, 20, 20, -25, 15, 35, -35, 0, 0, 20, 20, -25, -35, 0, 0 }, min = -100, max = 100, label = "Pan", page = "Volume", scale = "pan", step = 5, move = "audio" } },
  },
  feel = { brighter = { noise = 4 }, longer = { decay = 30 } },
  cc = { [72] = "voice.decay", [74] = "voice.noise" },
  banks = {
    { name = "Kits", voices = {
      { name = "Plain Kit" },
      { name = "Boom Kit", level = -4, drum1 = Boom, drum2 = { time = 55 }, drum5 = DeepTom, drum9 = { level = -8 }, drum10 = { time = 64 } },
      { name = "Hard Kit", level = -5, drum1 = HardKick, drum2 = { time = 54, drive = 40, bend = 16, curve = 30 }, drum3 = TightHat, drum4 = TightOpen, drum5 = { drive = 35, bend = 16, curve = 30 }, drum8 = { time = 90 },
        drum9 = HardClick, drum10 = { noise = 97, drive = 30, level = 1 }, drum13 = { noise = 92 } },
      { name = "Operator Kit", drum1 = { ratio = 0.5, mod = 82, bend_time = 52 }, drum2 = FMSnare, drum3 = WhiteHat, drum4 = WhiteOpen, drum5 = { ratio = 1.5, mod = 80 }, drum7 = Wood, drum8 = Gong, drum11 = None, drum12 = None, drum14 = None },
      { name = "Small Kit", level = 2, tune = 7, decay = -10, drum1 = { time = 54, drive = 0 }, drum3 = WhiteHat, drum4 = WhiteOpen, drum7 = Wood, drum9 = { level = -8 }, drum11 = None, drum12 = None },
      { name = "Brushes", level = 2, drum1 = { bend = 14, time = 58, curve = 50, drive = 0, level = 0 }, drum2 = { tone = 74, drive = 0 }, drum3 = { source = "white", noise = 84, time = 54 }, drum4 = { source = "white", noise = 84, time = 70 },
        drum5 = { time = 70, bend = 4, drive = 0, level = -1 }, drum8 = { time = 88, noise = 90 }, drum9 = { noise = 80, cutoff = 88 }, drum10 = { noise = 88, filter = "band", cutoff = 94, sweep = 0, time = 70, curve = 30 }, drum11 = None, drum12 = None, drum13 = { noise = 76 } },
      { name = "Metal Works", level = -3, drum1 = { ratio = 1.41, mod = 88, bend_time = 56, drive = 45 }, drum2 = { pitch = 62, mod = 90, ratio = 3.3, bend_time = 50 }, drum3 = TightHat, drum4 = TightOpen,
        drum5 = { ratio = 2.76, mod = 86, bend_time = 77 }, drum6 = { source = "metal", pitch = 74, level = -4 }, drum7 = { wave = "sine", ratio = 3.53, mod = 85, bend_time = 80, time = 73 }, drum8 = Gong, drum10 = { source = "cymbal", pitch = 62, noise = 97 } },
      { name = "Wood and Skin", drum1 = { pitch = 38, bend = 14, time = 62 }, drum2 = Wood, drum3 = { source = "white", noise = 86, filter = "band", cutoff = 110, resonance = 50, time = 46 }, drum4 = { source = "white", noise = 86, filter = "band", cutoff = 108, resonance = 50, time = 60 },
        drum5 = { bend = 5, ratio = 1.59, mod = 60, time = 64 }, drum6 = { claps = 2, cutoff = 92 }, drum7 = { wave = "sine", pitch = 90, mod = 0, time = 48 }, drum8 = { time = 66 }, drum9 = { filter = "band", cutoff = 84 }, drum10 = { noise = 0 }, drum11 = None, drum12 = None },
      { name = "Broken Machine", level = -8, drum1 = { wave = "square", drive = 70, bend = 60, bend_time = 38 }, drum2 = { drive = 60 }, drum3 = { source = "metal", drive = 60, time = 36 }, drum4 = { source = "metal", drive = 60, time = 55 },
        drum5 = { wave = "square", bend = -24, drive = 50 }, drum6 = { claps = 6, drive = 50 }, drum7 = { ratio = 7.1, mod = 90 }, drum8 = { source = "metal", pitch = 73, drive = 40 }, drum10 = { drive = 80, filter = "band", cutoff = 104, resonance = 45, time = 50 } },
      { name = "Boom Bass", level = -9, play = "drum1", gate = true, drum1 = { pitch = 60, bend = 14, bend_time = 40, time = 91, curve = 50, drive = 25 }, drum9 = { level = -14 } },
      { name = "Tuned Toms", level = -5, play = "drum5", drum5 = { pitch = 60, bend = 5, pan = 0, time = 72, curve = 60 }, drum13 = { pan = 0 } },
      { name = "Tuned Metal", play = "drum7", drum7 = { wave = "sine", pitch = 60, ratio = 3.5, mod = 80, bend_time = 78, time = 81, level = -2, pan = 0 } },
    } },
  },
}
