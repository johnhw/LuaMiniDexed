-- ownvoices.lua: the user's own voices of a synth core whose banks are in its description: Store and Keep
-- (synthcore.lua). Such a synth has one bank more, Favourites, always of the same number, and it is the file
-- SD:/voices/NAME.lua (pad.lua): { [1] = { name = "Mine", filter = { cutoff = 80 } }, ... }, each voice as a
-- performance has it and as the description's banks do. The DX7's are its .syx files (cores/dexed/lua/voices.lua).
--
--   ownvoices.open(core)           the bank as the card has it: { name =, voices = { [n] = voice } }; empty if there is none
--   ownvoices.store(core, bank, n, voice)   voice n of it is this one, on the card too; or nil and why
--   ownvoices.keep(core, bank, voice)       in its first free place: the number, and true if it was there already;
--                                  or nil and why
--   ownvoices.Dir, ownvoices.Name  the folder, and what the bank is called
--
-- One with a mistake in it is not lost: ownfile.lua.

local corespec = require "corespec"
local datafile = require "datafile"
local lfs = require "lfs"
local ownfile = require "ownfile"
local util = require "util"
local fault = require "fault"

local M = {}

M.Dir = "SD:/voices"
M.Name = "Favourites"

local function path_of(core) return ("%s/%s.lua"):format(M.Dir, core) end

local function read(core, bank)
  local path, voices = path_of(core), {}
  local list, why = ownfile.load(path, function() read(core, bank) end)
  if why then fault.warn(path, why) end
  for n, voice in pairs(list or {}) do
    if type(voice) == "table" and type(n) == "number" and n >= 1 and n <= corespec.MostVoices and n == math.floor(n) then
      voices[n] = voice
    else
      ownfile.keep(path)
      fault.warn(path, ("[%s]: not a voice (1 to %d)"):format(tostring(n), corespec.MostVoices))
    end
  end
  bank.voices = voices
  return bank
end

function M.open(core) return read(core, { name = M.Name }) end

function M.store(core, bank, n, voice)
  if type(n) ~= "number" or n < 1 or n > corespec.MostVoices or n ~= math.floor(n) then return nil, "no such voice" end
  local voices = {}
  for k, v in pairs(bank.voices) do voices[k] = v end
  voices[n] = voice
  lfs.mkdirs(M.Dir)
  local ok, why = ownfile.write(path_of(core), ("-- Your own voices of the synth %s (ownvoices.lua)\nreturn %s\n"):format(core, datafile.serialize(voices)))
  if not ok then return nil, why end
  bank.voices = voices
  return true
end

function M.keep(core, bank, voice)
  local free
  for n = 1, corespec.MostVoices do
    local there = bank.voices[n]
    if there and util.same(there, voice) then return n, true end
    if not there then free = free or n end
  end
  if not free then return nil, ("%s is full (%d voices)"):format(bank.name, corespec.MostVoices) end
  local ok, why = M.store(core, bank, free, voice)
  if not ok then return nil, why end
  return free
end

return M
