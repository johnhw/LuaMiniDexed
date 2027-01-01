-- dx7swap.lua (the core dexed): voices and banks to a real DX7 and from one, from a TG's menu (DX7 Exchange). Loaded as it is first used.
--
--   swap.lacks(tg)          what of the TG's voice a DX7 has not, a list of words ("waves", "filter"): empty, it will sound as here
--   swap.send_voice(tg)     to the port midi.voice_dump_device, on the channel midi.dx7_channel: true, or nil and why
--   swap.send_bank(tg)      the 32 of the bank that the TG has, as they are stored
--   swap.get(tg, kind, told)    "voice" or "bank": asks the DX7 for it, and takes the next that comes, from any input and on any
--                           channel, for M.WaitMs. told("wait"): none came in M.AskMs (a bank: M.AskBankMs), so somebody is to send it by hand; told(true,
--                           what came); told(nil, why)
--   swap.waits([tg])        what is waited for ("voice", "bank"; for that TG), or nil
--   swap.stop()             waits no more
--   swap.take(data, n)      (dx7sysex.lua) a dump that came: whether it was the one waited for
--
-- Yamaha's papers have a dump request for the TX7. Of the first DX7 they do not say that it answers one, so we do not count on an answer.
-- An operator that is off goes with an output level of 0, which sounds the same; the TX81Z's frequencies as the DX7's nearest.
-- Untried with a real DX7.

local ffi = require "ffi"
local bit = require "bit"
local config = require "config"
local midi = require "midi"
local patch = require "patch"
local sched = require("sched").own
local synth = require "synth"
local voices = require "voices"

local M = {}

M.AskMs = 1500
M.AskBankMs = 3000             -- (its 4104 bytes are 1.3 s on a MIDI cable)
M.WaitMs = 60000

local LevelByte = 16            -- an operator's output level, of its 21 bytes (OP6's come first)
local AlgorithmByte = 134

local function where() return config.get "midi.voice_dump_device", config.get "midi.dx7_channel" end

function M.lacks(tg)
  local out, seen = {}, {}
  local function add(word, lost)
    if lost and not seen[word] then out[#out + 1] = word end
    seen[word] = seen[word] or lost
  end
  local ext = ffi.new("uint8_t[?]", 6 * voices.ExtSize)
  local _, any = synth.voice_ext(tg, ext)
  local v = any and patch.to_table(synth.voice_bytes(tg), ext) or { ops = {} }
  for _, o in ipairs(v.ops) do
    add("waves", o.wave or o.eg_shift)
    add("TX81Z", o.tx81z)
    add("key curves", o.key_curve)
  end
  add("pitch extras", v.random_pitch or v.pitch_eg_range or v.pitch_eg_velocity)
  add("algorithm", synth.voice_number(tg, "voice.algorithm") > 32)
  add("filter", synth.get(tg, "cutoff") < 99 or synth.get(tg, "filter.mode") ~= "classic")
  add("overdrive", synth.get(tg, "overdrive") > 0)
  return out
end

local function sent(data, n)
  local port = where()
  local ok, why = midi.send(port, data, n)
  if ok then return true end
  return nil, why == "no device" and "No " .. require("inputnames").label(port) or why
end

function M.send_voice(tg)
  local _, channel = where()
  local out = ffi.new("uint8_t[?]", voices.VoiceDumpSize)
  synth.voice_dump(tg, out)
  out[2] = channel - 1
  local on = synth.get(tg, "ops_on")
  for op = 1, 6 do
    if bit.band(on, bit.lshift(1, 6 - op)) == 0 then out[6 + (6 - op) * 21 + LevelByte] = 0 end
  end
  local algorithm = out[6 + AlgorithmByte]
  if algorithm > 31 then
    out[6 + AlgorithmByte] = require("algorithms").fallback(algorithm + 1) - 1
  end
  out[6 + voices.OpsOn] = voices.checksum(out, 6, voices.OpsOn)
  return sent(out, voices.VoiceDumpSize)
end

-- Whether a voice of the TG's bank has what a DX7 has not (its operators' extension)
function M.bank_lacks(tg) return select(2, synth.bank_dump(tg)) ~= nil end

function M.send_bank(tg)
  local _, channel = where()
  local dump = synth.bank_dump(tg)
  if not dump then return nil, "no bank" end
  return sent(dump:sub(1, 2) .. string.char(channel - 1) .. dump:sub(4))
end

-- SHARED: what is waited for, over many passes; guard: one context: the main loop
local waiting                   -- { tg, kind, told, task }

function M.stop()
  if waiting then waiting.task:cancel() end
  waiting = nil
end

function M.waits(tg) return waiting and (tg == nil or tg == waiting.tg) and waiting.kind or nil end

function M.get(tg, kind, told)
  M.stop()
  local port, channel = where()
  local mine = { tg = tg, kind = kind, told = told }
  waiting = mine
  mine.task = sched.after(kind == "bank" and M.AskBankMs or M.AskMs, function()
    mine.task = sched.after(M.WaitMs, function()
      waiting = nil
      told(nil, "none came")
    end)
    told("wait")
  end)
  -- (no such port to ask by: what comes by another is taken all the same)
  midi.send(port, string.char(0xF0, 0x43, 0x20 + channel - 1, kind == "bank" and 0x09 or 0x00, 0xF7))
end

function M.take(data, n)
  if not waiting then return false end
  local kind, why = synth.sysex_kind(waiting.tg, data, n)
  if kind ~= waiting.kind then
    -- (cut or changed on its way: said, and waited for still)
    if not kind and (n == voices.VoiceDumpSize or n == voices.FileSize) then waiting.told("wait", why) end
    return false
  end
  local mine = waiting
  M.stop()
  if kind == "voice" then
    require("menu").sound_step(mine.tg, function() synth.sysex_voice_load(mine.tg, data) end)
    mine.told(true, synth.voice_name(mine.tg))
  else
    local bank, err = synth.sysex_bank_add(data)
    if bank then mine.told(true, "Bank " .. bank) else mine.told(nil, tostring(err)) end
  end
  return true
end

return M
