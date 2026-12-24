-- tuning.lua: microtuning. Scala scales (.scl) and keyboard mappings
-- (.kbm), the MIDI Tuning Standard, and the tune offset (master tune).
--
--   tuning.equal()                   the frequencies of equal temperament
--                                    (A4 = 440 Hz): a table [0..127] of Hz
--   tuning.scala(scl [, kbm])        a scale (and mapping) as text -> a
--                                    table of Hz, or nil, error
--   tuning.load(scl_path [, kbm_path])   the same, from files
--   tuning.set(tg, hz)               plays it on a TG ("all": every TG,
--                                    active or not); hz nil: equal temperament. true,
--                                    or nil and why
--   tuning.get(tg)                   a TG's table (Hz)
--   tuning.set_offset(cents)         moves every TG, -2400..2400 (a master
--                                    tune)
--   tuning.offset()                  the offset now
--   tuning.base_offset()             the offset of the settings
--   tuning.mts(data, n)              a MIDI Tuning Standard SysEx (bulk
--                                    dump, single note change): every TG;
--                                    true if it was one (midi.lua)
--
-- A table must be ascending (glissando finds the nearest note in it).
-- Keys a mapping leaves out ("x", or outside its first..last note) play the
-- next lower mapped key's pitch. New notes use a change; playing notes keep
-- their pitch. The settings (tuning.scale, tuning.keymap, tuning.offset)
-- are applied at start-up (main.lua); a MIDI System Reset and a full reset go
-- back to them (before the scripts are loaded again: one that sets a tuning
-- as it loads has it back).

local ffi = require "ffi"
local native = require "native"
local datafile = require "datafile"
local fault = require "fault"
local hooks = require "hooks"
local kinds = require "kinds"
local util = require "util"
local config = require "config"
local log = util.logger("tuning")

local M = {}

local tables = {}               -- [tg] = { [0..127] = Hz } (nil: equal)
local sent = {}                 -- [tg] = the table as MTS messages made it (nil: none since M.set)
local cents_offset = 0
local base_offset = 0           -- the setting (tuning.offset)
local hz_buf = ffi.new("double[128]")

function M.equal()
  local t = {}
  for n = 0, 127 do t[n] = 440 * 2 ^ ((n - 69) / 12) end
  return t
end

