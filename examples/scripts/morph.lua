-- morph.lua: blend between two voices, and make variations of a voice.
--
-- Keep the voice a TG plays now as A, and another as B. Morph then moves the
-- TG's voice from A (0) to B (100), while it plays: the levels, envelopes,
-- frequencies, LFO and the operators' wave settings are blended; what can't
-- be blended (the algorithm, an operator's mode, curves and wave, the LFO
-- wave, the name) switches at the half-way point. Vary nudges the blended
-- voice's levels, envelopes (not the release level), key scaling, detune,
-- feedback and LFO at random, by up to Vary% of each one's range. The same
-- Seed makes the same variation again, so step Seed to hear a new one, and
-- step back to one you liked.
--
-- The notes playing go on: the voice changes in place (no voice load).
--
-- Menu: Morph (at the end of the main menu)
--   TG        the TG it works on
--   Keep A    Select: the TG's voice now is A (the line shows A's name)
--   Keep B    the same, for B
--   Morph     0 (A) to 100 (B)
--   Vary      0 (none) to 100
--   Seed      1-999: which variation
--   CC        the MIDI CC that moves Morph (any channel; 0: none)
--
-- Actions (for buttons and encoders, minidexed.lua's controls):
--   morph_a, morph_b   keep the TG's voice now as A, as B
--   morph              an encoder: Morph up or down a step a detent
--                      (morph:5, five); a button: morph:N sets it to N
--   vary               the next Seed (a new variation)
--
-- A and B and the settings are saved with the performance. Before A and B
-- are both kept, Morph does nothing; Vary works on A alone.

local ffi = require "ffi"
local bit = require "bit"
local hooks = require "hooks"
local menu = require "menu"
local actions = require "actions"
local synth = require "synth"
local voices = require "voices"
local util = require "util"

local VoiceSize, ExtSize = voices.VoiceSize, voices.ExtSize
local OpSize, OpsOn = voices.OpSize, voices.OpsOn

local cfg = { tg = 1, morph = 0, vary = 0, seed = 1, cc = 0 }
local A, B = nil, nil           -- { v = 156-byte string, ext = 54-byte string }

---------------------------------------------------------------------------
-- What each voice field is (voices.lua's fields, by name and kind):
-- "switch", not blended: A's below 50, B's from 50; "vary": blended, and
-- nudged by Vary; else blended only.
local Switch = { curve = true, mode = true, bool = true, wave = true, plus1 = true,
         transpose = true }                 -- (by kind)
local Vary = {}                                 -- (by name)
for _, name in ipairs { "rate1", "rate2", "rate3", "rate4", "level1", "level2", "level3",
    "breakpoint", "left_depth", "right_depth", "rate_scaling", "velocity_sens", "level",
    "detune", "feedback", "lfo.speed", "lfo.delay", "lfo.pitch_depth", "lfo.amp_depth" } do
  Vary[name] = true
end
local function kind_of(f) return Switch[f.kind] and "switch" or Vary[f[1]] and "vary" or nil end

-- by byte (an operator's at its place in each operator; "on" is not a byte)
local Kind = {}
for op = 0, 5 do
  for _, f in ipairs(voices.OpFields) do
    if f[2] < OpSize then Kind[op * OpSize + f[2]] = kind_of(f) end
  end
end
for _, f in ipairs(voices.VoiceFields) do Kind[f[2]] = kind_of(f) end
for i = voices.NameOffset, voices.NameOffset + voices.NameSize - 1 do Kind[i] = "switch" end
Kind[OpsOn] = "switch"

-- An operator's extension: the wave and the TX81Z frequency switch; the
-- wave's parameters blend only between the same wave
local ExtSwitch = { [voices.ExtWave] = true, [voices.ExtFreqSystem] = true,
        [voices.ExtCoarse] = true, [voices.ExtFine] = true,
        [voices.ExtRange] = true, [voices.ExtEgShift] = true }

---------------------------------------------------------------------------

local tg_buf = ffi.new("uint8_t[?]", VoiceSize)
local out = ffi.new("uint8_t[?]", VoiceSize)
local ext_out = ffi.new("uint8_t[?]", 6 * ExtSize)
local ext_now = ffi.new("uint8_t[?]", 6 * ExtSize)

local function tg_ok() return cfg.tg <= synth.tg_count() end

-- The TG's voice now, as a snapshot
local function snapshot(tg)
  synth.voice_bytes(tg, tg_buf)
  tg_buf[OpsOn] = synth.get(tg, "ops_on") or voices.AllOps
  local ext = synth.voice_ext(tg)
  return { v = ffi.string(tg_buf, VoiceSize), ext = ffi.string(ext, 6 * ExtSize) }
end

local function name_of(snap)
  if not snap then return "-" end
  local n = snap.v:sub(voices.NameOffset + 1, voices.NameOffset + voices.NameSize)
  return (n:gsub("%z.*", ""):gsub("%s+$", ""))
end

-- A small random number generator of its own (math.random's sequence is
-- the other scripts'): the same seed, the same numbers
local function rng(seed)
  local x = (seed * 2654435761) % 4294967296
  if x == 0 then x = 1 end
  return function()
    x = bit.bxor(x, bit.lshift(x, 13))
    x = bit.bxor(x, bit.rshift(x, 17))
    x = bit.bxor(x, bit.lshift(x, 5))
    return (x % 1000003) / 1000003
  end
end

local clamp = util.clamp

-- The voice to play: A and B blended, then varied, into out and ext_out
local function render()
  local x = (B and cfg.morph or 0) / 100
  local b = B or A
  local av, bv = A.v, b.v
  local r = rng(cfg.seed)
  local depth = cfg.vary / 100
  for i = 0, VoiceSize - 1 do
    local p, q = av:byte(i + 1), bv:byte(i + 1)
    local k = Kind[i]
    local v
    if k == "switch" then
      v = x < 0.5 and p or q
    else
      v = math.floor(p + (q - p) * x + 0.5)
    end
    if k == "vary" and depth > 0 then
      local hi = voices.Max[i]
      v = clamp(math.floor(v + (r() * 2 - 1) * depth * hi + 0.5), 0, hi)
    end
    out[i] = v
  end
  local ae, be = A.ext, b.ext
  for op = 0, 5 do
    local base = op * ExtSize
    local same_wave = ae:byte(base + 1) == be:byte(base + 1)
    for j = 0, ExtSize - 1 do
      local p, q = ae:byte(base + j + 1), be:byte(base + j + 1)
      local v
      if ExtSwitch[j] or not same_wave then
        v = x < 0.5 and p or q
      else
        v = math.floor(p + (q - p) * x + 0.5)
      end
      ext_out[base + j] = v
    end
  end
end

-- Writes what differs from the TG's voice now: the notes playing go on
local function apply()
  if not A or not tg_ok() then return end
  local tg = cfg.tg
  render()
  synth.voice_bytes(tg, tg_buf)
  local i = 0
  while i < OpsOn do                    -- (the runs of bytes that differ)
    if out[i] ~= tg_buf[i] then
      local j = i
      while j + 1 < OpsOn and out[j + 1] ~= tg_buf[j + 1] do j = j + 1 end
      synth.voice_write(tg, i, out + i, j - i + 1)
      i = j + 1
    else
      i = i + 1
    end
  end
  synth.set(tg, "ops_on", out[OpsOn])   -- (nothing if the same)
  synth.voice_ext(tg, ext_now)
  for op = 1, 6 do
    local base = (op - 1) * ExtSize
    if ffi.string(ext_now + base, ExtSize) ~= ffi.string(ext_out + base, ExtSize) then
      synth.op_ext(tg, op, ext_out + base)
    end
  end
  synth.display_changed()
end

-- At most once a main-loop pass, however fast a CC moves
local dirty = false
local function changed() dirty = true end
hooks.on("tick", function()
  if dirty then
    dirty = false
    apply()
  end
end)

local function keep(which)
  if not tg_ok() then return end
  local snap = snapshot(cfg.tg)
  if which == "a" then A = snap else B = snap end
  menu.message("Morph", "Kept as " .. which:upper(), name_of(snap))
end

local function set(key, v)
  cfg[key] = v
  if key == "cc" or key == "tg" or (key == "morph" and not B) then return end
  changed()
end

---------------------------------------------------------------------------
-- Controls

hooks.on("midi.cc", function(_, cc, value)
  if cfg.cc > 0 and cc == cfg.cc then
    set("morph", math.floor(value * 100 / 127 + 0.5))
    return true
  end
end)

actions.register("morph_a", function() keep("a") end)
actions.register("morph_b", function() keep("b") end)
actions.register("morph", function(amount, steps)
  if steps then
    set("morph", clamp(cfg.morph + steps * (amount or 1), 0, 100))
  elseif amount then
    set("morph", clamp(math.floor(amount), 0, 100))
  end
end)
actions.register("vary", function()
  set("seed", cfg.seed % 999 + 1)
  menu.message("Morph", "Seed", tostring(cfg.seed))
end)

---------------------------------------------------------------------------
-- The menu

local function item(name, key, min, max, format)
  return menu.value_item {
    name = name, min = min, max = max, format = format,
    get = function() return cfg[key] end,
    set = function(v) set(key, v) end,
  }
end

hooks.on("menu.build", function(menus)
  table.insert(menus.main, menu.submenu_item("Morph", {
    item("TG", "tg", 1, synth.tg_count()),
    menu.command_item { name = "Keep A", run = function() keep("a") end,
      format = function() return "A: " .. name_of(A) end },
    menu.command_item { name = "Keep B", run = function() keep("b") end,
      format = function() return "B: " .. name_of(B) end },
    item("Morph", "morph", 0, 100),
    item("Vary", "vary", 0, 100, function(v) return v .. "%" end),
    item("Seed", "seed", 1, 999),
    item("CC", "cc", 0, 119, function(v) return v == 0 and "Off" or tostring(v) end),
  }))
end)

---------------------------------------------------------------------------
-- Saved with the performance

local function hex(s) return util.hex(ffi.cast("const uint8_t *", s), #s) end
local function unhex(h, n)                      -- (spaces or none)
  if type(h) ~= "string" then return nil end
  h = h:gsub("%s+", "")
  if #h ~= 2 * n or h:find("[^%x]") then return nil end
  return (h:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end))
end
local function unsnap(t)
  if type(t) ~= "table" then return nil end
  local v, ext = unhex(t.v, VoiceSize), unhex(t.ext, 6 * ExtSize)
  return v and ext and { v = v, ext = ext } or nil
end

hooks.on("performance.save", function(_, extra)
  if not A then return end
  local saved = { a = { v = hex(A.v), ext = hex(A.ext) } }
  if B then saved.b = { v = hex(B.v), ext = hex(B.ext) } end
  for k, v in pairs(cfg) do saved[k] = v end
  extra.morph = saved
end)

hooks.on("performance.applied", function(perf)
  local saved = perf.scripts and perf.scripts.morph
  A, B = nil, nil
  cfg = { tg = 1, morph = 0, vary = 0, seed = 1, cc = cfg.cc }
  if type(saved) ~= "table" then return end
  A, B = unsnap(saved.a), unsnap(saved.b)
  local Range = { tg = { 1, synth.tg_count() }, morph = { 0, 100 }, vary = { 0, 100 },
      seed = { 1, 999 }, cc = { 0, 119 } }
  for k, r in pairs(Range) do
    if type(saved[k]) == "number" then cfg[k] = clamp(math.floor(saved[k]), r[1], r[2]) end
  end
  -- (the voice saved is already the one A, B and these make)
end)

