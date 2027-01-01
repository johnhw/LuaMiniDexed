-- patch.lua: DX7 voices as Lua tables, and back to the DX7's own formats.
--
--   patch.to_table(voice, ext)    a voice (156 bytes: uint8_t[156] or a
--                                 string, as the engine and voices.lua
--                                 have it) as a table (below), with its
--                                 operators' extension (ext: 6 *
--                                 voices.ExtSize bytes, OP1 first; nil:
--                                 none); a third argument: the operators on,
--                                 else the last byte's (0: it does not say, all)
--   patch.from_table(t)           the 156 bytes (uint8_t[156]) of a table,
--                                 and its extension (nil if none); what it
--                                 leaves out is INIT VOICE's. nil, err if a
--                                 value is not valid
--   patch.unknown_fields(t)       the names in a table that are not a
--                                 voice's, which from_table passes over:
--                                 { "algoritm", "ops[2].levl" }; and all it
--                                 passes over, for a save to keep (kept.lua:
--                                 those, and the waves no wave has)
--   patch.ops_from_ext(ext)       an extension as a performance's ops:
--                                 { [op] = { wave = "W5", ... } }, only
--                                 the operators that have one
--   patch.ops_to_ext(ops)         and back (nil, err if not valid)
--   patch.to_sysex(voice, ch)     a single voice dump (163 bytes, a string:
--                                 F0 43 0n 00 01 1B ... F7), ch 1-16
--   patch.from_sysex(data)        the 156 bytes of a single voice dump (a
--                                 string), or nil, err
--   patch.bank(data)              the 32 voices of a bank (a .syx file's
--                                 text: a 32-voice dump, or 4096 bare bytes)
--                                 as tables, or nil, err
--   patch.to_bank(list, ch)       a 32-voice dump (4104 bytes, a string) of
--                                 up to 32 tables or voices (INIT VOICE for
--                                 the rest)
--   patch.get(tg), patch.set(tg, t)   a TG's voice as a table; load one
--                                 (a table, or 156 bytes)
--   patch.text(voice, ext, indent, kept)  a voice (as to_table takes it; or 156
--                                 hex bytes, "5F 1D 14 ...") as the Lua
--                                 source of a voice table: only what
--                                 differs from INIT VOICE (the name
--                                 always), an operator a line, the lines
--                                 after the first at indent. nil if it
--                                 would not read back the same (what a
--                                 saved performance writes: hex then).
--                                 kept: what its file had that is not
--                                 understood (unknown_fields'), put back
--   patch.short(voice, ext, indent, kept)   the same as a table, which has that text as
--                                 its metatable's source (not to be changed: it is kept)
--
-- A voice as a table. Operators are ops[1] (OP1) to ops[6]; every field is
-- optional for from_table:
--
--   { name = "E.PIANO 1", algorithm = 5 (1-32), feedback = 6 (0-7),
--     osc_sync = true, transpose = 0 (semitones, -24 to 24: 0 is C3),
--     pitch_mod_sens = 3 (0-7),
--     lfo = { speed = 34, delay = 33, pitch_depth = 0, amp_depth = 0 (0-99),
--             sync = false, wave = "sine" (triangle, saw_down, saw_up,
--             square, sine, sample_hold) },
--     pitch_eg = { rates = { 99, 99, 99, 99 }, levels = { 50, 50, 50, 50 } },
--     ops = { { rates = { 96, 25, 25, 67 }, levels = { 99, 75, 0, 0 },
--               level = 99, mode = "ratio" (or "fixed"), coarse = 1 (0-31),
--               fine = 0 (0-99), detune = 0 (-7 to 7),
--               breakpoint = 39 (0-99: 39 is C3), left_depth = 0,
--               right_depth = 0 (0-99), left_curve = "-lin", right_curve =
--               "-lin" (-lin, -exp, +exp, +lin), rate_scaling = 0 (0-7),
--               amp_mod_sens = 0 (0-3), velocity_sens = 0 (0-7), on = true },
--             ... } }
--
-- An operator may also have its extension's fields (notes/waves.md;
-- each left out is the DX7's own, and to_table writes only
-- those that are not):
--
--   wave = "W5" (waves.lua: W1, the sine, to W8; the blends "even",
--   "odd" and "rich"; "noise" (amount, width); the tables "all", "odds", "evens" and "res"; a
--   script's), and the wave's own parameters by name (a blend's
--   amount = 99, 0-99: 0 is the sine; a series' slope = 50, count = 8;
--   res's centre = 4, width = 20); amount_velocity = 0 (0-7: how much
--   less a blend's amount is for softer notes);
--   tx81z = { mode = "ratio" or "fixed", coarse = 0 (0-63), fine = 0
--             (0-15), range = 0 (0-7: fixed) }: the TX81Z's frequencies
--             in place of the DX7's (whose mode, coarse and fine are then
--             set to the nearest, for playing without the extension);
--   eg_shift = 96 (or 48, 24, 12 dB: the envelope's range);
--   key_curve = 0 (0-16: N, key curve N, synth.key_curve, in place of the
--   DX7's breakpoint and depths: the DX7II's fractional level scaling)
--
-- And the voice its own (the extension's, kept in OP1's block: an
-- extension's ops table has them in its [1]):
--
--   random_pitch = 0 (0-7: a random detune at each note, as the TX802's),
--   pitch_eg_range = 8 (the DX7's), 2, 1 or 0.5 (octaves: the pitch EG's span),
--   pitch_eg_velocity = false (true: the pitch EG's depth by velocity)

local ffi = require "ffi"
local bit = require "bit"
local voices = require "voices"
local util = require "util"
local keep = require "kept"
local log = util.logger("patch")
local datafile = require "datafile"
-- Native, synth and waves are required where used, as the host tools load
-- this module; tx81z too, as the boot does not load it.

local band, lshift = bit.band, bit.lshift

local M = {}

-- The bytes are 0 up to the engine's limit for each (voices.Max). The
-- fields are voices.lua's: { name, offset, kind }, but for the EGs' (the
-- rates and levels lists, below) and an operator's on (the mask)
local OpFields, VoiceFields = {}, {}
for _, f in ipairs(voices.OpFields) do
  if f.kind ~= "eg" and f.kind ~= "on" then OpFields[#OpFields + 1] = { f[1], f[2], f.kind } end
end
for _, f in ipairs(voices.VoiceFields) do
  if f.kind ~= "eg" then VoiceFields[#VoiceFields + 1] = { f[1], f[2], f.kind } end
end
local OpSize, Common, OpsOn = voices.OpSize, voices.Common, voices.OpsOn
local NameOffset, NameSize = voices.NameOffset, voices.NameSize

local function index_of(list, name)
  for i = 0, #list do if list[i] == name then return i end end
end

-- A table value to its byte (0..hi), or nil
local function to_byte(v, hi, kind)
  if kind == "bool" then
    if type(v) == "boolean" then return v and 1 or 0 end
    return nil
  elseif kind == "curve" then
    if type(v) == "string" then return index_of(voices.Curves, v) end
  elseif kind == "wave" then
    if type(v) == "string" then return index_of(voices.Waves, v) end
  elseif kind == "mode" then
    if v == "ratio" then return 0 elseif v == "fixed" then return 1 end
    return nil
  end
  if type(v) ~= "number" or v ~= math.floor(v) then return nil end
  if kind == "plus1" then v = v - 1
  elseif kind == "detune" then v = v + 7
  elseif kind == "transpose" then v = v + 24 end
  if v < 0 or v > hi then return nil end
  return v
end

local function from_byte(b, kind)
  if kind == "bool" then return b ~= 0
  elseif kind == "curve" then return voices.Curves[b]
  elseif kind == "wave" then return voices.Waves[b]
  elseif kind == "mode" then return b == 0 and "ratio" or "fixed"
  elseif kind == "plus1" then return b + 1
  elseif kind == "detune" then return b - 7
  elseif kind == "transpose" then return b - 24 end
  return b
end

-- What a voice table's number is more than its byte, by the field's kind (algorithm 1-32,
-- detune -7..7, transpose -24..24)
M.Shift = { plus1 = 1, detune = -7, transpose = -24 }

---------------------------------------------------------------------------
-- The operators' extension

local ExtSize = voices.ExtSize
-- eg_shift's values (dB), by the extension's byte; and tx81z's fields: the
-- extension's byte, 0 to its row's max (voices.ExtFields)
local EgShiftDB = { [0] = 96, 48, 24, 12 }
M.EgShift = EgShiftDB
local Tx81zFields = {}          -- { "coarse", byte, max } each
local Tx81zField = {}
for _, name in ipairs { "coarse", "fine", "range" } do
  local row = voices.OpField["tx81z." .. name]
  local f = { name, row[2], row.max }
  Tx81zFields[#Tx81zFields + 1], Tx81zField[name] = f, f
end
local ExtMax = {}               -- [field] = its largest value
for _, name in ipairs { "amount_velocity", "key_curve" } do ExtMax[name] = voices.OpField[name].max end
ExtMax.random_pitch = voices.VoiceField.random_pitch.max
local ExtKeys = { wave = true, amount_velocity = true, tx81z = true, eg_shift = true,
                  key_curve = true }
-- The voice's own fields (voices.VoiceExtFields): pitch_eg_range's values
-- by byte, and each field's table value from its byte and back
local PegRanges = { [0] = 8, 2, 1, 0.5 }
M.PegRanges = PegRanges
local VoiceExt = {
  random_pitch = { voices.ExtRandomPitch,
    function(b) return b end,
    function(v) if type(v) == "number" and v == math.floor(v) and v >= 0 and v <= ExtMax.random_pitch then return v end end },
  pitch_eg_range = { voices.ExtPegRange,
    function(b) return PegRanges[b] end,
    function(v) for b = 0, 3 do if v == PegRanges[b] then return b end end end },
  pitch_eg_velocity = { voices.ExtPegVelocity,
    function(b) return b ~= 0 end,
    function(v) if type(v) == "boolean" then return v and 1 or 0 end end },
}
M.VoiceExtKeys = {}
for k in pairs(VoiceExt) do ExtKeys[k] = true; M.VoiceExtKeys[k] = true end

-- One operator's extension (ExtSize bytes at p) as a table of the fields
-- that are not the default, or nil if none is. The wave's parameters are
-- held to its ranges (bytes from another wave, or SysEx, may be past
-- them), so that op_ext_from_table takes the table back.
function M.op_ext_to_table(p)
  local waves = require "waves"
  local o, any = {}, false
  local w = waves.known(p[voices.ExtWave])
  if p[voices.ExtWave] ~= 0 then
    o.wave = w and w.name or p[voices.ExtWave]  -- (an id no wave has: kept)
    any = true
  end
  for _, prm in ipairs(w and w.params or {}) do
    local v = p[voices.ExtParam[prm.slot]]
    o[prm.name] = math.max(prm.min or 0, math.min(prm.max, v))
  end
  if p[voices.ExtAmountVelocity] ~= 0 then o.amount_velocity = p[voices.ExtAmountVelocity]; any = true end
  local tx81z = require "tx81z"
  local system = p[voices.ExtFreqSystem]
  if system ~= tx81z.System.dx7 then
    o.tx81z = { mode = tx81z.SystemName[system], coarse = p[voices.ExtCoarse], fine = p[voices.ExtFine] }
    if system == tx81z.System.fixed or p[voices.ExtRange] ~= 0 then o.tx81z.range = p[voices.ExtRange] end
    any = true
  end
  if p[voices.ExtEgShift] ~= 0 then o.eg_shift = EgShiftDB[p[voices.ExtEgShift]]; any = true end
  if p[voices.ExtKeyCurve] ~= 0 then o.key_curve = p[voices.ExtKeyCurve]; any = true end
  for k, f in pairs(VoiceExt) do          -- (OP1's: the voice's)
    local b = p[f[1]]
    if b ~= 0 and f[2](b) ~= nil then o[k] = f[2](b); any = true end
  end
  return any and o or nil
end

local function whole_in(v, lo, hi)          -- (a whole number, lo to hi)
  return type(v) == "number" and v == math.floor(v) and v >= lo and v <= hi
end

-- An operator's table's extension fields into ExtSize bytes at p (all 0
-- first). what: the operator, for errors ("ops[3]."). strict: a field
-- that is not one of the extension's is an error. true, or nil, err.
-- A wave no wave has (a script's not loaded; one gone is known still: waves.known) is logged, once a
-- wave, and plays the sine; the rest of the operator is kept, and any
-- field may be that wave's parameter.
local unknown_waves = {}
function M.op_ext_from_table(o, p, what, strict)
  local waves = require "waves"
  ffi.fill(p, ExtSize)
  what = what or ""
  local w = waves.Default
  if o.wave ~= nil then
    -- (NaN: no wave, and no table key either)
    if type(o.wave) ~= "string" and type(o.wave) ~= "number" or o.wave ~= o.wave then
      return nil, ("%swave: %s is not a wave"):format(what, tostring(o.wave))
    end
    w = waves.known(o.wave)
    if w then
      p[voices.ExtWave] = w.id
    elseif not unknown_waves[o.wave] then
      unknown_waves[o.wave] = true
      log.warn("%swave: no wave %s: the sine", what, tostring(o.wave))
    end
  end
  local params = {}
  for _, prm in ipairs(w and w.params or {}) do
    local v = o[prm.name]
    if v == nil then v = prm.default end
    if not whole_in(v, prm.min or 0, prm.max) then
      return nil, ("%s%s: %s is not valid"):format(what, prm.name, tostring(v))
    end
    p[voices.ExtParam[prm.slot]] = v
    params[prm.name] = true
  end
  local names = waves.param_names()
  for k in pairs(o) do
    if not w then       -- (its parameters unknown)
    elseif names[k] and not params[k] then
      return nil, ("%s%s: not a parameter of %s"):format(what, k, w.name)
    elseif strict and not ExtKeys[k] and not names[k] then
      return nil, ("%s%s: not an operator's extension field"):format(what, tostring(k))
    end
  end
  if o.amount_velocity ~= nil then
    if not whole_in(o.amount_velocity, 0, ExtMax.amount_velocity) then
      return nil, ("%samount_velocity: %s is not valid"):format(what, tostring(o.amount_velocity))
    end
    p[voices.ExtAmountVelocity] = o.amount_velocity
  end
  local tx = o.tx81z
  if tx ~= nil then
    if type(tx) ~= "table" then return nil, what .. "tx81z: a table" end
    local mode = tx.mode or "ratio"             -- (dx7: the DX7's own frequency)
    local system = require("tx81z").System[mode]
    if not system then return nil, ("%stx81z.mode: %s is not ratio, fixed or dx7"):format(what, tostring(mode)) end
    p[voices.ExtFreqSystem] = system
    for _, f in ipairs(Tx81zFields) do
      local v = tx[f[1]]
      if v ~= nil then
        if not whole_in(v, 0, f[3]) then
          return nil, ("%stx81z.%s: %s is not valid"):format(what, f[1], tostring(v))
        end
        if system ~= require("tx81z").System.dx7 then p[f[2]] = v end  -- (dx7: checked, not kept)
      end
    end
    for k in pairs(tx) do
      if k ~= "mode" and not Tx81zField[k] then
        return nil, ("%stx81z.%s: not a field"):format(what, tostring(k))
      end
    end
  end
  if o.eg_shift ~= nil then
    local shift
    for k, db in pairs(EgShiftDB) do if o.eg_shift == db then shift = k end end
    if not shift then return nil, ("%seg_shift: %s is not 96, 48, 24 or 12"):format(what, tostring(o.eg_shift)) end
    p[voices.ExtEgShift] = shift
  end
  if o.key_curve ~= nil then
    if not whole_in(o.key_curve, 0, ExtMax.key_curve) then
      return nil, ("%skey_curve: %s is not 0-%d"):format(what, tostring(o.key_curve), ExtMax.key_curve)
    end
    p[voices.ExtKeyCurve] = o.key_curve
  end
  for k, f in pairs(VoiceExt) do
    if o[k] ~= nil then
      local b = f[3](o[k])
      if not b then return nil, ("%s%s: %s is not valid"):format(what, k, tostring(o[k])) end
      p[f[1]] = b
    end
  end
  return true
end


function M.ops_from_ext(ext)
  local ops = {}
  if not ext then return ops end
  for op = 1, 6 do ops[op] = M.op_ext_to_table(ext + (op - 1) * ExtSize) end
  return ops
end

function M.ops_to_ext(ops)
  if type(ops) ~= "table" then return nil, "a table of operators" end
  local ext = ffi.new("uint8_t[?]", 6 * ExtSize)
  for k, o in pairs(ops) do
    if not whole_in(k, 1, 6) then return nil, ("[%s]: not an operator (1-6)"):format(tostring(k)) end
    if type(o) ~= "table" then return nil, ("[%d]: a table"):format(k) end
    local ok, err = M.op_ext_from_table(o, ext + (k - 1) * ExtSize, ("[%d]."):format(k), true)
    if not ok then return nil, err end
  end
  return ext
end

local function bytes_of(voice)
  if type(voice) == "string" then
    if #voice ~= voices.VoiceSize then return nil end
    return ffi.cast("const uint8_t *", voice)
  end
  return voice
end

function M.to_table(voice, ext, ops_on)
  local v = assert(bytes_of(voice), "a voice is 156 bytes")
  ops_on = ops_on or v[OpsOn] ~= 0 and v[OpsOn] or voices.AllOps
  local t = { lfo = {}, pitch_eg = { rates = {}, levels = {} }, ops = {} }
  for op = 1, 6 do
    local base = (6 - op) * OpSize      -- OP6 first
    local o = { rates = {}, levels = {} }
    for k = 1, 4 do
      o.rates[k] = v[base + k - 1]
      o.levels[k] = v[base + 3 + k]
    end
    for _, f in ipairs(OpFields) do o[f[1]] = from_byte(v[base + f[2]], f[3]) end
    o.on = band(ops_on, lshift(1, 6 - op)) ~= 0
    local x = ext and M.op_ext_to_table(ext + (op - 1) * ExtSize)
    if x then for k, value in pairs(x) do o[k] = value end end
    t.ops[op] = o
  end
  for k in pairs(VoiceExt) do             -- (the voice's own: at the top)
    t[k], t.ops[1][k] = t.ops[1][k], nil
  end
  for k = 1, 4 do
    t.pitch_eg.rates[k] = v[Common + k - 1]
    t.pitch_eg.levels[k] = v[Common + 3 + k]
  end
  for _, f in ipairs(VoiceFields) do
    local group, key = f[1]:match("^(%w+)%.([%w_]+)$")
    if group then t[group][key] = from_byte(v[f[2]], f[3])
    else t[f[1]] = from_byte(v[f[2]], f[3]) end
  end
  local name = {}
  for k = NameOffset, NameOffset + NameSize - 1 do name[#name + 1] = string.char(v[k] >= 32 and v[k] < 127 and v[k] or 32) end
  t.name = table.concat(name):match("^(.-) *$")
  return t
end

function M.from_table(t)
  if type(t) ~= "table" then return nil, "a voice table" end
  local v = ffi.new("uint8_t[?]", voices.VoiceSize)
  local ext, has_ext = ffi.new("uint8_t[?]", 6 * ExtSize), false
  ffi.copy(v, voices.InitVoice, OpsOn)
  v[OpsOn] = voices.AllOps
  local function set(at, value, kind, what)
    if value == nil then return true end
    local b = to_byte(value, voices.Max[at], kind)
    if b == nil then return nil, ("%s: %s is not valid"):format(what, tostring(value)) end
    v[at] = b
    return true
  end
  local function list4(at, l, what)
    if l == nil then return true end
    if type(l) ~= "table" then return nil, what .. ": 4 numbers" end
    for k = 1, 4 do
      local ok, err = set(at + k - 1, l[k], nil, ("%s[%d]"):format(what, k))
      if not ok then return nil, err end
    end
    return true
  end
  local ops = t.ops
  if ops ~= nil and type(ops) ~= "table" then return nil, "ops: a table of operators" end
  for op = 1, 6 do
    local o = ops and ops[op]
    if o ~= nil then
      if type(o) ~= "table" then return nil, ("ops[%d]: a table"):format(op) end
      local base, what = (6 - op) * OpSize, ("ops[%d]."):format(op)
      local ok, err = list4(base, o.rates, what .. "rates")
      if not ok then return nil, err end
      ok, err = list4(base + 4, o.levels, what .. "levels")
      if not ok then return nil, err end
      for _, f in ipairs(OpFields) do
        ok, err = set(base + f[2], o[f[1]], f[3], what .. f[1])
        if not ok then return nil, err end
      end
      if o.on == false then v[OpsOn] = band(v[OpsOn], bit.bnot(lshift(1, 6 - op))) end
      local p = ext + (op - 1) * ExtSize
      ok, err = M.op_ext_from_table(o, p, what)
      if not ok then return nil, err end
      for i = 0, ExtSize - 1 do if p[i] ~= 0 then has_ext = true end end
      local mode, c, f = require("tx81z").dx7_of(p)
      if mode then v[base + 17], v[base + 18], v[base + 19] = mode, c, f end
    end
  end
  for k, f in pairs(VoiceExt) do          -- (the voice's own: in OP1's block)
    if t[k] ~= nil then
      local b = f[3](t[k])
      if not b then return nil, ("%s: %s is not valid"):format(k, tostring(t[k])) end
      ext[f[1]] = b
      if b ~= 0 then has_ext = true end
    end
  end
  local peg = t.pitch_eg
  if peg ~= nil then
    if type(peg) ~= "table" then return nil, "pitch_eg: a table" end
    local ok, err = list4(Common, peg.rates, "pitch_eg.rates")
    if not ok then return nil, err end
    ok, err = list4(Common + 4, peg.levels, "pitch_eg.levels")
    if not ok then return nil, err end
  end
  for _, f in ipairs(VoiceFields) do
    local group, key = f[1]:match("^(%w+)%.([%w_]+)$")
    local value
    if not group then
      value = t[f[1]]
    elseif type(t[group]) == "table" then
      value = t[group][key]
    end
    local ok, err = set(f[2], value, f[3], f[1])
    if not ok then return nil, err end
  end
  if t.name ~= nil then
    if type(t.name) ~= "string" then return nil, "name: text" end
    local name = (t.name .. (" "):rep(NameSize)):sub(1, NameSize)
    for k = 1, NameSize do
      local c = name:byte(k)
      v[NameOffset + k - 1] = (c >= 32 and c < 127) and c or 32
    end
  end
  return v, has_ext and ext or nil
end

-- The names in a voice table that are not a voice's (misspelt, say; from_table
-- passes them over): { "algoritm", "ops[2].levl" }. An operator on a wave no
-- script defines: any may be that wave's parameter, none is listed.
local Known = { name = true, ops = true, lfo = {}, pitch_eg = { rates = true, levels = true } }
for _, f in ipairs(VoiceFields) do
  local group, key = f[1]:match("^(%w+)%.([%w_]+)$")
  if group then Known[group][key] = true else Known[f[1]] = true end
end
for k in pairs(VoiceExt) do Known[k] = true end
local KnownOp = { rates = true, levels = true, on = true }
for _, f in ipairs(OpFields) do KnownOp[f[1]] = true end
for k in pairs(ExtKeys) do KnownOp[k] = true end
function M.unknown_fields(t)
  local waves = require "waves"
  local list, kept = {}, nil
  -- (group, op: where the fields are, { "lfo" } or { "ops", 3 }; nil at the top)
  local function look(fields, known, group, op, also)
    if type(fields) ~= "table" then return end
    for k, v in pairs(fields) do
      if type(known[k]) == "table" then look(v, known[k], k)
      elseif not known[k] and not (also and also[k]) then
        list[#list + 1] = (op and ("ops[%d]."):format(op) or group and group .. "." or "") .. tostring(k)
        kept = keep.add(kept, op and { group, op, k } or group and { group, k } or { k }, v)
      end
    end
  end
  look(t, Known)
  local params = waves.param_names()
  for op, o in pairs(type(t.ops) == "table" and t.ops or {}) do
    if type(op) ~= "number" or op < 1 or op > 6 or op % 1 ~= 0 then
      list[#list + 1] = ("ops[%s]"):format(tostring(op))
      kept = keep.add(kept, { "ops", op }, o)
    elseif type(o) == "table" and (o.wave == nil or waves.find(o.wave)) then
      look(o, KnownOp, "ops", op, params)
    elseif type(o) == "table" then      -- (its wave, and what may be that wave's)
      local fields = { wave = o.wave }
      for k, v in pairs(o) do if not KnownOp[k] then fields[k] = v end end
      kept = keep.add(kept, { "ops", op }, nil, fields)
    end
  end
  table.sort(list)
  return list, kept
end

local checksum = voices.checksum

function M.to_sysex(voice, ch)
  if type(voice) == "table" then        -- (a voice table too, as the docs show)
    local v, err = M.from_table(voice)
    if not v then return nil, err end
    voice = v
  end
  local v = assert(bytes_of(voice), "a voice is 156 bytes")
  local data = ffi.string(v, OpsOn)
  return string.char(voices.voice_header(band((ch or 1) - 1, 15))) .. data
         .. string.char(checksum(data, 0, OpsOn), 0xF7)
end

function M.from_sysex(data)
  if type(data) ~= "string" or #data ~= voices.VoiceDumpSize then
    return nil, ("not %d bytes"):format(voices.VoiceDumpSize)
  end
  local p = ffi.cast("const uint8_t *", data)
  if p[2] > 15 then return nil, "not a single voice dump" end
  local ok, why = voices.check_voice_dump(p, #data)
  if not ok then return nil, why end
  local v = ffi.new("uint8_t[?]", voices.VoiceSize)
  ffi.copy(v, p + 6, OpsOn)
  v[OpsOn] = voices.AllOps
  for k = 0, OpsOn - 1 do
    if v[k] > voices.Max[k] then return nil, ("byte %d is out of range"):format(k) end
  end
  return v
end

function M.bank(data)
  if type(data) ~= "string" then return nil, "not a bank" end
  -- (as the bank loader takes it: voices.find_bank; a wrong checksum is
  -- taken all the same)
  if #data ~= voices.BankSize then
    data = voices.find_bank(data)
    if not data then return nil, "not a 32-voice dump" end
  end
  local list = {}
  for i = 0, voices.PerBank - 1 do
    local v = voices.unpack(data, i * voices.PackedSize)
    list[i + 1] = M.to_table(v)
  end
  return list
end

function M.to_bank(list, ch)
  local packed = {}
  for i = 1, voices.PerBank do
    local item = list[i]
    local v
    if item == nil then
      v = ffi.cast("const uint8_t *", voices.InitVoice .. string.char(voices.AllOps))
    elseif type(item) == "table" then
      local err
      v, err = M.from_table(item)
      if not v then return nil, ("voice %d: %s"):format(i, err) end
    else
      v = assert(bytes_of(item), "a voice is 156 bytes")
    end
    packed[i] = voices.pack(v)
  end
  local data = table.concat(packed)
  return string.char(voices.bank_header(band((ch or 1) - 1, 15))) .. data
         .. string.char(checksum(data, 0, #data), 0xF7)
end

---------------------------------------------------------------------------
-- A voice as compact source (patch.text)


-- The order fields are written in; those not listed come after the head,
-- sorted (a wave's own parameters), then the tail
local Order = {
  voice = { head = { "name", "algorithm", "feedback", "osc_sync", "transpose", "pitch_mod_sens" } },
  lfo = { head = { "speed", "delay", "pitch_depth", "amp_depth", "sync", "wave" } },
  pitch_eg = { head = { "rates", "levels" } },
  op = { head = { "on", "level", "rates", "levels", "mode", "coarse", "fine", "detune",
      "velocity_sens", "rate_scaling", "amp_mod_sens", "breakpoint",
      "left_depth", "right_depth", "left_curve", "right_curve", "wave" },
         tail = { "amount_velocity", "tx81z", "eg_shift" } },
  tx81z = { head = { "mode", "coarse", "fine", "range" } },
}

local function ordered_keys(t, order)
  local keys, listed = {}, {}
  local function add(k) if t[k] ~= nil and not listed[k] then keys[#keys + 1] = k; listed[k] = true end end
  for _, k in ipairs(order and order.head or {}) do add(k) end
  for _, k in ipairs(order and order.tail or {}) do listed[k] = true end
  local rest = {}
  for k in pairs(t) do if not listed[k] then rest[#rest + 1] = k end end
  table.sort(rest, function(a, b) return tostring(a) < tostring(b) end)
  for _, k in ipairs(rest) do keys[#keys + 1] = k end
  for _, k in ipairs(order and order.tail or {}) do if t[k] ~= nil then keys[#keys + 1] = k end end
  return keys
end

local key_text = setmetatable({}, { __index = function(t, k)
  local text = datafile.key_text(k)
  t[k] = text
  return text
end })

-- A value on one line: a list's items, a table's fields in order
local function inline(v, order)
  if type(v) ~= "table" then return datafile.value_text(v) end
  local parts = {}
  if #v > 0 and not util.is_list(v) then        -- (none of a voice's: a kept one, whatever it is)
    return (datafile.serialize(v):gsub("\n%s*", " "))
  elseif #v > 0 then
    for i = 1, #v do parts[i] = inline(v[i]) end
  else
    for _, k in ipairs(ordered_keys(v, order)) do
      parts[#parts + 1] = key_text[k] .. " = " .. inline(v[k], Order[k])
    end
  end
  if #parts == 0 then return "{}" end
  return "{ " .. table.concat(parts, ", ") .. " }"
end

local same = util.same

-- The fields of t that differ from init's
local function changed(t, init)
  local out = {}
  for k, v in pairs(t) do
    if not same(v, init and init[k]) then out[k] = v end
  end
  return out
end

local from_hex = voices.from_hex

local Init                      -- INIT VOICE as a table

-- The texts made lately, by voice, extension and indent: a save writes
-- the voices it wrote before, mostly (M.TextCache of them, then cleared)
M.TextCache = 64
local cache, cached = {}, 0

local text_of
function M.text(voice, ext, indent, kept)
  local t = M.short(voice, ext, indent, kept)
  return t and getmetatable(t).source
end
function M.short(voice, ext, indent, kept)
  indent = indent or ""
  if type(voice) == "string" and #voice ~= voices.VoiceSize then
    voice = from_hex(voice)
    if not voice then return nil end
  end
  local v = bytes_of(voice)
  if not v then return nil end
  if kept then return text_of(v, ext, indent, kept) end
  local key = ffi.string(v, voices.VoiceSize) .. (ext and ffi.string(ext, 6 * ExtSize) or "")
        .. indent .. require("waves").generation                -- (a wave's name may change)
  local t = cache[key]
  if t == nil then
    t = text_of(v, ext, indent) or false
    if cached >= M.TextCache then cache, cached = {}, 0 end
    cache[key], cached = t, cached + 1
  end
  return t or nil
end

function text_of(v, ext, indent, kept)
  Init = Init or M.to_table((M.from_table {}))
  local t = M.to_table(v, ext, v[OpsOn])
  keep.merge(kept, t)

  local top = changed(t, Init)
  top.name = t.name
  for _, group in ipairs { "lfo", "pitch_eg" } do
    top[group] = top[group] and changed(t[group], Init[group])
  end
  local ops = top.ops and {}
  if ops then
    for op = 1, #t.ops do
      local o = changed(t.ops[op], Init.ops[op])
      if o.tx81z then o.mode, o.coarse, o.fine = nil, nil, nil end      -- (from tx81z)
      ops[op] = o
    end
  end
  top.ops = nil

  local scalars, lines = {}, {}
  for _, k in ipairs(ordered_keys(top, Order.voice)) do
    if type(top[k]) == "table" then
      lines[#lines + 1] = ("%s  %s = %s,"):format(indent, k, inline(top[k], Order[k]))
    else
      scalars[#scalars + 1] = tostring(k) .. " = " .. inline(top[k])
    end
  end
  if ops then
    lines[#lines + 1] = indent .. "  ops = {"
    for op = 1, #ops do
      lines[#lines + 1] = ("%s    %s,  -- OP%d"):format(indent, inline(ops[op], Order.op), op)
    end
    for _, k in ipairs(ordered_keys(t.ops)) do  -- (kept ones, that are no operator)
      if type(k) ~= "number" or k < 1 or k > #ops or k % 1 ~= 0 then
        lines[#lines + 1] = ("%s    %s = %s,"):format(indent, key_text[k], inline(t.ops[k]))
      end
    end
    lines[#lines + 1] = indent .. "  },"
  end
  local source = "{ " .. table.concat(scalars, ", ")
  if #lines > 0 then
    source = source .. ",\n" .. table.concat(lines, "\n") .. "\n" .. indent .. "}"
  else
    source = source .. " }"
  end

  -- it must read back as the same voice
  local chunk = loadstring("return " .. source)
  if not chunk then return nil end
  local short = setmetatable(chunk(), { source = source })
  local back, back_ext = M.from_table(short)
  if not back or ffi.string(back, voices.VoiceSize) ~= ffi.string(v, voices.VoiceSize) then return nil end
  if kept then return short end         -- (its waves' names may be known by now: a script loaded since)
  local n = 6 * ExtSize
  local none = ("\0"):rep(n)
  if (back_ext and ffi.string(back_ext, n) or none) ~= (ext and ffi.string(ext, n) or none) then return nil end
  return short
end

local buf = ffi.new("uint8_t[?]", voices.VoiceSize)
function M.get(tg)
  local S = require "synth"
  local ok, why = S.is_tg(tg)
  if not ok then return nil, why end
  if not S.get(tg, "ops_on") then return nil, ("TG%d plays %s, not the DX7"):format(tg, S.synth(tg)) end
  local ext, any = S.voice_ext(tg)
  return M.to_table(S.voice_bytes(tg, buf), any and ext or nil, S.get(tg, "ops_on"))
end

function M.set(tg, t)
  local S = require "synth"
  local v, ext = t, nil
  if type(t) == "table" then
    v, ext = M.from_table(t)
    if not v then return nil, ext end
  else
    v = bytes_of(t)
    if not v then return nil, "a voice is 156 bytes" end
  end
  local ok, why = S.voice_load(tg, v, ext)
  if not ok then return nil, why end
  -- (bytes with 0 do not say, as synth.voice_bytes gives them: all on, as they are loaded)
  if v[OpsOn] ~= voices.AllOps and (type(t) == "table" or v[OpsOn] ~= 0) then
    S.op_mask(tg, v[OpsOn])
  end
  return true
end

return M
