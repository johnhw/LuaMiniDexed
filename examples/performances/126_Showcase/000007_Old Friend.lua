-- Showcase 7: an electric piano that is no recording: tines, hammers and pickups, worked out as you play. Play hard: it barks. With brushes.
-- Shown: a physical model, a chorus. The keys are on channel 1, the drums on 10. What plays by itself: the script showcase.
return {
  name = "Old Friend",
  load_scripts = "showcase",
  tempo = 76,
  tg = {
    { synth = "epiano", core = { epiano = { voice_data = { name = "Old Friend", level = 4, type = "suitcase", bark = 20, tone = -10 } } }, channel = 1, volume = 104, reverb_send = 25 },
    { synth = "drums", core = { drums = { voice_data = { name = "Soft Brushes", level = 2, drum1 = { bend = 12, time = 60, curve = 50, drive = 0, level = -1 }, drum2 = { tone = 62, drive = 0 }, drum3 = { source = "white", noise = 82, time = 54 }, drum8 = { time = 89, noise = 88 },
      drum9 = { noise = 74, cutoff = 88 }, drum10 = { noise = 86, filter = "band", cutoff = 94, sweep = 0, time = 68, curve = 30 }, drum11 = { noise = 0 } } } }, channel = 10, volume = 82, reverb_send = 25 },
  },
  effects = {
    reverb = { type = "dattorro", size = 0.55, level = 0.35 },
    chorus = { level = 0.35, rate = 0.35 },
  },
  mod = { macros = { { name = "Bark" }, { name = "Chorus" } }, routes = { { source = "macro1", target = "voice.bark", tg = 1, depth = 60 }, { source = "macro2", target = "chorus.level", depth = 0.5 } } },
}
