-- Showcase 6: a choir, held still and looked into. The mod wheel goes through its vowels; hold a low chord and wait.
-- Shown: the granular synth, slow modulation. What plays by itself: the script showcase.
return {
  name = "Frozen Voices",
  load_scripts = "showcase",
  tempo = 60,
  tg = {
    { synth = "grain", core = { grain = { voice_data = { name = "Held Choir", level = -1, grain = { spray = 6, size = 300, rate = 26, scatter = 6 }, env = { rate1 = 46, rate4 = 36 }, lfo2 = { rate = 0.05 },
      route1 = { source = "lfo2", target = "grain.position", depth = 12 } } } }, channel = "omni", volume = 92, reverb_send = 90, mod_wheel = { pitch = false } },
    { synth = "grain", core = { grain = { voice_data = { name = "Glints", level = 1, sound = { shape = "bells" }, grain = { spray = 100, size = 160, rate = 3, shape = -80, octaves = 60 }, coarse = 12, env = { rate1 = 30, rate4 = 30 } } } }, channel = "omni", volume = 74, reverb_send = 99, mod_wheel = { pitch = false }, delay_send = 60 },
  },
  effects = {
    reverb = { type = "dattorro", size = 1, level = 0.85 },
    delay = { time_left = 750, time_right = 500, feedback = 0.55, tone = 4000, ping_pong = 1, level = 0.4 },
  },
  mod = { routes = { { source = "mod_wheel", target = "voice.grain.position", tg = 1, depth = 75 }, { source = "aftertouch", target = "voice.grain.scatter", tg = 1, depth = 400 } } },
}
