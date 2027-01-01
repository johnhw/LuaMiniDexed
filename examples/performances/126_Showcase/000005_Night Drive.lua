-- Showcase 5: a band in a box: the analogue synth's bass and lead, and a drum kit on one TG. Play the lead on channel 1; the bass is on 2, the drums
-- on 10, for a pad controller. Shown: several synths at once, a groove. What plays by itself: the script showcase.
return {
  name = "Night Drive",
  load_scripts = "showcase",
  tempo = 104,
  tg = {
    { synth = "analog", core = { analog = { voice_data = { name = "Night Lead", level = -5, osc2 = { wave = "saw", fine = 9 }, filter = { cutoff = 84, resonance = 25, drive = 15, track = 50, velocity = 20 }, env = { rate1 = 88, rate4 = 60 },
      lfo1 = { speed = 34, delay = 40 }, eg1 = { rate2 = 55, level2 = 60, level3 = 40 }, route1 = { source = "eg1", target = "filter.cutoff", depth = 18 } } } }, channel = 1, mod_wheel = { pitch = false }, volume = 90, reverb_send = 30, delay_send = 45 },
    { synth = "analog", core = { analog = { voice_data = { name = "Night Bass", level = 4, osc2 = { wave = "pulse", coarse = -12, level = -3 }, coarse = -12, filter = { cutoff = 46, resonance = 35, drive = 25, track = 40, velocity = 25 }, key_sync = true,
      env = { rate2 = 50, rate4 = 72, level2 = 90, level3 = 80 }, eg1 = { rate2 = 68, rate3 = 55, level2 = 20, level3 = 0 }, route1 = { source = "eg1", target = "filter.cutoff", depth = 34 } } } }, channel = 2, volume = 100 },
    { synth = "analog", core = { analog = { voice_data = { name = "Night Air", level = -6, osc2 = { wave = "saw", fine = -8 }, osc1 = { stack = 3, spread = 25 }, filter = { type = "low12", cutoff = 70, track = 40 }, env = { rate1 = 48, rate4 = 44 } } } }, channel = 3, volume = 78, reverb_send = 60 },
    { synth = "drums", core = { drums = { voice_data = { name = "Night Kit", drum1 = { drive = 35 }, drum2 = { drive = 25, pitch = 52 }, drum10 = { time = 64, level = 4 } } } }, channel = 10, volume = 112, reverb_send = 10 },
  },
  effects = {
    reverb = { type = "dattorro", size = 0.75, level = 0.4 },
    delay = { time_left = 433, time_right = 288, feedback = 0.4, tone = 4500, ping_pong = 1, level = 0.35 },
  },
  mod = { macros = { { name = "Bass Opens" }, { name = "Drum Noise" } },
    routes = { { source = "macro1", target = "voice.filter.cutoff", tg = 2, depth = 40 }, { source = "macro2", target = "voice.noise", tg = 4, depth = 12 }, { source = "mod_wheel", target = "voice.filter.cutoff", tg = 1, depth = 30 } } },
}
