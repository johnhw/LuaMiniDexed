-- piano.lua (the core piano): a piano, by a model of its strings. Data only: what each field is for is in src/cores/api.md; how it
-- sounds as it does, in this core's README.md. All but the pitch and the level are read as a note is struck: one that sounds goes on as it is.
return {
  name = "piano", label = "Piano", draft = true, name_size = 16,
  controllers = { pitch = "Vibrato" },
  voice = {
    { "hammer", "number", 0, min = -100, max = 100, label = "Hammer", move = "note", doc = "its felt: soft and dull, to hard and bright. Like the parameters after it, heard from the next note on" },
    { "touch", "number", 50, min = 0, max = 100, label = "Touch", unit = "%", doc = "how much softer a soft note is: 0 only duller, 50 about 15 dB from hard to softest" },
    { "board", "number", 0, min = -100, max = 100, label = "Soundboard", move = "note", doc = "how long the knock of the hammer on the board lasts: a quarter as long, to four times" },
    { "ring", "number", 100, min = 0, max = 400, label = "Ring", unit = "%", step = 10, move = "note", doc = "how much the board goes on and feeds the strings, as with the pedal down" },
    { "detune", "number", 10, min = 0, max = 100, label = "String Detune", move = "note", doc = "how far apart a key's two strings are: 0 one pitch, 10 a tuned piano, 100 a bar room's" },
    { "stiffness", "number", 28, min = 0, max = 100, label = "Stiffness", move = "note", doc = "of the strings: how sharp their high partials are. 0 a harp, 28 a piano, 100 iron bars" },
    { "decay", "number", 0, min = -100, max = 100, label = "Decay", move = "note", doc = "how long a held note rings: a quarter as long, to four times" },
    { "release", "number", 0, min = -100, max = 100, label = "Release", move = "note", doc = "and once the damper is on it: an eighth as long, to eight times" },
    { "coarse", "number", 0, min = -48, max = 48, label = "Coarse", unit = "st", move = "note", doc = "the strings of another key, not this one tuned" },
    { "fine", "number", 0, min = -100, max = 100, label = "Fine", unit = "ct", move = "note" },
    { "level", "number", 0, min = -48, max = 12, label = "Level", unit = "dB", move = "note" },
  },
  feel = { brighter = { hammer = 50 }, longer = { decay = 40, release = 35 } },
  cc = { [71] = "voice.stiffness", [72] = "voice.release", [74] = "voice.hammer" },
  banks = {
    { name = "Piano", voices = {
      { name = "Piano" },
      { name = "Bright Piano", level = -2, hammer = 60 },
      { name = "Mellow Piano", level = 3, hammer = -60, touch = 40 },
      { name = "Bar Room", level = 2, hammer = 50, detune = 70, board = -30 },
      { name = "Felt", level = 7, hammer = -100, touch = 30, decay = -30, board = -60 },
      { name = "Open Strings", level = -4, ring = 300, board = 40, release = 90, decay = 30 },
      { name = "Prepared", level = 6, stiffness = 100, decay = -70, hammer = 40, board = -80 },
      { name = "Harp", level = 9, stiffness = 0, hammer = -40, ring = 0, board = -100, release = 90, decay = 20 },
      { name = "Hammered Strings", level = 4, hammer = 90, detune = 30, board = -90, ring = 0, release = 80, stiffness = 10 },
      { name = "Toy Piano", level = 5, coarse = 24, stiffness = 90, decay = -60, hammer = 30, board = -70 },
      { name = "Bowed Board", level = -8, board = 100, ring = 400, hammer = -70, decay = 80, release = 60 },
      { name = "Piano Wobble", lfo1 = { shape = "sine", rate = 0.6 }, route1 = { source = "lfo1", target = "fine", depth = 12 } },
    } },
  },
}
