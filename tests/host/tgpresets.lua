-- See tgpresets.sh. Argument: the repository
local repo = arg[1]
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/src/cores/dexed/lua/?.lua"
local config = require "config"
local tgpresets = require "tgpresets"

local Pi4 = { Model = 4, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true }
local failed, n = 0, 0
local function check(name, got, want)
  n = n + 1
  if got ~= want then
    failed = failed + 1
    print(("FAILED: %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
  end
end

-- resolved settings of root: TGs, rate, chunk, polyphony, and the warnings
local function resolve(root, platform)
  local c, warnings = config.resolve(root, platform or Pi4)
  return c.engine.tone_generators, c.sound.sample_rate, c.sound.chunk_size, c.engine.polyphony, warnings
end
local function expect(name, root, tgs, rate, chunk, poly, platform)
  local t, r, ch, p, w = resolve(root, platform)
  check(name .. ": TGs", t, tgs)
  check(name .. ": sample rate", r, rate)
  check(name .. ": chunk size", ch, chunk)
  check(name .. ": polyphony", p, poly)
  check(name .. ": no warnings", #w == 0 and "none" or table.concat(w, "; "), "none")
end

expect("no preset", {}, 32, 48000, 256, 32)
expect("TG16 48kHz safe", { engine = { preset = "TG16 48kHz safe" } }, 16, 48000, 512, 32)
expect("TG16 48kHz", { engine = { preset = "TG16 48kHz" } }, 16, 48000, 256, 32)
expect("TG16 96kHz", { engine = { preset = "TG16 96kHz" } }, 16, 96000, 256, 32)
expect("TG16 192kHz", { engine = { preset = "TG16 192kHz" } }, 16, 192000, 1024, 16)
expect("TG32 48kHz", { engine = { preset = "TG32 48kHz" } }, 32, 48000, 256, 32)
expect("TG32 96kHz", { engine = { preset = "TG32 96kHz" } }, 32, 96000, 256, 16)
expect("TG64 48kHz", { engine = { preset = "TG64 48kHz" } }, 64, 48000, 256, 24)
expect("TG64x32 48kHz", { engine = { preset = "TG64x32 48kHz" } }, 64, 48000, 256, 32)
expect("32x32x2x48", { engine = { preset = "32x32x2x48" } }, 32, 48000, 256, 32)
expect("16x32x2x48", { engine = { preset = "16x32x2x48" } }, 16, 48000, 256, 32)
expect("TG16x32x2x48", { engine = { preset = "TG16x32x2x48" } }, 16, 48000, 256, 32)
expect("16x32x4x48", { engine = { preset = "16x32x4x48" } }, 16, 48000, 256, 32)
expect("8x32x8x48", { engine = { preset = "8x32x8x48" } }, 8, 48000, 256, 32)
expect("8x16x16x48", { engine = { preset = "8x16x16x48" } }, 8, 48000, 256, 16)
expect("alias default", { engine = { preset = "default" } }, 32, 48000, 256, 32)
expect("alias super-safe", { engine = { preset = "super-safe" } }, 16, 48000, 512, 32)
expect("alias risky", { engine = { preset = "risky" } }, 64, 48000, 256, 32)
expect("any case", { engine = { preset = "tg16 96KHZ" } }, 16, 96000, 256, 32)
expect("the file's own replace it", { engine = { preset = "TG16 96kHz", polyphony = 8 },
                                      sound = { sample_rate = 44100 } }, 16, 44100, 256, 8)
expect("HDMI keeps its chunk", { engine = { preset = "TG16 192kHz" }, sound = { device = "hdmi" } },
       16, 192000, 2304, 16)
local Pi5 = { Model = 5, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true }
expect("8 channels keep theirs", { engine = { preset = "TG16 48kHz safe", tone_generators = 8 },
                                   sound = { device = "i2s", quad_dac_8chan = true } },
       8, 48000, 1024, 32, Pi5)
-- (8 channels only on a Pi 5, with i2s and 8 TGs: else stereo, and a warning)
for _, case in ipairs({
  { "Pi 4", Pi4, 8, "i2s", "only a Pi 5" },
  { "pwm", Pi5, 8, "pwm", "not i2s" },
  { "16 TGs", Pi5, 16, "i2s", "8 tone generators" },
}) do
  local _, _, ch, _, w = resolve({ engine = { preset = "TG16 48kHz safe", tone_generators = case[3] },
                                   sound = { device = case[4], quad_dac_8chan = true } }, case[2])
  check("8 channels, " .. case[1] .. ": stereo chunk", ch, 512)
  check("8 channels, " .. case[1] .. ": warned", #w == 1 and w[1]:find(case[5], 1, true) ~= nil, true)
end
-- (an unknown name: warned of, the defaults)
local t, r, ch, p, w = resolve({ engine = { preset = "TG99" } })
check("unknown: defaults", ("%d %d %d %d"):format(t, r, ch, p), "32 48000 256 32")
check("unknown: warned", #w == 1 and w[1]:find("not a preset", 1, true) ~= nil, true)
-- the oversampling: a preset's, the file's own over it, a power of 2, and
-- fewer notes by default
local function over(engine)
  local c, warnings = config.resolve({ engine = engine }, Pi4)
  return c.engine.oversampling, c.engine.polyphony, #warnings
end
for _, case in ipairs({
  { "none", {}, 1, 32, 0 }, { "2x", { preset = "32x32x2x48" }, 2, 32, 0 },
  { "16x", { preset = "8x16x16x48" }, 16, 16, 0 }, { "a preset without", { preset = "TG16 48kHz" }, 1, 32, 0 },
  { "the file's own", { preset = "8x32x8x48", oversampling = 4 }, 4, 32, 0 },
  { "by itself", { oversampling = 4 }, 4, 12, 0 }, { "8 TGs", { oversampling = 8, tone_generators = 8 }, 8, 24, 0 },
  { "not a power of 2", { oversampling = 6, tone_generators = 8 }, 4, 32, 1 },
}) do
  local o, notes, warned = over(case[2])
  check("oversampling, " .. case[1], o, case[3])
  check("oversampling, " .. case[1] .. ": polyphony", notes, case[4])
  check("oversampling, " .. case[1] .. ": warnings", warned, case[5])
end
-- every name found, each alias to a preset
for _, name in ipairs(tgpresets.names()) do
  check("found: " .. name, tgpresets.find(name) ~= nil, true)
end
for alias, target in pairs(tgpresets.Aliases) do
  check("alias " .. alias .. " to a preset", tgpresets.Presets[target] ~= nil, true)
end

-- The sample rate: HDMI has only its own (another halted the kernel at each
-- boot), as the device (the nearest, said) or beside it (not used)
-- And a Pi 5's I2S (another gave no sound)
local function rate(device, hz, also, platform)
  local c, w = config.resolve({ sound = { device = device, sample_rate = hz, also_hdmi = also },
                                screen = { enabled = true } }, platform or Pi4)
  return ("%s %s %d"):format(tostring(c.sound.sample_rate), tostring(c.sound.also_hdmi), #w)
end
for _, hz in ipairs(config.HdmiRates) do
  check("hdmi " .. hz, rate("hdmi", hz), hz .. " false 0")
  check("i2s and hdmi " .. hz, rate("i2s", hz), hz .. " true 0")
end
check("hdmi 64000", rate("hdmi", 64000), "48000 false 1")
check("hdmi 100000", rate("hdmi", 100000), "96000 false 1")
check("hdmi 47999", rate("hdmi", 47999), "48000 false 1")
check("i2s 64000, hdmi by the screen", rate("i2s", 64000), "64000 false 0")
check("i2s 64000, hdmi asked for", rate("i2s", 64000, true), "64000 false 1")
local Pi5 = {}
for k, v in pairs(Pi4) do Pi5[k] = v end
Pi5.Model = 5
check("i2s 64000 on a Pi 5", rate("i2s", 64000, false, Pi5), "48000 false 1")
check("i2s 24000 on a Pi 5", rate("i2s", 24000, false, Pi5), "22050 false 1")
check("i2s 96000 on a Pi 5", rate("i2s", 96000, false, Pi5), "96000 false 0")
-- Below 16384 Hz the engine's table of pitches overflows: from 22050 only
check("i2s 8000", rate("i2s", 8000):match(" (%d)$"), "1")
check("i2s 8000: a rate the engine plays", tonumber((rate("i2s", 8000):match("^%d+"))) >= 22050, true)

print(("tgpresets: %d checks, %d failed"):format(n, failed))
os.exit(failed == 0 and 0 or 1)
