-- dx7store.lua (the core dexed): a voice as the DX7 has it, in place of synthcore.lua's own
-- table of values: { bytes = voices.VoiceSize bytes (the last: the operators on), ext = 6 *
-- voices.ExtSize, the operators' extension, OP1 first }. Each byte is within the engine's
-- range (voices.Max, md_op_ext_max), so what is here is what the engine plays.
--
--   store.new(params) -> the functions synthcore.lua asks for (cores/api.md, store), with
--   raw(v, path), set_raw(v, path, byte)   a parameter as the voice keeps it (synth.voice_get)
--   of_bytes(bytes, ext, as_is)  a voice of these (copied); ext nil: a DX7's own. as_is: with
--                                the DX7's frequencies it has, though on the TX81Z's
--   clamp(v)                     bytes put in it by hand, held to their ranges; the name's that
--                                cannot be shown, and all from a NUL on, spaces
--   nearest(v, op)               the DX7's frequency nearest the TX81Z's, if it is on that
--   send_ext(tg, v, op), send_nearest(tg, v, op)   an operator's extension to the engine, and
--                                that frequency
--
-- On the TX81Z's frequencies the voice's own mode, coarse and fine are the DX7's nearest
-- (tx81z.dx7_of), so that it plays near its pitch without its extension (a .syx, a dump).

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local trace = require "trace"
local voices = require "voices"
local waves = require "waves"
-- Tx81z is required where used: the boot does not load it.

local band, bor, bxor, lshift, rshift = bit.band, bit.bor, bit.bxor, bit.lshift, bit.rshift
local VoiceSize, OpSize, ExtSize = voices.VoiceSize, voices.OpSize, voices.ExtSize
local OpsOn, OpEnable = voices.OpsOn, voices.OpEnable
local NameOffset, NameSize = voices.NameOffset, voices.NameSize
local AllExt = 6 * ExtSize

local M = {}

local bytes_type, ext_type = ffi.typeof("uint8_t[?]"), ffi.typeof("uint8_t[?]")
local ext_max = {}
for i = 0, ExtSize - 1 do ext_max[i] = native.md_op_ext_max(i) end

function M.of_bytes(bytes, ext, as_is)
  local v = { bytes = bytes_type(VoiceSize), ext = ext_type(AllExt) }
  ffi.copy(v.bytes, bytes, VoiceSize)
  v.bytes[OpsOn] = voices.AllOps
  if ext then ffi.copy(v.ext, ext, AllExt) end
  M.clamp(v)
  for op = 1, as_is and 0 or 6 do M.nearest(v, op) end
  return v
end

function M.copy(v)
  local new = { bytes = bytes_type(VoiceSize), ext = ext_type(AllExt) }
  ffi.copy(new.bytes, v.bytes, VoiceSize)
  ffi.copy(new.ext, v.ext, AllExt)
  return new
end

function M.nearest(v, op)
  local ext = v.ext + (op - 1) * ExtSize
  if ext[voices.ExtFreqSystem] == 0 then return end
  local mode, coarse, fine = require("tx81z").dx7_of(ext)
  local b = v.bytes + (6 - op) * OpSize
  b[voices.OpField.mode[2]], b[voices.OpField.coarse[2]], b[voices.OpField.fine[2]] = mode, coarse, fine
end

function M.clamp(v)
  for i = 0, OpsOn - 1 do if v.bytes[i] > voices.Max[i] then v.bytes[i] = voices.Max[i] end end
  v.bytes[OpsOn] = band(v.bytes[OpsOn], voices.AllOps)
  local ended = false
  for i = NameOffset, NameOffset + NameSize - 1 do
    local c = v.bytes[i]
    ended = ended or c == 0
    if ended or c < 32 or c > 126 then v.bytes[i] = 32 end
  end
  for i = 0, AllExt - 1 do
    local max = ext_max[i % ExtSize]
    if v.ext[i] > max then v.ext[i] = max end
  end
end

---------------------------------------------------------------------------
-- The engine

function M.send_ext(tg, v, op)
  local ext = v.ext + (op - 1) * ExtSize
  native.md_tg_op_ext_set(tg, op, ext)
  waves.assign(tg, op, ext)             -- (a table wave's table)
end

-- (mode, coarse and fine, one after another), if they are the TX81Z's nearest
local Frequency = voices.OpField.mode[2]
function M.send_nearest(tg, v, op)
  if v.ext[(op - 1) * ExtSize + voices.ExtFreqSystem] == 0 then return end
  local at = (6 - op) * OpSize + Frequency
  native.md_tg_voice_write(tg, at, v.bytes + at, 3)
end

local function has_ext(v)
  for i = 0, AllExt - 1 do if v.ext[i] ~= 0 then return true end end
  return false
end
M.has_ext = has_ext

-- A whole voice: its notes end
function M.send(tg, v)
  native.md_tg_voice_load(tg, v.bytes)          -- (every operator on, no extension)
  if has_ext(v) then for op = 1, 6 do M.send_ext(tg, v, op) end end
  if v.bytes[OpsOn] ~= voices.AllOps then native.md_tg_op_mask(tg, v.bytes[OpsOn]) end
  waves.freed()
end

-- What differs in v from now, the voice the engine has: the notes playing go on. Whether
-- anything did. (The extension first: a voice's own mode, coarse and fine are its to say)
function M.update(tg, now, v)
  local moved = false
  for op = 1, 6 do
    local base = (op - 1) * ExtSize
    for i = base, base + ExtSize - 1 do
      if v.ext[i] ~= now.ext[i] then
        M.send_ext(tg, v, op)
        moved = true
        break
      end
    end
  end
  local i = 0
  while i < OpsOn do                    -- (the runs of bytes that differ)
    local j = i
    while j < OpsOn and v.bytes[j] ~= now.bytes[j] do j = j + 1 end
    if j > i then
      native.md_tg_voice_write(tg, i, v.bytes + i, j - i)
      moved = true
    end
    i = j + 1
  end
  if v.bytes[OpsOn] ~= now.bytes[OpsOn] then
    native.md_tg_op_mask(tg, v.bytes[OpsOn])
    moved = true
  end
  return moved
end

---------------------------------------------------------------------------
-- The name

function M.name(v) return ffi.string(v.bytes + NameOffset, NameSize) end

-- (with spaces after it, as the DX7's are: with NULs a save took the voice for one it cannot
-- write as a table)
function M.rename(tg, v, name)
  ffi.fill(v.bytes + NameOffset, NameSize, 32)
  ffi.copy(v.bytes + NameOffset, name, math.min(#name, NameSize))
  M.clamp(v)
  native.md_tg_voice_write(tg, NameOffset, v.bytes + NameOffset, NameSize)
end

---------------------------------------------------------------------------
-- A parameter, by its path

-- params: { [path] = corespec's: row, n (the operator), ... }
function M.new(params)
  local at = {}                 -- [path] = { op (0: the voice's), field, row, byte = its place }
  for path, p in pairs(params) do
    local op = p.n or 0
    local f = op > 0 and voices.OpField[p.row[1]] or op == 0 and voices.VoiceField[path] or nil
    assert(f, "dexed.lua: " .. path .. ": voices.lua has no such field")
    local e = { op = op, field = f, row = p.row, offset = f[2] }
    if f.ext then e.ext, e.byte = true, (op == 0 and 0 or op - 1) * ExtSize + f[2]   -- (the voice's own: OP1's)
    elseif f[2] == OpEnable and op > 0 then e.bit = lshift(1, 6 - op)
    else e.byte = op == 0 and f[2] or (6 - op) * OpSize + f[2] end
    at[path] = e
  end

  function M.raw(v, path)
    local e = at[path]
    if e.bit then return band(v.bytes[OpsOn], e.bit) ~= 0 and 1 or 0 end
    return (e.ext and v.ext or v.bytes)[e.byte]
  end

  function M.set_raw(v, path, x)
    local e = at[path]
    if e.bit then
      v.bytes[OpsOn] = x ~= 0 and bor(v.bytes[OpsOn], e.bit) or band(v.bytes[OpsOn], bxor(e.bit, 255))
      return
    end
    if not e.ext then
      v.bytes[e.byte] = x
      return
    end
    local was = v.ext[e.byte]
    v.ext[e.byte] = x
    if e.offset == voices.ExtWave and e.op > 0 and x ~= was then
      -- (a new wave: its parameters' defaults, as the old one's may be past their ranges)
      local w = waves.find(x)
      for _, p in ipairs(w and w.params or {}) do v.ext[e.byte + voices.ExtParam[p.slot]] = p.default end
    end
    if e.op > 0 then M.nearest(v, e.op) end
  end

  -- As the description has it: a number the byte from the range's least on, a choice its
  -- place in the list, a wave its name (its number, if no wave has it)
  function M.get(v, path)
    local row, x = at[path].row, M.raw(v, path)
    if row[2] == "bool" then return x ~= 0 end
    if row[2] == "choice" then return row.choices[x + 1] end
    if row[2] == "string" then
      local w = waves.find(x)
      return w and w.name or tostring(x)
    end
    return x + row.min
  end
  function M.set(v, path, x)            -- false: not a value of it
    local row = at[path].row
    if row[2] == "bool" then x = x and 1 or 0
    elseif row[2] == "choice" then
      for i, c in ipairs(row.choices) do if c == x then x = i - 1 break end end
    elseif row[2] == "string" then
      local w = waves.find(x)
      x = w and w.id or tonumber(x)
      if not x or x < 0 or x > ext_max[voices.ExtWave] or x % 1 ~= 0 then return false end
    else x = x - row.min end
    M.set_raw(v, path, x)
    return true
  end

  -- One that was set, to the engine
  function M.send_one(tg, v, path)
    local e = at[path]
    if e.ext then
      local op = math.max(e.op, 1)
      trace.write("synth", "voice_set tg=%d op=%d ext=%d v=%d", tg, op, e.offset, M.raw(v, path))
      M.send_ext(tg, v, op)
      M.send_nearest(tg, v, op)
      return
    end
    trace.write("synth", "voice_set tg=%d op=%d offset=%d v=%d", tg, e.op,
      e.offset - (e.op == 0 and voices.Common or 0), M.raw(v, path))
    if e.bit then native.md_tg_op_mask(tg, v.bytes[OpsOn])
    else native.md_tg_voice_write(tg, e.byte, v.bytes + e.byte, 1) end
  end

  -- An operator ("op3") of another voice in this one: all of it but its switch
  function M.part(to, from, part)
    local op = tonumber(part:match("%d+$"))
    local b, e = (6 - op) * OpSize, (op - 1) * ExtSize
    ffi.copy(to.bytes + b, from.bytes + b, OpSize)
    ffi.copy(to.ext + e, from.ext + e, ExtSize)
  end

  return M
end

function M.fresh() return M.of_bytes(voices.InitVoice, nil) end

function M.random()
  local v = M.fresh()
  voices.random(v.bytes)
  return v
end

return M
