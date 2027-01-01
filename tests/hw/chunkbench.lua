-- What the audio takes on the Pi, whatever the synth core: each factory voice (up to 16)
-- held by eight TGs (fewer on a small Pi), all the notes they have, then every TG with all its
-- notes. The longest chunk of each quarter second, less the same with no note (the three cores'
-- parts together).
--
-- Usage: tools/deploy.py put tests/hw/chunkbench.lua lua/chunkbench.lua, then on the
-- console: lua dofile "SD:/lua/chunkbench.lua"  (a module put after the boot is not found by require)
-- (the CPU guard is stopped: restart afterwards. The notes sound, and what is set stays set.)
-- First, to have it otherwise: lua chunkbench = { synth = "pad", notes = 8, set = { overdrive = 24, ["filter.mode"] = "svf" } }
--   synth: another of the kernel's than the first; notes: the most of each TG; set: settings of every TG;
--   whole = true: every TG alone, not each voice first
local ffi, N, S = require "ffi", require "native", require "synth"
local want = rawget(_G, "chunkbench") or {}
local core = want.synth and require("cores").by[want.synth] or require("cores").first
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

all(function(tg)
  if want.synth then S.play_synth(tg, core.Name) end
  if want.notes then S.set(tg, "polyphony", want.notes) end
  for path, v in pairs(want.set or {}) do assert(S.set(tg, path, v)) end
end)
-- What the voices name is there (a wave, a font)
local function ready()
  local limit = N.md_clock_us() + 60e6
  local function waits()
    for tg = 1, N.md_tg_count() do if S.voice_waits and S.voice_waits(tg) then return true end end
  end
  while core.tick and waits() and N.md_clock_us() < limit do core.tick() N.md_watchdog_kick() end
end

local lines = {}
local function say(...) lines[#lines + 1] = string.format(...) end
all(S.silence)
ready()
local idle, one = longest(300)
say("%s, %d TGs, a chunk of %d frames at %d Hz: %d us to do it; silent %d us, the TGs' part %d", core.Name,
    N.md_tg_count(), chunk, rate, chunk * 1e6 / rate, idle, one)
local notes, some = want.notes or N.md_tg_voices(1), math.min(8, N.md_tg_count())
-- Keys from 30 up, a few steps apart, as many as there are notes
local function chord(tg)
  local step = math.max(1, math.floor(80 / notes))
  for k = 0, notes - 1 do S.note_on(tg, 30 + k * step, 100) end
end
local last
for n = 1, want.whole and 0 or math.min(16, core.PerBank) do
  for tg = 1, some do S.load_bank_voice(tg, 1, n) end
  if S.voice_name(1) == last then break end             -- (the bank has no more)
  last = S.voice_name(1)
  ready()                               -- (else what is heard is the voice before)
  for tg = 1, some do chord(tg) end
  local _, us = longest(250)
  say("%-16s %6.2f us a note a block of 64", S.voice_name(1), (us - one) / notes / some / (chunk / 64))
  all(S.silence)
end
local before = N.md_audio_underruns()
all(function(tg)
  S.load_bank_voice(tg, 1, (tg - 1) % math.min(16, core.PerBank) + 1)
end)
ready()
all(chord)
local us, _, d, a, b, c = longest(1000)
say("every TG, %d notes each: %d us (cores 1-3: %d, %d, %d; mix and effects %d); late: %d", notes, us,
    a, b, c, d, N.md_audio_underruns() - before)
all(S.silence)
print(table.concat(lines, "\n"))
print "chunkbench done"
