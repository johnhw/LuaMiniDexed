-- The operator waves by ear (tests/hw/wavedemo.sh puts it on the card as
-- SD:/lua/startup.lua): TG 1 plays one plain note over and over, a few
-- times on each wave, then the next, round and round. The voice is a
-- single carrier (INIT VOICE's OP1, no modulator, no LFO) with every
-- effect off and no sends, so what you hear is the wave itself. The
-- voice's name is the wave's, so the display shows which is playing, and
-- the log (serial, telnet, syslog) has a line for each.
--
-- WAVEDEMO_SET = "noise" (wavedemo.sh noise) plays only the noise wave,
-- alone (amount 99), its width from 0 to 99 in steps of 9 (each step
-- doubles the band), then back down. WAVEDEMO_NOTE (wavedemo.sh's NOTE):
-- the MIDI note played (default 57, A3; 84 is C6, about 1 kHz).

local sched, synth, patch, fx = require "sched", require "synth", require "patch", require "fx"
local N = require "native"

local Start = 8000              -- ms after boot
local Note = rawget(_G, "WAVEDEMO_NOTE") or 57  -- A3, 220 Hz (wavedemo.sh's NOTE)
local Velocity = 100
local Hold, Gap = 2000, 1000    -- ms: the note held, then silence
local Repeats = 2               -- notes on each wave

-- { name shown, the operator's wave fields }
local Waves = {
  { "W1 sine", { wave = "W1" } },
  { "W2", { wave = "W2" } }, { "W3", { wave = "W3" } }, { "W4", { wave = "W4" } },
  { "W5", { wave = "W5" } }, { "W6", { wave = "W6" } }, { "W7", { wave = "W7" } },
  { "W8", { wave = "W8" } },
  { "even 40", { wave = "even", amount = 40 } }, { "even 99", { wave = "even", amount = 99 } },
  { "odd 40", { wave = "odd", amount = 40 } }, { "odd 99", { wave = "odd", amount = 99 } },
  { "rich 40", { wave = "rich", amount = 40 } }, { "rich 99", { wave = "rich", amount = 99 } },
  { "noise 50 w0", { wave = "noise", amount = 50, width = 0 } },
  { "noise w0", { wave = "noise", amount = 99, width = 0 } },
  { "noise w30", { wave = "noise", amount = 99, width = 30 } },
  { "noise w60", { wave = "noise", amount = 99, width = 60 } },
  { "noise w99", { wave = "noise", amount = 99, width = 99 } },
  { "all", { wave = "all" } }, { "odds", { wave = "odds" } }, { "evens", { wave = "evens" } },
  { "res", { wave = "res" } },
  { "res c8", { wave = "res", centre = 8 } },
}

if rawget(_G, "WAVEDEMO_SET") == "noise" then
  Waves = {}
  local widths = {}
  for w = 0, 99, 9 do widths[#widths + 1] = w end       -- 0, 9, ... 99
  for i = #widths - 1, 2, -1 do widths[#widths + 1] = widths[i] end
  for _, w in ipairs(widths) do
    Waves[#Waves + 1] = { ("noise w%d"):format(w), { wave = "noise", amount = 99, width = w } }
  end
end

-- A plain voice: OP1 alone, on the wave; a quick but click-free attack,
-- full sustain, a short release
local function voice(name, fields)
  local op = { level = 99, rates = { 80, 99, 99, 60 }, levels = { 99, 99, 99, 0 } }
  for k, v in pairs(fields) do op[k] = v end
  return patch.from_table { name = name:upper(), algorithm = 1, feedback = 0,
    pitch_mod_sens = 0, lfo = { pitch_depth = 0, amp_depth = 0 }, ops = { op } }
end

local function quiet()
  require("demo").stop()
  for _, e in ipairs { "reverb", "delay", "chorus", "eq" } do fx.set(e, "enabled", false) end
  for k, v in pairs { reverb_send = 0, delay_send = 0, delay_ms = 0, ["compressor.enabled"] = false,
          cutoff = 99, resonance = 0, pan = 64, detune = 0, mono = false } do
    synth.set(1, k, v)
  end
end

local function play(i, n)
  local w = Waves[i]
  if n == 1 then
    local v, ext = voice(w[1], w[2])
    if not v then
      print(("wavedemo: %s: %s"):format(w[1], tostring(ext)))
      return play(i % #Waves + 1, 1)
    end
    synth.voice_load(1, v, ext)
    print(("wavedemo: %d/%d %s"):format(i, #Waves, w[1]))
  end
  N.md_tg_keydown(1, Note, Velocity)
  sched.after(Hold, function()
    N.md_tg_keyup(1, Note)
    sched.after(Gap, function()
      if n < Repeats then play(i, n + 1) else play(i % #Waves + 1, 1) end
    end)
  end)
end

sched.after(Start, function()
  quiet()
  play(1, 1)
end)
