-- dx7eg-compare.lua: a score for dx7eg-compare.sh. Each case is a voice of one operator (a sine) that TG 1 plays, hard
-- left, by its own EG, and TG 2, hard right, with examples/scripts/dx7eg.lua, which opens the EG and moves the gain.

local scripts = require "scripts"
local synth = require "synth"
local voices = require "voices"
local ffi = require "ffi"

-- name, rates, levels, and what is not as usual: note, velocity, output level, rate scaling, velocity sensitivity,
-- the seconds held and in all
local Cases = {
  { "epiano 96 25 25 67/99 75 0 0", { 96, 25, 25, 67 }, { 99, 75, 0, 0 } },
  { "brass 72 76 99 71/99 88 96 0", { 72, 76, 99, 71 }, { 99, 88, 96, 0 } },
  { "pad 45 30 20 40/99 80 70 0", { 45, 30, 20, 40 }, { 99, 80, 70, 0 }, hold = 3, total = 7 },
  { "slow attack 30 50 50 50/99 90 90 0", { 30, 50, 50, 50 }, { 99, 90, 90, 0 }, hold = 0.4 },
  { "perc 99 40 30 60/99 0 0 0", { 99, 40, 30, 60 }, { 99, 0, 0, 0 } },
  { "L1 0 static 50 50 50 50/0 99 99 0", { 50, 50, 50, 50 }, { 0, 99, 99, 0 } },
  { "rate scaling 7, note 96", { 60, 40, 30, 50 }, { 99, 70, 50, 0 }, rate_scaling = 7, note = 96 },
  { "velocity 30, sensitivity 7", { 60, 40, 30, 50 }, { 99, 70, 50, 0 }, sensitivity = 7, velocity = 30 },
  { "output level 60", { 60, 40, 30, 50 }, { 99, 70, 50, 0 }, output_level = 60 },
  { "release level 4 = 50", { 60, 40, 30, 50 }, { 99, 70, 20, 50 } },
}

-- INIT VOICE with OP1 alone, and its EG
local function voice(case)
  local v = ffi.new("uint8_t[?]", voices.VoiceSize)
  for op = 1, 6 do
    local at = (6 - op) * voices.OpSize
    for i = 0, 7 do v[at + i] = i < 7 and 99 or 0 end
    v[at + 8], v[at + 18], v[at + 20] = 39, 1, 7
  end
  local at = 5 * voices.OpSize
  for i = 0, 3 do v[at + i], v[at + 4 + i] = case[2][i + 1], case[3][i + 1] end
  v[at + 13], v[at + 15], v[at + 16] = case.rate_scaling or 0, case.sensitivity or 0, case.output_level or 99
  for i = 126, 129 do v[i], v[i + 4] = 99, 50 end
  v[134], v[137], v[142], v[144] = 31, 35, 0, 24
  return v
end

return function(render)
  local script = scripts.loaded.dx7eg.exports           -- (the performance loads it)
  for _, case in ipairs(Cases) do
    script.set(2, 1, false)
    for tg = 1, 2 do synth.voice_load(tg, voice(case)) end
    script.set(2, 1, true)
    render.wait(0.2)
    local hold, total = case.hold or 1.5, case.total or 4
    render.say("case %.6f %.3f %s", render.time(), total, case[1])
    for tg = 1, 2 do render.input("render", 0x8F + tg, case.note or 69, case.velocity or 100) end
    render.wait(hold)
    for tg = 1, 2 do render.input("render", 0x7F + tg, case.note or 69, 0) end
    render.wait(total - hold)
    for tg = 1, 2 do synth.silence(tg) end
  end
end
