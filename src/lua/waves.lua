-- waves.lua: the operators' waves, and the TX81Z's frequencies
-- (notes/waveforms-plan.md).
--
-- An operator's wave is kept in its extension (voices.ExtFields) as an id;
-- Lua files name it ("W5"). Each wave has an id that is never reused,
-- a name, a label for the menus, and its parameters, kept in the
-- extension's p1 and p2:
--
--   { id = 4, name = "W5", label = "W5", params = { { name = , slot = 1|2,
--     max = , default = , label = }, ... } }
--
-- An id the engine does not know plays a sine.

local M = {}

M.List = {}			-- the waves, in id order
M.ById, M.ByName = {}, {}

local function add(w)
	w.params = w.params or {}
	M.List[#M.List + 1] = w
	M.ById[w.id], M.ByName[w.name] = w, w
end

-- The TX81Z's W1-W8: shaped sines (msfa's fm_op_kernel), W1 the sine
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

M.Default = M.ById[0]

-- A wave by name or id, or nil
function M.find(x)
	if type(x) == "number" then return M.ById[x] end
	return M.ByName[x]
end

-- The highest id there is (the menus step 0 to it)
function M.max_id()
	local hi = 0
	for _, w in ipairs(M.List) do if w.id > hi then hi = w.id end end
	return hi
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

-- The ratio of coarse and FINE (0.50 to about 27.59)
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
local ratio_logs			-- [c * 100 + f]: log of the DX7's ratios
function M.nearest_dx7(mode, x)
	local target = math.log(x)
	local best, bc, bf = math.huge, 0, 0
	if mode == 0 then			-- (coarse 0: 0.5) x (1 + fine / 100)
		if not ratio_logs then
			ratio_logs = {}
			for c = 0, 31 do
				for f = 0, 99 do ratio_logs[c * 100 + f] = math.log((c == 0 and 0.5 or c) * (1 + f / 100)) end
			end
		end
		for i = 0, 3199 do
			local d = math.abs(ratio_logs[i] - target)
			if d < best then best, bc, bf = d, math.floor(i / 100), i % 100 end
		end
	else					-- 10 ^ (coarse % 4 + fine / 100) Hz
		local k = math.floor(target / math.log(10) * 100 + 0.5)
		k = math.max(0, math.min(399, k))
		bc, bf = math.floor(k / 100), k % 100
	end
	return mode, bc, bf
end

return M
