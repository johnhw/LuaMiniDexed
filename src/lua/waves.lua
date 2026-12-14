-- waves.lua: the operators' waves, and the TX81Z's frequencies
-- (notes/waveforms-plan.md).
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
-- Scripts add table waves: waves.define(name, harmonics [, params [, label]])
-- (ids 64-127); they go when the script does. An id the engine does not
-- know, or a table wave whose table cannot be made, plays a sine.

local M = {}

M.MaxHarmonics = 16		-- (more only alias: the 16th of C6 is 16.7 kHz)
M.FirstTable = 16		-- the first table wave's id (the engine's)
M.FirstScript, M.LastScript = 64, 127

M.List = {}			-- the waves, in id order
M.ById, M.ByName = {}, {}

local function add(w)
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
local function series(first, step, k0)	-- harmonics first, first + step, ... with r^((k - k0) / step)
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
-- operator plays a sine, and that is logged.

local keys, stamps, clock = {}, {}, 0	-- [slot] = its key, when last wanted
local N_ = nil
local function natives() N_ = N_ or require "native"; return N_ end

local function key_of(w, p1, p2) return ("%d:%d:%d:%d"):format(w.id, w.gen or 0, p1, p2) end

-- [slot] = true for each slot an operator plays, but (tg, op)'s own
local function played(tg, op)
	local N, out = natives(), {}
	for t = 1, N.md_tg_count() do
		for o = 1, 6 do
			local slot = N.md_op_table_get(t, o)
			if slot >= 0 and not (t == tg and o == op) then out[slot] = true end
		end
	end
	return out
end

local amps_buf, phases_buf
local warned = {}

-- Wave w's harmonics at p1, p2 into amps_buf and phases_buf: their
-- count, or nil and why
local function harmonics(w, p1, p2)
	local ffi = require "ffi"
	amps_buf = amps_buf or ffi.new("float[?]", M.MaxHarmonics)
	phases_buf = phases_buf or ffi.new("float[?]", M.MaxHarmonics)
	local ok, amps, phases = pcall(w.harmonics, p1, p2)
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
-- (tg, op); or nil and why. The harmonics are worked out before a slot
-- is chosen, so a wave that has none takes no slot's table away.
function M.table_slot(w, p1, p2, tg, op)
	local key = key_of(w, p1, p2)
	clock = clock + 1
	for slot, k in pairs(keys) do
		if k == key then stamps[slot] = clock return slot end
	end
	local n, err = harmonics(w, p1, p2)
	if not n then return nil, err end
	local N = natives()
	local busy, own = played(tg, op), tg and N.md_op_table_get(tg, op) or -1
	local candidates = {}
	for slot = 0, N.md_wave_table_slots() - 1 do
		if not busy[slot] then candidates[#candidates + 1] = slot end
	end
	-- never used first, then the longest unused
	table.sort(candidates, function(a, b) return (stamps[a] or -1) < (stamps[b] or -1) end)
	for _, slot in ipairs(candidates) do
		if slot == own then N.md_op_table(tg, op, -1) end	-- (its own, to be rewritten)
		-- (refused, its table untouched: an operator plays the slot, that
		-- Lua did not know of)
		if N.md_wave_table(slot, amps_buf, phases_buf, n) ~= 0 then
			keys[slot], stamps[slot] = key, clock
			return slot
		end
	end
	return nil, "every table slot is played"
end

-- Sets the table an operator plays from its extension (ExtSize bytes at
-- ext): its wave's, if that is a table wave; else none. synth.lua calls
-- this whenever it sets an extension.
function M.assign(tg, op, ext)
	local N = natives()
	local w = M.ById[ext[0]]
	if not (w and w.harmonics) then
		N.md_op_table(tg, op, -1)
		return
	end
	local slot, err = M.table_slot(w, ext[1], ext[2], tg, op)
	N.md_op_table(tg, op, slot or -1)
	if not slot and not warned[err] then
		warned[err] = true
		print(("waves: TG%d OP%d plays a sine: %s"):format(tg, op, err))
	end
end

-- Assigns again every operator on a wave in ids ([id] = true): after a
-- wave is defined again or released
local function reassign(ids)
	local ffi, N = require "ffi", natives()
	local ext = ffi.new("uint8_t[?]", require("voices").ExtSize)
	for t = 1, N.md_tg_count() do
		for o = 1, 6 do
			N.md_op_ext_get(t, o, ext)
			if ids[ext[0]] then M.assign(t, o, ext) end
		end
	end
end

-- The table slots: { [slot] = key } (for the tests)
function M.table_keys() return keys end

---------------------------------------------------------------------------
-- Scripts' waves

-- Defines (or defines again) a table wave: harmonics(p1, p2) -> amps
-- [, phases] (as the built-in ones; at most M.MaxHarmonics), params as a
-- wave's (default: none), label for the menus (default: the name). It
-- belongs to the script loading (hooks.owner_now), and goes with it.
-- Returns its id, or nil and an error.
function M.define(name, harmonics, params, label)
	if type(name) ~= "string" or not name:match("^[%w_]+$") then
		return nil, "a wave's name is letters, digits and _"
	end
	if type(harmonics) ~= "function" then return nil, "harmonics: a function" end
	local old = M.ByName[name]
	if old and old.id < M.FirstScript then return nil, name .. ": a built-in wave" end
	params = params or {}
	for _, p in ipairs(params) do
		if type(p.name) ~= "string" or (p.slot ~= 1 and p.slot ~= 2) or type(p.max) ~= "number"
		   or p.max > 99 or (p.min or 0) < 0 or (p.min or 0) > p.max then
			return nil, name .. ": a parameter is { name = , slot = 1 or 2, min = , max = (99 at most), default = }"
		end
		p.default = p.default or p.min or 0
		p.label = p.label or p.name
	end
	local id = old and old.id
	if not id then
		for i = M.FirstScript, M.LastScript do
			if not M.ById[i] then id = i break end
		end
		if not id then return nil, "no wave id free" end
	end
	local w = { id = id, name = name, label = label or name, params = params, harmonics = harmonics,
		    gen = (old and old.gen or 0) + 1,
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

-- A script's waves go with it (scripts.unload: hooks.release); operators
-- on them play a sine
function M.release(owner)
	local ids = {}
	for i = #M.List, 1, -1 do
		local w = M.List[i]
		if w.owner ~= nil and w.owner == owner then
			table.remove(M.List, i)
			M.ById[w.id], M.ByName[w.name] = nil, nil
			ids[w.id] = true
		end
	end
	if next(ids) then reassign(ids) end
end

-- Every parameter name of every wave (a voice table's operator may have
-- them): [name] = true
function M.param_names()
	local out = {}
	for _, w in ipairs(M.List) do
		for _, p in ipairs(w.params) do out[p.name] = true end
	end
	return out
end

---------------------------------------------------------------------------
-- The TX81Z's frequencies (as Synth_Dexed's tx81z_freq computes them:
-- src/patches/synth-dexed-tx81z.diff). Coarse c (0-63) is a multiple
-- (Mul[c], 0 meaning 0.5) times the YM2151's detune 2 (DT2[c]: 0, +600,
-- +781, +950 cents); FINE (0-15) adds sixteenths, 0-7 for the 0.5s.

