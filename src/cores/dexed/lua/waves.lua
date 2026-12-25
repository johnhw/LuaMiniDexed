-- waves.lua: the operators' waves (notes/waves.md). The TX81Z's
-- frequencies are tx81z.lua's.
--
-- An operator's wave is kept in its extension (voices.ExtFields) as an id;
-- Lua files name it ("W5"). Each wave has an id that is never reused,
-- a name, a label for the menus, and its parameters, kept in the
-- extension's p1 and p2:
--
--   { id = 4, name = "W5", label = "W5", params = { { name = , slot = 1|2,
--     min = (default 0), max = , default = , label = }, ... } }
--
-- A table wave (16 and up) also has harmonics(p1, p2) -> amps [, phases]:
-- the amplitudes (and phases, radians) of harmonics 1, 2, ... (at most
-- M.MaxHarmonics), which the engine makes into a table (md_wave_table) of
-- peak 1. Tables are kept in the engine's slots, shared by every operator
-- with the same wave and parameters (M.assign).
--
-- A morph wave (morph = true) has two such tables, harmonics(p2) and
-- harmonics2(p2), and plays them mixed by its amount (p1, 0-99: 0 the
-- first, 99 the second; it follows velocity and the "opN.amount"
-- modulation, as a blend's, moving smoothly across each block).
--
-- Scripts add table waves: waves.define(name, harmonics [, params [, label]]),
-- and morph waves: waves.define_morph(name, a, b [, param2 [, label]])
-- (ids 64-127); they go when the script does. An id the engine does not
-- know, or a table wave whose table cannot be made, plays a sine.

local log = require("util").logger("waves")
-- Hooks, native and voices are required where used: the host tools load
-- this module.

local M = {}

M.MaxHarmonics = 16             -- (more only alias: the 16th of C6 is 16.7 kHz)
M.Fixed = { MaxHarmonics = true }       -- (it sizes buffers: modules may not set it)
M.FirstTable = 16               -- the first table wave's id (the engine's)
M.FirstScript, M.LastScript = 64, 127

M.List = {}                     -- the waves, in id order
M.ById, M.ByName = {}, {}
local names                     -- M.param_names(), until the list changes
M.generation = 0                -- one more each time the list changes (for caches)
local function changed() names = nil; M.generation = M.generation + 1 end

local function add(w)
  changed()
  w.params = w.params or {}
  M.List[#M.List + 1] = w
  M.ById[w.id], M.ByName[w.name] = w, w
end

-- The TX81Z's W1-W8: shaped sines (every engine), W1 the sine
for k = 1, 8 do add { id = k - 1, name = "W" .. k, label = "W" .. k } end

-- The blends (msfa only; a sine on the other engines): the sine plus
-- harmonics 2 and 3 by the amount a (0-99, as 0 to 1), scaled to the
-- sine's peak. The amount follows velocity (amount_velocity), then any
-- modulation (the "opN.amount" curve targets; synth.amount_offset).
--   even  sin p + a sin 2p          odd  sin p + a sin 3p
--   rich  sin p + a sin 2p + a^2 sin 3p
local function amount() return { { name = "amount", slot = 1, max = 99, default = 99, label = "Amount" } } end
add { id = 8, name = "even", label = "Even", params = amount() }
add { id = 9, name = "odd", label = "Odd", params = amount() }
add { id = 10, name = "rich", label = "Rich", params = amount() }

-- The noise (msfa only; a sine on the other engines): a band of noise
-- around the operator's frequency, mixed with the sine by the amount (0:
-- the sine, 99: the band alone; as a blend's, it follows velocity and
-- modulation). The width (0-99) sets the band's: about 4% of the
-- frequency at 0 (a breathy whistle), doubling every 9, to a hiss at 99.
-- Each note's noise is its own.
local noise = amount()
noise[2] = { name = "width", slot = 2, max = 99, default = 30, label = "Width" }
add { id = 11, name = "noise", label = "Noise", params = noise }