---------------------------------------------------------------------------
-- Scala files (https://www.huygens-fokker.org/scala/scl_format.html)

-- The lines that are not comments ("!"), without the line ends
local function lines(text)
  local t = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    line = line:gsub("\r$", "")
    if not line:match("^!") then t[#t + 1] = line end
  end
  return t
end

-- A pitch line: cents ("100.0") or a ratio ("3/2", "2") -> cents
local function pitch(line)
  local w = line:match("^%s*(%S+)")
  if not w then return nil end
  if w:find("%.") then return tonumber(w) end
  local a, b = w:match("^(%d+)/(%d+)$")
  a, b = tonumber(a or w), tonumber(b or 1)
  if not a or not b or a <= 0 or b <= 0 then return nil end
  return 1200 * math.log(a / b) / math.log(2)
end

local function parse_scl(text)
  local l = lines(text)
  local count = tonumber((l[2] or ""):match("^%s*(%d+)"))
  if not count or count < 1 then return nil, "no number of notes" end
  local degrees = { [0] = 0 }
  for i = 1, count do
    local c = pitch(l[2 + i] or "")
    if not c then return nil, ("pitch %d is not cents or a ratio"):format(i) end
    degrees[i] = c
  end
  return { size = count, degrees = degrees, period = degrees[count] }
end

local MaxDegree = 2^24

local function parse_kbm(text)
  local l = lines(text)
  local v = {}
  for i = 1, 7 do
    v[i] = tonumber((l[i] or ""):match("^%s*(%S+)"))
    if not v[i] then return nil, ("line %d of the mapping is not a number"):format(i) end
  end
  local whole = kinds.whole
  for i, what in ipairs { "map size", "first note", "last note", "middle note", "reference note" } do
    if not whole(v[i]) or v[i] < 0 or v[i] > (i == 1 and 128 or 127) then
      return nil, ("the %s (line %d) is not 0-%d"):format(what, i, i == 1 and 128 or 127)
    end
  end
  if not (v[6] > 0 and v[6] < math.huge) then return nil, "the reference frequency (line 6) is not above 0" end
  -- (degrees whole and not huge: a degree is a scale's index, which a
  -- fraction, or a number too big to count in, is not)
  local function degree_ok(d) return whole(d) and math.abs(d) <= MaxDegree end
  if not degree_ok(v[7]) then return nil, "the octave degree (line 7) is not a whole number" end
  local k = { size = v[1], first = v[2], last = v[3], middle = v[4],
        ref_note = v[5], ref_hz = v[6], octave = v[7], map = {} }
  for i = 1, k.size do
    local w = (l[7 + i] or "x"):match("^%s*(%S+)") or "x"
    local d = tonumber(w)               -- nil: "x", not mapped
    if d and not degree_ok(d) then
      return nil, ("the degree of key %d (line %d) is not a whole number"):format(i - 1, 7 + i)
    end
    k.map[i - 1] = d
  end
  return k
end

local function floor_div(a, b)
  local q = math.floor(a / b)
  return q, a - q * b
end

-- The scale degree of a MIDI note (nil: not mapped)
local function degree(k, note)
  if note < k.first or note > k.last then return nil end
  local d = note - k.middle
  if k.size == 0 then return d end
  local oct, idx = floor_div(d, k.size)
  local m = k.map[idx]
  if m == nil then return nil end
  return m + oct * k.octave
end

local function cents(s, d)
  local oct, step = floor_div(d, s.size)
  return oct * s.period + s.degrees[step]
end

function M.scala(scl, kbm)
  local s, err = parse_scl(scl)
  if not s then return nil, "scale: " .. err end
  local k
  if kbm then
    k, err = parse_kbm(kbm)
    if not k then return nil, "mapping: " .. err end
  else
    k = { size = 0, first = 0, last = 127, middle = 60, ref_note = 69,
          ref_hz = 440, octave = s.size, map = {} }
  end
  -- the reference note's pitch, as if it were mapped linearly if not
  local ref = degree(k, k.ref_note) or (k.ref_note - k.middle)
  local ref_cents = cents(s, ref)
  local t, last = {}, nil
  for n = 0, 127 do
    local d = degree(k, n)
    if d then
      local hz = k.ref_hz * 2 ^ ((cents(s, d) - ref_cents) / 1200)
      if hz ~= hz then return nil, ("note %d's pitch is not a number"):format(n) end
      t[n] = math.min(math.max(hz, 1), 30000)
      last = t[n]
    else
      t[n] = last               -- nil until the first mapped key
    end
  end
  local first
  for n = 0, 127 do if t[n] then first = t[n] break end end
  if not first then return nil, "the mapping maps no key" end
  for n = 0, 127 do t[n] = t[n] or first end
  -- ascending: a scale or mapping that goes down is not played as such
  for n = 1, 127 do
    if t[n] < t[n - 1] then return nil, "the pitches do not ascend" end
  end
  return t
end

function M.load(scl_path, kbm_path)
  local scl, err = datafile.read(scl_path)
  if not scl then return nil, err end
  local kbm
  if kbm_path then
    kbm, err = datafile.read(kbm_path)
    if not kbm then return nil, err end
  end
  return M.scala(scl, kbm)
end

---------------------------------------------------------------------------
-- Applying

function M.set(tg, hz)
  if hz ~= nil then
    if type(hz) ~= "table" then return nil, "a tuning is a table of 128 frequencies (Hz), [0] to [127]" end
    for n = 0, 127 do
      if type(hz[n]) ~= "number" or not (hz[n] > 0) then
        return nil, ("tuning: [%d] is not a frequency"):format(n)
      end
    end
  end
  if tg == "all" then                   -- (every TG: one made active later too)
    for t = 1, native.md_tg_max() do M.set(t, hz) end
    return true
  end
  if type(tg) ~= "number" or tg < 1 or tg > native.md_tg_max() then
    return nil, ("TG%s: not a TG"):format(tostring(tg))
  end
  sent[tg] = nil
  if hz then
    for n = 0, 127 do hz_buf[n] = hz[n] end
    native.md_tg_tuning(tg, hz_buf)
    local copy = {}
    for n = 0, 127 do copy[n] = hz[n] end
    tables[tg] = copy
  else
    native.md_tg_tuning(tg, nil)
    tables[tg] = nil
  end
  return true
end

-- The TG's table (a copy: changing it changes nothing)
function M.get(tg)
  return M.custom(tg) or M.equal()
end

-- The TG's own table (a copy), or nil if it is equal temperament
function M.custom(tg)
  local t = tables[tg]
  if not t then return nil end
  local copy = {}
  for n = 0, 127 do copy[n] = t[n] end
  return copy
end

-- The offset the settings give (actions' tune_reset)
function M.base_offset()
  return base_offset
end

function M.offset()
  return cents_offset
end

function M.set_offset(c)
  if type(c) ~= "number" or c ~= c then return nil, "the tune offset is a number of cents" end
  local row = config.row("tuning.offset")
  c = util.clamp(c, row.min, row.max)
  cents_offset = c
  native.md_tune_offset(c)
  return true
end

---------------------------------------------------------------------------
-- MIDI Tuning Standard

-- A note's frequency from xx yy zz (semitone, 1/16384 of a semitone)
local function mts_hz(xx, yy, zz)
  local semis = xx + (yy * 128 + zz) / 16384
  return 440 * 2 ^ ((semis - 69) / 12)
end

-- Every TG gets the changed table (nil entries: unchanged), one made
-- active later too
local function apply_changes(changes)
  for tg = 1, native.md_tg_max() do
    local t, up = sent[tg] or M.get(tg), {}
    for n, hz in pairs(changes) do t[n] = hz end
    up[0] = t[0]
    for n = 1, 127 do           -- (played ascending; t as sent: a note put
      up[n] = math.max(t[n], up[n - 1])         -- back puts back those it moved)
    end
    M.set(tg, up)
    sent[tg] = t
  end
end

function M.mts(data, n)
  if n < 8 or data[0] ~= 0xF0 or data[n - 1] ~= 0xF7 or data[3] ~= 0x08 then return false end
  if data[1] == 0x7E and data[4] == 0x01 and n == 408 then
    -- bulk tuning dump: F0 7E dev 08 01 prog name[16] 128 x (xx yy zz) chk F7
    local changes = {}
    for note = 0, 127 do
      local o = 22 + note * 3
      local xx, yy, zz = data[o], data[o + 1], data[o + 2]
      if not (xx == 0x7F and yy == 0x7F and zz == 0x7F) then
        changes[note] = mts_hz(xx, yy, zz)
      end
    end
    apply_changes(changes)
    return true
  elseif data[1] == 0x7F and data[4] == 0x02 then
    -- single note tuning change: F0 7F dev 08 02 prog count (kk xx yy zz)... F7
    local count = data[6]
    if n ~= 8 + count * 4 then return false end
    local changes = {}
    for i = 0, count - 1 do
      local o = 7 + i * 4
      if not (data[o + 1] == 0x7F and data[o + 2] == 0x7F and data[o + 3] == 0x7F) then
        changes[data[o]] = mts_hz(data[o + 1], data[o + 2], data[o + 3])
      end
    end
    apply_changes(changes)
    return true
  end
  return false
end

---------------------------------------------------------------------------
-- The settings (main.lua's boot)

-- Every TG to the settings' scale (or equal temperament), and the offset: at
-- boot, and each again when it changes, so a scale or offset taken away goes
-- from the engine too (and a change of the offset leaves a script's or an MTS
-- message's tuning as it is)
local function apply_scale(cfg)
  local hz
  if cfg.tuning.scale and cfg.tuning.scale ~= "" then
    local keymap = cfg.tuning.keymap ~= "" and cfg.tuning.keymap or nil
    local err
    hz, err = M.load(cfg.tuning.scale, keymap)
    if hz then
      log("%s%s", cfg.tuning.scale, keymap and ", " .. keymap or "")
    else
      fault.warn("tuning", tostring(err) .. ": equal temperament")
    end
  end
  M.set("all", hz)
end
local function apply_offset(cfg)
  base_offset = cfg.tuning.offset
  M.set_offset(base_offset)
end
function M.start(cfg)
  apply_scale(cfg)
  apply_offset(cfg)
end

-- The settings this module applies at once when they change (config.set)
config.on_change({ "tuning.scale", "tuning.keymap" }, apply_scale)
config.on_change("tuning.offset", apply_offset)

-- (a script's tuning stays when it is unloaded: only a reset takes it away)
hooks.on_release("tuning", function() end, function() M.start(config.current) end)

return M
