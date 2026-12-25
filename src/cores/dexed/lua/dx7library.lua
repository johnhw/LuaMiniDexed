-- dx7library.lua (the core dexed): what library.lua asks of the DX7's files, SD:/sysex/library/*.syx: which
-- voices are in one, and one of them. A file may have any number of banks and single voices,
-- with other SysEx between them (voices.dumps).
--
-- The same sound: the bytes of a voice as the synth reads them (without the spare bits, which some
-- banks have junk in), but for its name.

local ffi = require "ffi"
local bit = require "bit"
local config = require "config"
local dx7 = require "dx7store"
local voices = require "voices"

local bxor, rol, lshift, rshift, tobit = bit.bxor, bit.rol, bit.lshift, bit.rshift, bit.tobit

local M = { dir = "SD:/sysex/library", suffix = ".syx", name_size = voices.NameSize }

-- Whether a name is of a place with no voice in it
local function is_blank(name)
  return name:upper():find("^%s*EMPTY%s*$") ~= nil or name:find("^[%s%-~_%.]*$") ~= nil
end

local PackedSize, NameSize = voices.PackedSize, voices.NameSize
local Sound = PackedSize - NameSize             -- a packed voice's bytes that are its sound
local Words = math.ceil(Sound / 4)

-- The bits of a packed voice that mean something, as words
local mask = ffi.new("uint32_t[?]", Words)
do
  local b = ffi.cast("uint8_t *", mask)
  for i = 0, Sound - 1 do b[i] = 127 end
  for op = 0, 5 do
    local at = op * 17
    b[at + 11], b[at + 13], b[at + 15] = 15, 31, 63
  end
  b[110], b[111] = 31, 15
end

-- Two numbers of the sound of the packed voice at data (a uint8_t pointer)
local word = ffi.new("uint32_t[?]", Words)
local function sound_of(data)
  word[Words - 1] = 0
  ffi.copy(word, data, Sound)
  local a, b = 0, 0x5BD1
  for i = 0, Words - 1 do
    local x = bit.band(word[i], mask[i])
    a = tobit(bxor(a, x))
    a = tobit(a + lshift(a, 10))
    a = bxor(a, rshift(a, 6))
    b = tobit(tobit(rol(bxor(b, x), 13)) * 5 + 0x64654E6B)
  end
  return a, b
end

local init_a, init_b = sound_of(ffi.cast("const uint8_t *", voices.pack(ffi.cast("const uint8_t *", voices.InitVoice))))

local function headerless() return config.current ~= nil and config.current.midi.headerless_sysex_voices end

local unpacked = ffi.new("uint8_t[?]", voices.VoiceSize)
-- A single voice's dump at (from 0) in data, into unpacked
local function single(data, at)
  ffi.copy(unpacked, ffi.cast("const uint8_t *", data) + at, voices.OpsOn)
  unpacked[voices.OpsOn] = voices.AllOps
  for i = 0, voices.OpsOn - 1 do
    if unpacked[i] > voices.Max[i] then unpacked[i] = voices.Max[i] end
  end
  return unpacked
end

function M.read(data, add)
  local bytes = ffi.cast("const uint8_t *", data)
  local function one(at, text)
    local name = text:sub(-NameSize):gsub("[%z\1-\31\127-\255]", " ")
    local a, b = sound_of(at)
    add(name, is_blank(name) or a == init_a and b == init_b, a, b)
  end
  for _, d in ipairs(voices.dumps(data, headerless())) do
    if d.packed then
      for v = 0, voices.PerBank - 1 do
        local at = d.at + v * PackedSize
        one(bytes + at, data:sub(at + 1, at + PackedSize))
      end
    else
      local packed = voices.pack(single(data, d.at))
      one(ffi.cast("const uint8_t *", packed), packed)
    end
  end
end

-- (path: a bank's sidecar, beside it, has its operators' waves: voices.lua)
function M.voice(data, k, path)
  local n = 0
  for _, d in ipairs(voices.dumps(data, headerless())) do
    local count = d.packed and voices.PerBank or 1
    if k <= n + count then
      if not d.packed then return dx7.of_bytes(single(data, d.at)) end
      local v = voices.unpack(data, d.at + (k - n - 1) * PackedSize)
      local ops = n == 0 and path and voices.read_sidecar(path)[k] or nil
      if not ops then return dx7.of_bytes(v) end
      local patch = require "patch"
      local _, in_voice = patch.unknown_fields({ ops = ops })
      return dx7.of_bytes(v, (patch.ops_to_ext(ops))), in_voice and { voice = in_voice }
    end
    n = n + count
  end
  return nil
end

return M