-- The built-in table waves (msfa only; a sine on the other engines):
-- series of harmonics up to the count (the highest harmonic, 1-16), each
-- a slope r (0-99, as 0 to 1) less than the last of its series; and res,
-- a resonance: harmonics 1-16 shaped as a bell around the centre (1-16),
-- its width in tenths of a harmonic.
local function slope() return { name = "slope", slot = 1, max = 99, default = 50, label = "Slope" } end
local function count() return { name = "count", slot = 2, min = 1, max = M.MaxHarmonics, default = 8, label = "Count" } end
local function series(first, step, k0)  -- harmonics first, first + step, ... with r^((k - k0) / step)
  return function(p1, p2)
    local r, n, amps = p1 / 99, math.max(1, math.min(p2, M.MaxHarmonics)), {}
    for k = 1, n do amps[k] = 0 end
    amps[1] = 1
    for k = first, n, step do amps[k] = r ^ ((k - k0) / step) end
    return amps
  end
end
add { id = 16, name = "all", label = "All", params = { slope(), count() }, harmonics = series(1, 1, 1) }
add { id = 17, name = "odds", label = "Odd Ser", params = { slope(), count() }, harmonics = series(1, 2, 1) }
add { id = 18, name = "evens", label = "Even Ser", params = { slope(), count() }, harmonics = series(2, 2, 0) }
add { id = 19, name = "res", label = "Res",
      params = { { name = "centre", slot = 1, min = 1, max = M.MaxHarmonics, default = 4, label = "Centre" },
     { name = "width", slot = 2, min = 1, max = 99, default = 20, label = "Width" } },
      harmonics = function(p1, p2)
  local c, w, amps = math.max(1, p1), math.max(1, p2) / 10, {}
  for k = 1, M.MaxHarmonics do amps[k] = math.exp(-((k - c) / w) ^ 2) end
  return amps
end }

