-- Test of lua/voices.lua. Run with the console command "test voices".
--
-- For each voice directory (generated test banks, the real SD:/sysex and a
-- missing one), with and without headerless banks, it loads all the banks
-- (voices.load_all: as the boot did before they were read when used) and
-- dumps the bank names, next bank up and down, voice names and a hash of
-- every unpacked voice. The hash of the dumps is compared with the one
-- frozen from CSysExFileLoader (phase C).

local native = require "native"
local voices = require "voices"
local hash = require "tests.hash"

local M = {}

-- Banks count from 1: 0 and MaxBank + 1 are outside
local Probes = { [0] = true, [1] = true, [2] = true, [3] = true, [101] = true, [voices.MaxBank] = true }

local function voice_hash(v)
  return hash.bytes(v, voices.VoiceSize)
end

local function dump(banks)
  local out = { ("highest=%d\n"):format(banks.highest) }
  local indices = {}
  for i in pairs(banks.file) do indices[#indices + 1] = i end
  for i in pairs(Probes) do
    if not banks.data[i] then indices[#indices + 1] = i end
  end
  table.sort(indices)
  for _, b in ipairs(indices) do
    out[#out + 1] = ("bank %d valid=%d up=%d down=%d %s\n"):format(b,
      voices.is_valid(banks, b) and 1 or 0, voices.next_up(banks, b),
      voices.next_down(banks, b), voices.bank_name(banks, b))
    for v = 1, voices.PerBank do
      out[#out + 1] = ("voice %d %d %s %s\n"):format(b, v,
        voice_hash(voices.get_voice(banks, b, v)), voices.voice_name(banks, b, v))
    end
  end
  out[#out + 1] = ("outside %s\n"):format(voice_hash(voices.get_voice(banks, voices.MaxBank + 1, 1)))
  return table.concat(out)
end

function M.run(log)
  local h = hash.new()
  for _, dir in ipairs { "SD:/test/sysex", "SD:/sysex", "SD:/test/nosuch" } do
    for _, headerless in ipairs { false, true } do
      local t0 = tonumber(native.md_clock_us())
      local banks = voices.load_all(voices.load(dir .. "/voice", headerless))
      local t1 = tonumber(native.md_clock_us())
      local text = dump(banks)
      h:add(text)
      local _, lines = text:gsub("\n", "")
      log(("%s headerless=%s: %d banks, %d lines, load %.0f ms"):format(
        dir, tostring(headerless), banks.count, lines, (t1 - t0) / 1000))
    end
  end
  log("hash " .. h:hex())
  return true
end

return M