M.Mul = { [0] = 0,0,0,0,1,1,1,1,2,2,3,2,2,4,3,3,5,3,4,6,4,4,7,5,5,8,6,5,9,6,7,10,6,7,
	11,8,12,7,8,9,13,8,14,9,10,15,11,9,10,12,11,10,13,12,11,14,13,12,15,14,13,15,14,15 }
M.DT2 = { [0] = 0,1,2,3,0,1,2,3,0,1,0,2,3,0,1,2,0,3,1,0,2,3,0,1,2,0,1,3,0,2,1,0,3,2,0,1,
	0,3,2,1,0,3,0,2,1,0,1,3,2,1,2,3,1,2,3,1,2,3,1,2,3,2,3,3 }
local DT2Cents = { [0] = 0, 600, 781, 950 }

local function sixteenths(coarse, fine)
	local m = M.Mul[coarse] or 0
	if m == 0 then return 8 + math.min(fine, 7) end
	return m * 16 + fine
end

-- The ratio of coarse and FINE (0.50 to about 27.59; coarse alone to
-- about 25.97, the TX81Z's 25.95)
function M.tx81z_ratio(coarse, fine)
	return sixteenths(coarse, fine) / 16 * 2 ^ (DT2Cents[M.DT2[coarse] or 0] / 1200)
end

-- The fixed frequency (Hz) of coarse, FINE and range (8 to 32640)
function M.tx81z_hz(coarse, fine, range)
	return sixteenths(coarse, fine) * 2 ^ range
end

-- The DX7's mode, coarse and fine nearest a ratio (mode 0) or a fixed
-- frequency in Hz (mode 1): what a voice keeps in its 156 bytes for an
-- operator on the TX81Z's frequencies, so that it plays near its pitch
-- without its extension
function M.nearest_dx7(mode, x)
	if mode ~= 0 then			-- 10 ^ (coarse % 4 + fine / 100) Hz
		local k = math.floor(math.log10(x) * 100 + 0.5)
		k = math.max(0, math.min(399, k))
		return mode, math.floor(k / 100), k % 100
	end
	-- (coarse 0: 0.5) x (1 + fine / 100): for each coarse, the fine
	-- nearest in log, either side of x / coarse
	local target, best, bc, bf = math.log(x), math.huge, 0, 0
	for c = 0, 31 do
		local base = c == 0 and 0.5 or c
		local f0 = math.max(0, math.min(99, math.floor((x / base - 1) * 100)))
		for f = f0, math.min(99, f0 + 1) do
			local d = math.abs(math.log(base * (1 + f / 100)) - target)
			if d < best then best, bc, bf = d, c, f end
		end
	end
	return mode, bc, bf
end

local ok, hooks = pcall(require, "hooks")	-- (not on the host's tools)
if ok then hooks.on_release("waves", M.release) end

return M
