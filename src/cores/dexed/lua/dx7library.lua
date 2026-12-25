-- dx7library.lua (the core dexed): what library.lua asks of the DX7's files, SD:/sysex/library/*.syx: which
-- voices are in one, and one of them. A file may have any number of banks and single voices,
-- with other SysEx between them (voices.dumps).
--
-- The same sound: the bytes of a voice as the synth reads them (without the spare bits, which some
-- banks have junk in), but for its name; and what its bank's sidecar has of it (voices.lua: the
-- first 32 voices of the file), as text: read's and voice's side.

local ffi = require "ffi"
local bit = require "bit"
local config = require "config"
local dx7 = require "dx7store"
local voices = require "voices"

local bxor, rol, lshift, rshift, tobit = bit.bxor, bit.rol, bit.lshift, bit.rshift, bit.tobit

local M = { dir = "SD:/sysex/library", suffix = ".syx", beside = voices.SidecarSuffix, name_size = voices.NameSize }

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
local function mix(a, b, x)
  a = tobit(bxor(a, x))
  a = tobit(a + lshift(a, 10))
  return bxor(a, rshift(a, 6)), tobit(tobit(rol(bxor(b, x), 13)) * 5 + 0x64654E6B)
end
local word = ffi.new("uint32_t[?]", Words)
local function sound_of(data)
  word[Words - 1] = 0
  ffi.copy(word, data, Sound)
  local a, b = 0, 0x5BD1
  for i = 0, Words - 1 do a, b = mix(a, b, bit.band(word[i], mask[i])) end
  return a, b
end

-- The same with what the sidecar has of it
local unknown = 0                       -- (waves no script has defined: each a sound of its own)
local function with_side(a, b, ops, own)
  if own then
    local on, algorithm = own.ops_on, own.algorithm
    if type(on) == "number" and on ~= voices.AllOps then a, b = mix(a, b, 0x100 + on) end
    if type(algorithm) == "number" then a, b = mix(a, b, 0x200 + algorithm) end
  end
  if ops then
    local patch = require "patch"
    local ext, size = patch.ops_to_ext(ops), 6 * voices.ExtSize
    for i = 0, size - 1 do
      if ext[i] ~= 0 then a, b = mix(a, b, 0x10000 * (i + 1) + ext[i]) end
    end
    if select(2, patch.unknown_fields({ ops = ops })) then
      unknown = unknown + 1
      a, b = mix(a, b, 0x1000000 + unknown)
    end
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

function M.read(data, add, side)
  local bytes = ffi.cast("const uint8_t *", data)
  local ops, own = {}, {}
  if side then ops, own = voices.read_sidecar(side, "library") end
  local function one(at, text, n)
    local name = text:sub(-NameSize):gsub("[%z\1-\31\127-\255]", " ")
    local a, b = sound_of(at)
    if ops[n] or own[n] then a, b = with_side(a, b, ops[n], own[n]) end
    add(name, is_blank(name) or a == init_a and b == init_b, a, b)
  end
  for k, d in ipairs(voices.dumps(data, headerless())) do
    if d.packed then
      for v = 0, voices.PerBank - 1 do
        local at = d.at + v * PackedSize
        one(bytes + at, data:sub(at + 1, at + PackedSize), k == 1 and v + 1)
      end
    else
      local packed = voices.pack(single(data, d.at))
      one(ffi.cast("const uint8_t *", packed), packed)
    end
  end
end

function M.voice(data, k, side)
  local n = 0
  for _, d in ipairs(voices.dumps(data, headerless())) do
    local count = d.packed and voices.PerBank or 1
    if k <= n + count then
      if not d.packed then return dx7.of_bytes(single(data, d.at)) end
      local v = voices.unpack(data, d.at + (k - n - 1) * PackedSize)
      if n > 0 or not side then return dx7.of_bytes(v) end
      local all, own = voices.read_sidecar(side, "library")
      local ops, patch = all[k], require "patch"
      v = dx7.of_bytes(voices.put_own(v, own[k]), ops and patch.ops_to_ext(ops) or nil)
      voices.put_own(v.bytes, own[k])   -- (of_bytes: every operator on)
      if not ops then return v end
      local _, in_voice = patch.unknown_fields({ ops = ops })
      return v, in_voice and { voice = in_voice }
    end
    n = n + count
  end
  return nil
end

return M
