-- tgpresets.lua: the TG presets for engine.preset (minidexed.lua):
--
--   engine.preset = "TG16 96kHz"        -- or an alias: "default", "super-safe"
--
-- A preset sets how many TGs there are and how the sound is made for them:
--
--   tone_generators   engine.tone_generators
--   sample_rate       sound.sample_rate (Hz)
--   chunk_size        sound.chunk_size: samples per audio buffer, both
--                     channels (256 at 48 kHz: 128 frames, 2.7 ms). A
--                     larger chunk leaves more room for each, and the notes
--                     come that much later
--   polyphony         engine.polyphony, if set (else as for that many TGs:
--                     32 for up to 48 TGs on a Pi 4, 24 for 64)
--   oversampling      engine.oversampling, if set (else 1): the TGs alone
--                     at so many times the rate
--
-- Each of these that minidexed.lua sets itself replaces the preset's. A
-- name is matched without regard to case ("tg16 96khz" is "TG16 96kHz"), and
-- may have TG before it ("TG16x32x2x48" is "16x32x2x48").
--
-- The load measured on a Pi 4 (tests/hw/load.sh: every effect on, every
-- note struck at once; config.lua's ModelDefaults): 32 TGs of 32 notes at
-- 48 kHz take 48% of a chunk's time, 64 of 24 72%, 64 of 32 90%. A higher
-- rate costs as much more (96 kHz: twice): on a Pi 4, 16 TGs of 32 notes at
-- 192 kHz took 96% and 32 of 32 at 96 kHz 100% (tests/hw/load.sh,
-- 2026-12-21), so those two presets play 16 notes a TG (worst 78% and 68%).
-- engine.cpu_guard sheds notes before the sound can break up.
--
-- To add one: a row in M.Presets (and an alias in M.Aliases if wanted).

local M = {}

M.Presets = {
  ["TG16 48kHz safe"] = { tone_generators = 16, sample_rate = 48000, chunk_size = 512 },
  ["TG16 48kHz"]      = { tone_generators = 16, sample_rate = 48000, chunk_size = 256 },
  ["TG16 96kHz"]      = { tone_generators = 16, sample_rate = 96000, chunk_size = 256 },
  ["TG16 192kHz"]     = { tone_generators = 16, sample_rate = 192000, chunk_size = 1024, polyphony = 16 },
  ["TG32 48kHz"]      = { tone_generators = 32, sample_rate = 48000, chunk_size = 256 },
  ["TG32 96kHz"]      = { tone_generators = 32, sample_rate = 96000, chunk_size = 256, polyphony = 16 },
  ["TG64 48kHz"]      = { tone_generators = 64, sample_rate = 48000, chunk_size = 256 },
  -- risky: 90% of a chunk's time with every note struck
  ["TG64x32 48kHz"]   = { tone_generators = 64, sample_rate = 48000, chunk_size = 256, polyphony = 32 },
  -- oversampled: TGs x notes x oversampling x kHz
  ["32x32x2x48"]      = { tone_generators = 32, sample_rate = 48000, chunk_size = 256, polyphony = 32, oversampling = 2 },
  ["16x32x2x48"]      = { tone_generators = 16, sample_rate = 48000, chunk_size = 256, polyphony = 32, oversampling = 2 },
  ["16x32x4x48"]      = { tone_generators = 16, sample_rate = 48000, chunk_size = 256, polyphony = 32, oversampling = 4 },
  ["8x32x8x48"]       = { tone_generators = 8, sample_rate = 48000, chunk_size = 256, polyphony = 32, oversampling = 8 },
  ["8x16x16x48"]      = { tone_generators = 8, sample_rate = 48000, chunk_size = 256, polyphony = 16, oversampling = 16 },
}

-- Other names for presets
M.Aliases = {
  ["default"]    = "TG32 48kHz",          -- (a Pi 4's defaults, with no preset)
  ["super-safe"] = "TG16 48kHz safe",
  ["risky"]      = "TG64x32 48kHz",
}

-- The settings each field of a preset sets
M.Paths = {
  tone_generators = "engine.tone_generators", sample_rate = "sound.sample_rate",
  chunk_size = "sound.chunk_size", polyphony = "engine.polyphony",
  oversampling = "engine.oversampling",
}

-- The names, sorted (the presets', then the aliases')
function M.names()
  local names, aliases = {}, {}
  for name in pairs(M.Presets) do names[#names + 1] = name end
  for name in pairs(M.Aliases) do aliases[#aliases + 1] = name end
  table.sort(names)
  table.sort(aliases)
  for _, name in ipairs(aliases) do names[#names + 1] = name end
  return names
end

-- Preset name (or an alias; any case): its own name and its settings by
-- path ({ ["engine.tone_generators"] = 16, ... }), or nil
function M.find(name)
  if type(name) ~= "string" then return nil end
  local want = name:lower()
  local function lookup(t)
    for k, v in pairs(t) do
      if k:lower() == want then return k, v end
    end
  end
  local alias, target = lookup(M.Aliases)
  local key, preset = lookup(M.Presets)
  if not key and not alias then
    want = want:gsub("^tg", "")
    key, preset = lookup(M.Presets)
  end
  if alias then key, preset = target, M.Presets[target] end
  if not preset then return nil end
  local settings = {}
  for field, value in pairs(preset) do
    local path = M.Paths[field]
    if path then settings[path] = value end
  end
  return key, settings
end

return M
