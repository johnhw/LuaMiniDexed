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
-- A morph wave has 2 to 8 such tables (M.MostTables), tables[i](p2), and goes
-- through them by its amount (p1, 0-99: 0 the first, 99 the last, two
-- neighbours mixed between; it follows velocity and the "opN.amount"
-- modulation, as a blend's, moving smoothly across each block).
--
-- Scripts add table waves: waves.define(name, harmonics [, params [, label]]),
-- and morph waves: waves.define_morph(name, tables [, param2 [, label]]), or
-- (name, a, b [, param2 [, label]]) of two (ids 64-127); they go when the
-- script does. An id the engine does not know, or a table wave whose table
-- cannot be made, plays a sine. For their tables:
--   waves.cycle(y)            the harmonics of the cycle y(t), t from 0 to 1:
--                             amps, phases
--   waves.pd(bend, knees)     phase distortion, as the CZ's: a table for each
--                             of knees, a cosine read at bend(phase, knee)
--                             (phase 0-1, bent to 0-1 or further)
--   waves.shape(curve, drives)   waveshaping: a table for each of drives,
--                             curve(x, drive) of the sine x (-1 to 1)

local util = require "util"
local log = util.logger("waves")
-- Hooks, native and voices are required where used: the host tools load
-- this module.

local M = {}

M.MaxHarmonics = 16             -- (more only alias: the 16th of C6 is 16.7 kHz)
M.MostTables = 8                -- a morph's (the engine's)
M.Fixed = { MaxHarmonics = true, MostTables = true }    -- (they size buffers: modules may not set them)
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
-- (from the sine through tables; fixed: they do not depend on p2)
local function morph(id, name, label, tables, fixed)
  local params = { { name = "amount", slot = 1, max = 99, default = 0, label = "Mix" } }
  if not fixed then
    params[2] = { name = "count", slot = 2, min = 1, max = M.MaxHarmonics, default = M.MaxHarmonics, label = "Count" }
  end
  table.insert(tables, 1, sine)
  add { id = id, name = name, label = label, harmonics = sine, params = params, tables = tables }