-- The built-in morph waves, styled after the CZ-101's: from the sine to a
-- shape as the amount rises (the CZ's DCW). p2: the shape's harmonics
-- (1-16; the double sine: 2, and no p2). Their own (the CZ's are phase
-- distortion, not two tables).
local function shape(f)                 -- harmonics k = 1..n: f(k)
  return function(p2)
    local amps = {}
    for k = 1, math.max(1, math.min(p2, M.MaxHarmonics)) do amps[k] = f(k) end
    return amps
  end
end
local function sine() return { 1 } end
local function morph(id, name, label, b, fixed)  -- fixed: b is a list, and there is no p2
  local params = { { name = "amount", slot = 1, max = 99, default = 0, label = "Mix" } }
  if not fixed then
    params[2] = { name = "count", slot = 2, min = 1, max = M.MaxHarmonics, default = M.MaxHarmonics, label = "Count" }
  end
  add { id = id, name = name, label = label, morph = true, harmonics = sine, params = params,
        harmonics2 = fixed and function() return b end or shape(b) }
end
morph(20, "czsaw", "CZ Saw", function(k) return 1 / k end)
morph(21, "czsquare", "CZ Square", function(k) return k % 2 == 1 and 1 / k or 0 end)
morph(22, "czpulse", "CZ Pulse", function(k) return math.sin(math.pi * k / 4) / k end)  -- (a quarter's duty)
morph(23, "czdouble", "CZ Dbl Sine", { 0.5, 1 }, true)

M.Default = M.ById[0]

-- A wave by name or id, or nil
function M.find(x)
  if type(x) == "number" then return M.ById[x] end
  return M.ByName[x]
end

-- The highest id there is
function M.max_id()
  local hi = 0
  for _, w in ipairs(M.List) do if w.id > hi then hi = w.id end end
  return hi
end

-- A wave's place in M.List (the menus step through it), and back
function M.index_of(id)
  for i, w in ipairs(M.List) do if w.id == id then return i end end
  return nil
end

-- A wave's parameter in slot 1 or 2, or nil
function M.param(w, slot)
  for _, p in ipairs(w and w.params or {}) do if p.slot == slot then return p end end
  return nil
end

---------------------------------------------------------------------------
-- The table cache: the engine's slots (md_wave_table_slots), each holding
-- the table of a wave and its parameters, its key. An operator on a table
-- wave gets the slot with its key, else one built: a slot never used, else
-- the one unused longest that no operator plays (the engine refuses to
-- rewrite one that is played: md_wave_table). With every slot played, the
-- operator plays a sine, and that is logged. M.MaxSlots, if set, uses
-- fewer of the engine's slots (the tests: to fill them all with the
-- operators of 8 TGs).

M.MaxSlots = nil
local keys, stamps, clock = {}, {}, 0   -- [slot] = its key, when last wanted
local loaded = nil
local function natives() loaded = loaded or require "native"; return loaded end

local function key_of(w, p1, p2, second)
  if w.morph then return ("%d:%d:%s:%d"):format(w.id, w.gen or 0, second and "b" or "a", p2) end
  return ("%d:%d:%d:%d"):format(w.id, w.gen or 0, p1, p2)
end

-- [slot] = true for each slot an operator plays (either table), but
-- (tg, op)'s own
local function played(tg, op)
  local native, out = natives(), {}
  for t = 1, native.md_tg_count() do
    for o = 1, 6 do
      if not (t == tg and o == op) then
        local a, b = native.md_tg_op_table_get(t, o), native.md_tg_op_table2_get(t, o)
        if a > 0 then out[a] = true end
        if b > 0 then out[b] = true end
      end
    end
  end
  return out
end

local amps_buf, phases_buf
local warned = {}

-- Wave w's harmonics at p1, p2 (a morph's: its first or second table's,
-- at p2) into amps_buf and phases_buf: their count, or nil and why
local function harmonics(w, p1, p2, second)
  local ffi = require "ffi"
  amps_buf = amps_buf or ffi.new("float[?]", M.MaxHarmonics)
  phases_buf = phases_buf or ffi.new("float[?]", M.MaxHarmonics)
  local ok, amps, phases
  if w.morph then ok, amps, phases = pcall(second and w.harmonics2 or w.harmonics, p2)
  else ok, amps, phases = pcall(w.harmonics, p1, p2) end
  if not ok or type(amps) ~= "table" then
    return nil, ("%s: harmonics: %s"):format(w.name, ok and "not a table" or tostring(amps))
  end
  local n, any = math.min(#amps, M.MaxHarmonics), false
  for k = 1, n do
    local a, ph = tonumber(amps[k]), phases and tonumber(phases[k]) or 0
    if not a or a ~= a or math.abs(a) == math.huge or not ph or ph ~= ph then
      return nil, ("%s: harmonics: harmonic %d is not a number"):format(w.name, k)
    end
    amps_buf[k - 1], phases_buf[k - 1] = a, ph
    any = any or a ~= 0
  end
  if not any then return nil, ("%s: harmonics: none, or all silent"):format(w.name) end
  return n
end

-- The slot with the table of wave w at p1, p2 (built if need be), for
-- (tg, op); a morph wave's first table, or with second, its second; or nil
-- and why. keep: a slot not to take (the morph's first table, for its
-- second). The harmonics are worked out before a slot is chosen, so a
-- wave that has none takes no slot's table away.
function M.table_slot(w, p1, p2, tg, op, second, keep)
  -- (a parameter the wave does not have is 0: an operator's leftover value
  -- from another wave would otherwise take a slot of its own for the same
  -- table)
  if not M.param(w, 1) then p1 = 0 end
  if not M.param(w, 2) then p2 = 0 end
  local key = key_of(w, p1, p2, second)
  clock = clock + 1
  for slot, k in pairs(keys) do
    if k == key then stamps[slot] = clock return slot end
  end
  local n, err = harmonics(w, p1, p2, second)
  if not n then return nil, err end
  local native = natives()
  local busy = played(tg, op)
  local own = tg and native.md_tg_op_table_get(tg, op) or 0
  local own2 = tg and native.md_tg_op_table2_get(tg, op) or 0
  local candidates = {}
  for slot = 1, math.min(native.md_wave_table_slots(), M.MaxSlots or math.huge) do
    if not busy[slot] and slot ~= keep then candidates[#candidates + 1] = slot end
  end
  -- never used first, then the longest unused
  table.sort(candidates, function(a, b) return (stamps[a] or -1) < (stamps[b] or -1) end)
  for _, slot in ipairs(candidates) do
    -- (its own, to be rewritten)
    if slot == own then native.md_tg_op_table_set(tg, op, 0) end
    if slot == own2 then native.md_tg_op_table2_set(tg, op, 0) end
    -- (refused, its table untouched: an operator plays the slot, that
    -- Lua did not know of)
    if native.md_wave_table(slot, amps_buf, phases_buf, n) ~= 0 then
      keys[slot], stamps[slot] = key, clock
      return slot
    end
  end
  return nil, "every table slot is played"
end

-- Sets the table an operator plays from its extension (ExtSize bytes at
-- ext): its wave's, if that is a table wave; else none. dx7store.lua calls
-- this whenever it sets an extension.
function M.assign(tg, op, ext)
  local native, voices = natives(), require "voices"
  local w = M.ById[ext[voices.ExtWave]]
  if not (w and w.harmonics) then
    native.md_tg_op_table_set(tg, op, 0)
    native.md_tg_op_table2_set(tg, op, 0)
    return
  end
  local p1, p2 = ext[voices.ExtP1], ext[voices.ExtP2]
  local slot, err = M.table_slot(w, p1, p2, tg, op)
  native.md_tg_op_table_set(tg, op, slot or 0)
  local slot2 = 0
  if w.morph and slot then
    -- (a second table that cannot be made: the first alone)
    local s2, err2 = M.table_slot(w, p1, p2, tg, op, true, slot)
    slot2, err = s2 or 0, err2 and ("its first table alone: " .. err2)
  end
  native.md_tg_op_table2_set(tg, op, slot2)
  if err and not warned[err] then
    warned[err] = true
    log.warn(slot and "TG%d OP%d plays %s" or "TG%d OP%d plays a sine: %s", tg, op, err)
  end
end

-- Assigns again every operator on a wave in ids ([id] = true): after a
-- wave is defined again or released
local function reassign(ids)
  local ffi, native, voices = require "ffi", natives(), require "voices"
  local ext = ffi.new("uint8_t[?]", voices.ExtSize)
  for t = 1, native.md_tg_count() do
    for o = 1, 6 do
      native.md_tg_op_ext_get(t, o, ext)
      if ids[ext[voices.ExtWave]] then M.assign(t, o, ext) end
    end
  end
end

-- The table slots: { [slot] = key } (for the tests)
function M.table_keys() return keys end

---------------------------------------------------------------------------
-- Scripts' waves

-- A name an operator's table in a voice already has (patch.lua): a wave's
-- parameter of that name would make every other wave's operator with the
-- field an error
local Lists = { rates = true, levels = true, tx81z = true }
local function voice_field(name)
  local voices = require "voices"
  local f = voices.VoiceField[name]
  return Lists[name] or voices.OpField[name] or (f and f.ext)
end

-- The arguments of define (a table wave), or of define_morph with morph
-- set (a and b as functions); else nil and an error
local function definition(name, harmonics, params, morph)
  if type(name) ~= "string" or not name:match("^[%w_]+$") then
    return nil, "a wave's name is letters, digits and _"
  end
  if type(harmonics) ~= "function" then return nil, "harmonics: a function" end
  local old = M.ByName[name]
  if old and old.id < M.FirstScript then return nil, name .. ": a built-in wave" end
  for _, p in ipairs(params) do
    if type(p.name) ~= "string" or (p.slot ~= 1 and p.slot ~= 2) or type(p.max) ~= "number"
       or p.max > 99 or (p.min or 0) < 0 or (p.min or 0) > p.max then
      return nil, name .. ": a parameter is { name = , slot = 1 or 2, min = , max = (99 at most), default = }"
    end
    if voice_field(p.name) then
      return nil, ("%s: parameter %s: a voice's operator has a field of that name"):format(name, p.name)
    end
    if morph and p.slot == 1 and p.name ~= "amount" then
      return nil, name .. ": a morph wave's slot 1 is its amount (the mix)"
    end
    local d = p.default or p.min or 0
    if type(d) ~= "number" or d % 1 ~= 0 or d < (p.min or 0) or d > p.max then
      return nil, ("%s: parameter %s: its default is a whole number from min to max"):format(name, p.name)
    end
  end
  return old
end

-- Defines (or defines again) a table wave: harmonics(p1, p2) -> amps
-- [, phases] (as the built-in ones; at most M.MaxHarmonics), params as a
-- wave's (default: none), label for the menus (default: the name). It
-- belongs to the script loading (hooks.owner_now), and goes with it.
-- Returns its id, or nil and an error.
function M.define(name, harmonics, params, label, harmonics2)
  params = params or {}
  local old, err = definition(name, harmonics, params, harmonics2 ~= nil)
  if err then return nil, err end
  local given = params
  params = {}           -- (copies: the caller's tables are left as they are)
  for i, p in ipairs(given) do
    params[i] = { name = p.name, slot = p.slot, min = p.min, max = p.max,
            default = p.default or p.min or 0, label = p.label or p.name }
  end
  local id = old and old.id
  if not id then
    for i = M.FirstScript, M.LastScript do
      if not M.ById[i] then id = i break end
    end
    if not id then return nil, "no wave id free" end
  end
  changed()
  -- (gen: never one a wave of this id had before, even one released since,
  -- whose tables are still in the cache: key_of)
  local w = { id = id, name = name, label = label or name, params = params, harmonics = harmonics,
        harmonics2 = harmonics2, morph = harmonics2 ~= nil or nil, gen = M.generation,
        owner = require("hooks").owner_now() or (old and old.owner) }
  if old then
    for i, x in ipairs(M.List) do if x == old then M.List[i] = w end end
  else
    M.List[#M.List + 1] = w
  end
  M.ById[id], M.ByName[name] = w, w
  reassign { [id] = true }
  return id
end

-- Defines (or defines again) a morph wave: from table a to table b as the
-- amount (p1, 0-99, "Mix") rises. a and b: each a list of harmonics'
-- amplitudes, or a function(p2) -> amps [, phases] (as define's, at most
-- M.MaxHarmonics); param2: p2's parameter ({ name = , max = , ... }, as
-- define's; default: none, p2 0); label: as define's. Returns its id, or
-- nil and an error.
function M.define_morph(name, a, b, param2, label)
  local function fn(x, which)
    if type(x) == "function" then return x end
    if type(x) ~= "table" then return nil, ("%s: %s: a list of amplitudes, or a function"):format(tostring(name), which) end
    local copy = {}
    for k, v in ipairs(x) do copy[k] = v end
    return function() return copy end
  end
  local fa, ea = fn(a, "a")
  if not fa then return nil, ea end
  local fb, eb = fn(b, "b")
  if not fb then return nil, eb end
  local params = { { name = "amount", slot = 1, max = 99, default = 0, label = "Mix" } }
  if param2 ~= nil then
    if type(param2) ~= "table" then return nil, tostring(name) .. ": param2: a parameter's table" end
    local p = {}
    for k, v in pairs(param2) do p[k] = v end
    p.slot = 2
    params[2] = p
  end
  return M.define(name, fa, params, label, fb)
end

-- A script's waves go with it (scripts.unload: hooks.release); operators
-- on them play a sine
function M.release(owner)
  local ids = {}
  for i = #M.List, 1, -1 do
    local w = M.List[i]
    if w.owner ~= nil and w.owner == owner then
      table.remove(M.List, i)
      changed()
      M.ById[w.id], M.ByName[w.name] = nil, nil
      ids[w.id] = true
    end
  end
  if next(ids) then reassign(ids) end
end

-- Every parameter name of every wave (a voice table's operator may have
-- them): [name] = true
function M.param_names()                        -- (the caller must not change it)
  if names then return names end
  names = {}
  for _, w in ipairs(M.List) do
    for _, p in ipairs(w.params) do names[p.name] = true end
  end
  return names
end

local ok, hooks = pcall(require, "hooks")       -- (not on the host's tools)
if ok then hooks.on_release("waves", M.release) end

return M
