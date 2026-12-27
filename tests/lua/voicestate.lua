-- Test of the voice state (synth.voice_count, synth.voice_info), and through
-- it Synth_Dexed's voice choice (cores/dexed/patches/synth-dexed-voices.diff): a note
-- takes the quietest voice whose key is up, and with every key down, the
-- oldest note's voice. Also lua/channels.lua. Run with the console command
-- "test voicestate". The hash covers each check's name and result. Leaves
-- TG 1 silent.

local N = require "native"
local synth = require "synth"
local channels = require "channels"
local targets = require "targets"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

-- The voices of TG 1, from 1
local function voices()
  local list = {}
  while true do
    local v = synth.voice_info(1, #list + 1)
    if not v then break end
    list[#list + 1] = v
  end
  return list, #list
end

-- The voice playing note (its key down), or nil
local function voice_of(note)
  local list, n = voices()
  for i = 1, n do
    if list[i].down and list[i].note == note then return i, list[i] end
  end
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

  -- channels.lua
  local C = channels
  check(C.engine("off") == 17 and C.engine(1) == 0 and C.engine(16) == 15
        and C.engine("omni") == 16, "channels.engine")
  check(C.name(1) == "1" and C.name(16) == "16" and C.name(C.Omni) == "Omni"
        and C.name(C.Disabled) == "Off", "channels.name")
  check(C.matches(3, 3) and not C.matches(3, 4) and C.matches(C.Omni, 9)
        and not C.matches(C.Disabled, 1), "channels.matches")
  check(#C.All == 18 and C.All[1] == 1 and C.All[17] == "omni", "channels.All")

  N.md_tg_control(1, targets.Control.panic, 0)
  wait_ms(20)
  local _, n = voices()
  check(n == N.md_tg_voices(1), "a voice for each of md_tg_voices(1)")
  check(synth.voice_info(1, n + 1) == nil and synth.voice_info(1, 0) == nil
        and synth.voice_info(100, 1) == nil, "no voice beyond")

  -- a key down: one voice down, sounding, at its note, with a level
  N.md_tg_keydown(1, 60, 100)
  wait_ms(20)
  local sounding, down = synth.voice_count(1)
  local i60, v60 = voice_of(60)
  check(down == 1 and sounding >= 1, "one key down")
  check(i60 ~= nil and v60.sounding and v60.level > 0 and not v60.sustained, "its voice")

  -- released: no key down; then a new note takes the quietest voice whose
  -- key is up (not the one still releasing, unless it is as quiet)
  N.md_tg_keyup(1, 60)
  wait_ms(5)
  sounding, down = synth.voice_count(1)
  check(down == 0, "released")
  local before = voices()
  local least = math.huge
  for i = 1, n do least = math.min(least, before[i].level) end
  N.md_tg_keydown(1, 62, 100)
  wait_ms(20)
  local i62 = voice_of(62)
  check(i62 ~= nil and before[i62].level <= least + 1, "a new note takes the quietest voice")
  N.md_tg_keyup(1, 62)

  -- sustain: released keys stay sustained
  N.md_tg_control(1, targets.Control.sustain, 1)
  N.md_tg_keydown(1, 64, 100)
  wait_ms(10)
  local i64 = voice_of(64)
  N.md_tg_keyup(1, 64)
  wait_ms(10)
  local v64 = synth.voice_info(1, i64 or 1)
  check(i64 ~= nil and v64.sustained and not v64.down and v64.note == 64, "sustained")
  N.md_tg_control(1, targets.Control.sustain, 0)

  -- every key down: one more note takes the oldest note's voice
  N.md_tg_control(1, targets.Control.panic, 0)
  wait_ms(20)
  for k = 0, n - 1 do
    N.md_tg_keydown(1, 40 + k, 100)
    wait_ms(1)
  end
  wait_ms(10)
  sounding, down = synth.voice_count(1)
  check(down == n, "every key down")
  local oldest = voice_of(40)
  N.md_tg_keydown(1, 100, 100)
  wait_ms(10)
  check(voice_of(40) == nil and voice_of(41) ~= nil, "the oldest note is stolen")
  check(voice_of(100) == oldest, "on the oldest note's voice")

  N.md_tg_control(1, targets.Control.panic, 0)
  wait_ms(20)
  sounding, down = synth.voice_count(1)
  check(down == 0, "panic: no key down")

  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
