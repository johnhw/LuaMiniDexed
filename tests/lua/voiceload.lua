-- Test of a note struck at once after its TG's voice is loaded (before the
-- audio core renders again): it plays from its attack. Synth_Dexed's load
-- left the voice's refresh to the next render, which put every live note
-- at its envelopes' sustain level: E.PIANO 1 (level 3 is 0 on its
-- carriers) was then silent, level 0.06 rather than 15 (log2, 6 dB a
-- step). A program change and a note together did this. Run with the
-- console command "test voiceload". Leaves TG 1 silent.

local N = require "native"
local synth = require "synth"
local hash = require "tests.hash"
local rom = require "voices_rom"

local M = {}

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

-- TG 1's loudest sounding voice
local function loudest()
  local best = 0
  for i = 1, N.md_tg_voices(1) do
    local v = synth.voice_info(1, i)
    if v and v.sounding and v.level > best then best = v.level end
  end
  return best
end

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(cond, what)
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end

  local voice = require("ffi").new("uint8_t[156]")
  local hex = rom[11]                   -- E.PIANO 1
  for i = 0, 155 do voice[i] = tonumber(hex:sub(2 * i + 1, 2 * i + 2), 16) end

  N.md_tg_control(1, 3, 0)              -- panic
  wait_ms(10)
  for round = 1, 3 do
    synth.voice_load(1, voice)
    N.md_tg_keydown(1, 60, 100)    -- before the next render
    wait_ms(30)
    local level = loudest()
    log(("round %d: level %.3f"):format(round, level))
    check(level > 8, ("round %d: the note sounds from its attack"):format(round))
    N.md_tg_keyup(1, 60)
    N.md_tg_control(1, 3, 0)
    wait_ms(10)
  end

  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
