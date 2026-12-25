-- What the audio takes on the Pi, whatever the synth core: each factory voice (up to 16)
-- held by as many notes as TG 1 has, then every TG with all its notes. The longest chunk
-- of each quarter second, less the same with no note (the three cores' parts together: any
-- of them may take TG 1).
--
-- Usage: tools/deploy.py put tests/hw/chunkbench.lua lua/chunkbench.lua, then on the
-- console: lua package.loaded.chunkbench = nil; require "chunkbench"
-- (the CPU guard is stopped: restart afterwards. The notes sound.)
local ffi, N, S = require "ffi", require "native", require "synth"
local core = require "synthcore"
local parts = ffi.new("unsigned[4]")
local cfg = require("config").current
local chunk, rate = cfg.sound.chunk_size / 2, cfg.sound.sample_rate      -- (frames: it counts both channels)
require("cpuguard").stop()

local function longest(ms)              -- the longest chunk in ms, and its parts (us)
  local function wait(t0, t) while N.md_clock_us() - t0 < t * 1000 do N.md_watchdog_kick() end end
  wait(N.md_clock_us(), 60)             -- (the notes' starts are over)
  N.md_audio_chunk_max(1)
  wait(N.md_clock_us(), ms)
  local us = N.md_audio_chunk_max(0)
  N.test.md_test_audio_chunk_parts(parts)
  return us, parts[0] + parts[1] + parts[2], parts[3], parts[0], parts[1], parts[2]
end
local function all(fn) for tg = 1, N.md_tg_count() do fn(tg) end end

local lines = {}
local function say(...) lines[#lines + 1] = string.format(...) end
all(S.silence)
local idle, one = longest(300)
say("%s, %d TGs, a chunk of %d frames at %d Hz: %d us to do it; silent %d us, the TGs' part %d", core.Name,
    N.md_tg_count(), chunk, rate, chunk * 1e6 / rate, idle, one)
local notes = N.md_tg_voices(1)
for n = 1, math.min(16, core.PerBank) do
  S.load_bank_voice(1, 1, n)
  for k = 0, notes - 1 do S.note_on(1, 48 + k * 3, 100) end
  local _, us = longest(250)
  say("%-16s %6.2f us a note a block of 64", S.voice_name(1), (us - one) / notes / (chunk / 64))
  S.silence(1)
end
local before = N.md_audio_underruns()
all(function(tg)
  S.load_bank_voice(tg, 1, (tg - 1) % math.min(16, core.PerBank) + 1)
  for k = 0, N.md_tg_voices(tg) - 1 do S.note_on(tg, 40 + k * 4, 100) end
end)
local us, _, d, a, b, c = longest(1000)
say("every TG, %d notes each: %d us (cores 1-3: %d, %d, %d; mix and effects %d); late: %d", N.md_tg_voices(1), us,
    a, b, c, d, N.md_audio_underruns() - before)
all(S.silence)
print(table.concat(lines, "\n"))
print "chunkbench done"