end
morph(20, "czsaw", "CZ Saw", { shape(function(k) return 1 / k end) })
morph(21, "czsquare", "CZ Square", { shape(function(k) return k % 2 == 1 and 1 / k or 0 end) })
morph(22, "czpulse", "CZ Pulse", { shape(function(k) return math.sin(math.pi * k / 4) / k end) })  -- (a quarter's duty)
morph(23, "czdouble", "CZ Dbl Sine", { function() return { 0.5, 1 } end }, true)

---------------------------------------------------------------------------
-- Tables from a cycle worked out: phase distortion and waveshaping. A
-- crossfade to a shape brings all its harmonics in at once; these bring the
-- higher ones in later, as the CZ's DCW does

local Points = 512              -- a cycle's (its 16 harmonics to about -60 dB of what folds)
local Silent = 1e-6             -- a harmonic below this, of the largest: none
local sines = nil               -- a sine's points

function M.cycle(y)
  if not sines then
    sines = {}
    for i = 0, Points - 1 do sines[i] = math.sin(2 * math.pi * i / Points) end
  end
  local ys, amps, phases, most = {}, {}, {}, 0
  for i = 0, Points - 1 do ys[i] = y(i / Points) end
  for k = 1, M.MaxHarmonics do
    local a, b, at = 0, 0, 0
    for i = 0, Points - 1 do
      a, b = a + ys[i] * sines[at], b + ys[i] * sines[(at + Points / 4) % Points]
      at = (at + k) % Points
    end
    amps[k], phases[k] = 2 / Points * math.sqrt(a * a + b * b), math.atan2(b, a)
    most = math.max(most, amps[k])
  end
  for k = 1, M.MaxHarmonics do
    if amps[k] < Silent * most then amps[k], phases[k] = 0, 0 end
  end
  return amps, phases
end

-- A morph's table of the cycle y: its first count harmonics (0: all), worked
-- out when it is first wanted
local function of_cycle(y)
  local amps, phases
  return function(count)
    if not amps then amps, phases = M.cycle(y) end
    if not count or count < 1 or count >= #amps then return amps, phases end
    local a, p = {}, {}
    for k = 1, count do a[k], p[k] = amps[k], phases[k] end
    return a, p
  end
end

-- (Read a quarter of a cycle on, so that an unbent phase is the sine, in step
-- with the other operators')
function M.pd(bend, knees)
  local tables = {}
  for i, knee in ipairs(knees) do
    tables[i] = of_cycle(function(t) return -math.cos(2 * math.pi * bend((t + 0.25) % 1, knee)) end)
  end
  return tables
end

function M.shape(curve, drives)
  local tables = {}
  for i, drive in ipairs(drives) do
    tables[i] = of_cycle(function(t) return curve(math.sin(2 * math.pi * t), drive) end)
  end
  return tables
end

-- 7 settings after the sine (whose knee is from), from the first to to, each a like ratio
-- more than the one before: evenly spaced to the ear, or nearly
local function ratios(from, to)
  local list = {}
  for i = 1, 7 do list[i] = from * (to / from) ^ (i / 7) end
  return list
end
-- The CZ's shapes (its exact functions were never published). The phase goes
-- through half a cycle, or a whole one, by the knee d, and then rests or
-- takes the rest slowly
local function half(p, d) return p < d and p / (2 * d) or 0.5 end
morph(24, "pdsaw", "PD Saw", M.pd(function(p, d)
  return p < d and p / (2 * d) or 0.5 + (p - d) / (2 * (1 - d))
end, ratios(0.5, 0.05)))
morph(25, "pdsquare", "PD Square", M.pd(function(p, d)
  return p < 0.5 and half(p, d) or 0.5 + half(p - 0.5, d)
end, ratios(0.5, 0.05)))
morph(26, "pdpulse", "PD Pulse", M.pd(function(p, d) return p < d and p / d or 1 end, ratios(1, 0.1)))
-- (a second cycle after the first, which grows in height as well as in width: at its
-- full height at once, 28 dB of harmonics came in over the first seventh of the
-- amount, where the other waves have 2 to 5. Its phase turns back before its half)
morph(27, "pddouble", "PD Dbl Sine", M.pd(function(p, d)
  if p < d then return p / d end
  local height = (2 * (1 - d)) ^ 2
  return 1 + math.acos(1 - height * (1 - math.cos(2 * math.pi * (p - d) / (1 - d)))) / (2 * math.pi)
end, ratios(1, 0.5)))
morph(28, "pdsawpulse", "PD SawPulse", M.pd(function(p, d)
  return p < 0.5 and p or 0.5 + half(p - 0.5, d)
end, ratios(0.5, 0.05)))
-- A sine driven into a curve: odd harmonics (a soft clip), even ones beside the
-- fundamental, and all of them, tilted less and less
morph(29, "wsodd", "WS Odd", M.shape(function(x, a)
  return (1 - math.exp(-2 * a * x)) / (1 + math.exp(-2 * a * x))        -- (tanh a x)
end, ratios(0.5, 12)))
morph(30, "wseven", "WS Even", M.shape(function(x, a)
  local even = (math.exp(a * (x - 1)) + math.exp(-a * (x + 1)) - 2 * math.exp(-a))
               / (1 + math.exp(-2 * a) - 2 * math.exp(-a))              -- (cosh a x - 1, 1 at the ends)
  return x + math.sqrt(a / 12) * even
end, ratios(0.5, 12)))
morph(31, "wstilt", "WS Tilt", M.shape(function(x, a) return math.exp(a * (x - 1)) end, ratios(0.25, 20)))
-- The fundamental and one harmonic that climbs from the 2nd to the 8th
do
  local tables = {}
  for k = 2, 8 do
    local amps = { 1 }
    for j = 2, k do amps[j] = j == k and 0.8 or 0 end
    tables[k - 1] = function() return amps end
  end
  morph(32, "wtscan", "WT Scan", tables, true)
end

M.Default = M.ById[0]

-- A wave by name or id, or nil
function M.find(x)
  if type(x) == "number" then return M.ById[x] end
  return M.ByName[x]
end

-- The highest id there is
-- The same, or the one that had this id or name and went with its script (nothing plays it: a
-- sine is heard), so that a voice on it is written with its name, and plays once it is back
local gone = {}                 -- [id] = it, until the id is another's
function M.known(x)
  local w = M.find(x)
  if w or type(x) == "number" then return w or gone[x] end
  for _, g in pairs(gone) do if g.name == x then return g end end
end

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
-- operator plays a sine, or the first of its morph's, and M.retry gives it its own once there
-- are slots (a performance's voices come a TG at a time, while the one before's still play);
-- if not, that is logged. M.MaxSlots, if set, uses
-- fewer of the engine's slots (the tests: to fill them all with the
-- operators of 8 TGs).

M.MaxSlots = nil
local keys, stamps, clock = {}, {}, 0   -- [slot] = its key, when last wanted
local loaded = nil
local function natives() loaded = loaded or require "native"; return loaded end

-- (i: which of a morph's tables; the sine most begin with is one for all)
local function key_of(w, p1, p2, i)
  if w.tables then
    if w.tables[i] == sine then return "sine" end
    return ("%d:%d:t%d:%d"):format(w.id, w.gen or 0, i, p2)
  end
  return ("%d:%d:%d:%d"):format(w.id, w.gen or 0, p1, p2)
end

-- [slot] = true for each slot an operator plays but (tg, op), and those of its own
local list_buf
local function played(tg, op)
  local native, out, own = natives(), {}, {}
  list_buf = list_buf or require("ffi").new("int8_t[?]", M.MostTables)
  for t = 1, native.md_tg_count() do
    for o = 1, 6 do
      local into = t == tg and o == op and own or out
      for i = 1, native.md_tg_op_tables_get(t, o, list_buf) do into[list_buf[i - 1]] = true end
    end
  end
  return out, own
end

local amps_buf, phases_buf
local warned = {}

-- Wave w's harmonics at p1, p2 (a morph's: its table i's, at p2) into
-- amps_buf and phases_buf: their count, or nil and why
local function harmonics(w, p1, p2, i)
  local ffi = require "ffi"
  amps_buf = amps_buf or ffi.new("float[?]", M.MaxHarmonics)
  phases_buf = phases_buf or ffi.new("float[?]", M.MaxHarmonics)
  local ok, amps, phases
  if w.tables then ok, amps, phases = pcall(w.tables[i], p2)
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
-- (tg, op); of a morph wave its table i's; or nil and why. use: which slots are
-- played (played's: { others', its own }), kept over the tables of one list;
-- keep: [slot] = true for its list's so far, not to take. The harmonics are
-- worked out before a slot is chosen, so a wave that has none takes no
-- slot's table away.
local Full = "every table slot is played"
local function table_slot(w, p1, p2, tg, op, i, use, keep)
  -- (a parameter the wave does not have is 0: an operator's leftover value
  -- from another wave would otherwise take a slot of its own for the same
  -- table)
  if not M.param(w, 1) then p1 = 0 end
  if not M.param(w, 2) then p2 = 0 end
  local key = key_of(w, p1, p2, i)
  clock = clock + 1
  for slot, k in pairs(keys) do
    if k == key then stamps[slot] = clock return slot end
  end
  local n, err = harmonics(w, p1, p2, i)
  if not n then return nil, err end
  local native = natives()
  if not use[1] then use[1], use[2] = played(tg, op) end
  local busy, own = use[1], use[2]
  local candidates = {}
  for slot = 1, math.min(native.md_wave_table_slots(), M.MaxSlots or math.huge) do
    if not busy[slot] and not keep[slot] then candidates[#candidates + 1] = slot end
  end
  -- never used first, then the longest unused
  table.sort(candidates, function(a, b) return (stamps[a] or -1) < (stamps[b] or -1) end)
  for _, slot in ipairs(candidates) do
    -- (its own, to be rewritten: it plays none until its new list is set)
    if own[slot] then
      native.md_tg_op_tables_set(tg, op, nil, 0)
      use[2] = {}
      own = use[2]
    end
    -- (refused, its table untouched: an operator plays the slot, that
    -- Lua did not know of)
    if native.md_wave_table(slot, amps_buf, phases_buf, n) ~= 0 then
      keys[slot], stamps[slot] = key, clock
      return slot
    end
  end
  return nil, Full
end

-- Sets the tables an operator plays from its extension (ExtSize bytes at
-- ext): its wave's, if that is a table wave; else none. dx7store.lua calls
-- this whenever it sets an extension. last: M.retry's, which says so if there is no room.
local assign_buf
local short, waiting = {}, false        -- [tg * 8 + op] = true: plays fewer tables than its wave has
function M.assign(tg, op, ext, last)
  short[tg * 8 + op] = nil
  local native, voices = natives(), require "voices"
  local w = M.ById[ext[voices.ExtWave]]
  if not (w and w.harmonics) then
    native.md_tg_op_tables_set(tg, op, nil, 0)
    if not last then M.freed() end
    return
  end
  assign_buf = assign_buf or require("ffi").new("int8_t[?]", M.MostTables)
  local p1, p2 = ext[voices.ExtP1], ext[voices.ExtP2]
  local count, n, err = w.tables and #w.tables or 1, 0, nil
  local use, keep = {}, {}
  for i = 1, count do
    local slot
    slot, err = table_slot(w, p1, p2, tg, op, i, use, keep)
    if not slot then break end          -- (a morph goes through those there are)
    assign_buf[n], keep[slot] = slot, true
    n = n + 1
  end
  native.md_tg_op_tables_set(tg, op, assign_buf, n)
  if err == Full then short[tg * 8 + op] = true end
  if not last then M.freed() end
  if not err or err == Full and not last then return end
  if n > 0 then err = ("its first %d of %d tables: %s"):format(n, count, err) end
  if not warned[err] then
    warned[err] = true
    log.warn(n > 0 and "TG%d OP%d plays %s" or "TG%d OP%d plays a sine: %s", tg, op, err)
  end
end

-- What the operators play has changed, so slots may be free: those that came short are given
-- theirs, M.RetryMs later (a knob turned meanwhile: once)
M.RetryMs = 20
function M.freed()
  if waiting or next(short) == nil then return end
  waiting = true
  local task = require("sched").after(M.RetryMs, M.retry)
  task.keep, task.owner = true, nil             -- (MiniDexed's own, whosever voice it was)
end
function M.retry()
  waiting = false
  local native, ext = natives(), require("ffi").new("uint8_t[?]", require("voices").ExtSize)
  local list = {}
  for k in pairs(short) do list[#list + 1] = k end
  table.sort(list)
  for _, k in ipairs(list) do
    local tg, op = math.floor(k / 8), k % 8
    native.md_tg_op_ext_get(tg, op, ext)        -- (all 0, no wave: a TG that has another synth now)
    M.assign(tg, op, ext, true)
    if short[k] then break end          -- (no room yet: nor for the others)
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
function M.define(name, harmonics, params, label, tables)
  params = params or {}
  local old, err = definition(name, harmonics, params, tables ~= nil)
  if err then return nil, err end
  local given = params
  params = {}           -- (copies: the caller's tables are left as they are)
  for i, p in ipairs(given) do
    params[i] = { name = p.name, slot = p.slot, min = p.min, max = p.max,
            default = p.default or p.min or 0, label = p.label or p.name }
  end
  local id = old and old.id
  if not id then
    local was = M.known(name)           -- (its own again; else one that nobody had, if there is one)
    id = was and was.id
    for i = M.FirstScript, M.LastScript do
      if not id and not M.ById[i] and not gone[i] then id = i end
    end
    for i = M.FirstScript, M.LastScript do
      if not id and not M.ById[i] then id = i end
    end
    if not id then return nil, "no wave id free" end
  end
  changed()
  -- (gen: never one a wave of this id had before, even one released since,
  -- whose tables are still in the cache: key_of)
  local w = { id = id, name = name, label = label or name, params = params, harmonics = harmonics,
        tables = tables, gen = M.generation,
        owner = require("hooks").owner_now() or (old and old.owner) }
  -- (another script's, back when this one goes; not its own from before)
  w.replaced = w.owner and util.unstack(old, w.owner)
  if old then
    for i, x in ipairs(M.List) do if x == old then M.List[i] = w end end
  else
    M.List[#M.List + 1] = w
  end
  M.ById[id], M.ByName[name], gone[id] = w, w, nil
  reassign { [id] = true }
  return id
end

-- Defines (or defines again) a morph wave: from the first table through the
-- others to the last as the amount (p1, 0-99, "Mix") rises. tables: 2 to
-- M.MostTables, each a list of harmonics' amplitudes, or a function(p2) -> amps
-- [, phases] (as define's, at most M.MaxHarmonics; M.pd and M.shape make such
-- lists); param2: p2's parameter ({ name = , max = , ... }, as define's;
-- default: none, p2 0); label: as define's. Of two tables a and b also
-- define_morph(name, a, b, param2, label). Returns its id, or nil and an error.
function M.define_morph(name, tables, param2, label, more)
  local of_list = type(tables) == "table" and (type(tables[1]) == "table" or type(tables[1]) == "function")
  local given = tables
  if not of_list then given, param2, label = { tables, param2 }, label, more end
  if #given < 2 or #given > M.MostTables then
    return nil, ("%s: a morph has 2 to %d tables"):format(tostring(name), M.MostTables)
  end
  local fns = {}
  for i, x in ipairs(given) do
    if type(x) == "table" then
      local copy = {}
      for k, v in ipairs(x) do copy[k] = v end
      fns[i] = function() return copy end
    elseif type(x) == "function" then
      fns[i] = x
    else
      return nil, ("%s: table %d: a list of amplitudes, or a function"):format(tostring(name), i)
    end
  end
  local params = { { name = "amount", slot = 1, max = 99, default = 0, label = "Mix" } }
  if param2 ~= nil then
    if type(param2) ~= "table" then return nil, tostring(name) .. ": param2: a parameter's table" end
    local p = {}
    for k, v in pairs(param2) do p[k] = v end
    p.slot = 2
    params[2] = p
  end
  return M.define(name, fns[1], params, label, fns)
end

-- A script's waves go with it (scripts.unload: hooks.release), and what one took the place
-- of is back; operators on a wave that is gone play a sine
function M.release(owner)
  local ids = {}
  for i = #M.List, 1, -1 do
    local w = M.List[i]
    local top = util.unstack(w, owner)
    if top ~= w then
      if top then M.List[i] = top else table.remove(M.List, i) end
      changed()
      M.ById[w.id], M.ByName[w.name] = top, top
      gone[w.id] = not top and w or nil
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
