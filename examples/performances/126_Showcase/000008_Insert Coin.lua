-- Showcase 8: what the old home computers and consoles had: two squares, a triangle and noise. The lead is on channel 1, for you.
-- Shown: the retro synth, quick chords of one voice. What plays by itself: the script showcase.
return {
  name = "Insert Coin",
  load_scripts = "showcase",
  tempo = 138,
  tg = {
    { synth = "retro", core = { retro = { voice = 4 } }, channel = 1, mod_wheel = { pitch = false }, volume = 92, pan = 74, delay_send = 30 },
    { synth = "retro", core = { retro = { voice = 2 } }, channel = 2, volume = 66, pan = 44, delay_send = 10 },
    { synth = "retro", core = { retro = { voice = 8 } }, channel = 3, volume = 100 },
    { synth = "retro", core = { retro = { voice = 19 } }, channel = 10, note_high = 37, volume = 104 },
    { synth = "retro", core = { retro = { voice = 20 } }, channel = 10, note_low = 38, note_high = 40, volume = 88 },
    { synth = "retro", core = { retro = { voice = 21 } }, channel = 10, note_low = 42, volume = 62 },
  },
  effects = { delay = { time_left = 326, time_right = 217, feedback = 0.3, tone = 6000, ping_pong = 1, level = 0.3 } },
  mod = { routes = { { source = "mod_wheel", target = "voice.osc1.width", tg = 1, depth = 30 } } },
}
