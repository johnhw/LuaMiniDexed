-- editor-vectors.lua: the patch editor's golden vectors for DX7 files
-- (notes/patch_editor_plan.md, section 7): what the Pi's own code
-- (patch.lua, voices.lua, tx81z.lua) gives, for the editor's JavaScript
-- (patch_editor/site/js/dx7.js) to give the same. As JSON:
--
--   maxes     the largest value of each byte (the engine's, given)
--   rom       the ROM's voices: { bytes (156, hex), table (to_table),
--             sysex (to_sysex, channel 1, hex) }
--   rom_bank  to_bank of the ROM's tables (channel 1, hex)
--   tables    from_table of tables that leave fields out or are not valid:
--             { table, bytes (hex) and ext (true if it has an extension),
--             or error = true }
--   sysex     from_sysex: { data (hex), bytes (hex) or error = true }
--   banks     bank of each file given, and to_bank of its tables:
--             { name, data (hex), tables (its first two) and rebank
--             (hex), or error = true }
--   nearest   tx81z.nearest_dx7: { mode, x, coarse, fine }
--
-- Usage: luajit tools/editor-vectors.lua REPO MAXES [FILE.syx ...]
--   MAXES  the 156 bytes' largest values, by commas (the editor's tests
--          take them from the engine: patch_editor/tests/make-vectors.sh)

local repo, maxes_arg = arg[1], arg[2]
assert(repo and maxes_arg, "usage: editor-vectors.lua REPO MAXES [FILE ...]")
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/tools/?.lua"
local maxes = {}
for n in maxes_arg:gmatch("%d+") do maxes[#maxes + 1] = tonumber(n) end
assert(#maxes == 156, "MAXES: 156 numbers")
package.preload.lfs = function() return {} end		-- (unused here)
package.preload.native = function()
	return setmetatable({ md_voice_byte_max = function(i) return maxes[i + 1] end },
		{ __index = function() return function() return 0 end end })
end
local json = require "jsonout"
local ffi = require "ffi"
local patch = require "patch"
local tx81z = require "tx81z"

local function hex(s, n)
	if type(s) ~= "string" then s = ffi.string(s, n) end
	return (s:gsub(".", function(c) return ("%02X"):format(c:byte()) end))
end
local function unhex(h) return (h:gsub("..", function(x) return string.char(tonumber(x, 16)) end)) end

local out = { maxes = maxes, rom = {}, tables = {}, sysex = {}, banks = {}, nearest = {} }

-- the ROM
local rom_tables = {}
for i, h in ipairs(require "voices_rom") do
	local bytes = unhex(h)
	local t = patch.to_table(bytes)
	rom_tables[i] = t
	out.rom[i] = { bytes = h, table = t, sysex = hex(patch.to_sysex(bytes, 1)) }
end
out.rom_bank = hex(assert(patch.to_bank(rom_tables, 1)))

-- tables: what each leaves out is INIT VOICE's
local E = {}		-- (an operator left as it is)
local cases = {
	{},
	{ name = "ABC", algorithm = 32, feedback = 7, osc_sync = false, transpose = 24,
	  lfo = { speed = 1, wave = "sample_hold", sync = false }, pitch_eg = { rates = { 1, 2, 3, 4 }, levels = { 5, 6 } },
	  ops = { { level = 50, on = false, detune = -7, left_curve = "+exp", mode = "fixed", coarse = 31 }, E, E, E, E,
		  { rates = { 10, 20, 30, 40 }, levels = { 99, 0, 99, 0 }, breakpoint = 99, velocity_sens = 7 } } },
	{ name = "A NAME LONGER THAN TEN", ops = { E, { on = false }, E, { on = false }, E, E } },
	{ name = "tab\there\127", transpose = -24 },
	{ ops = { E, { wave = "W5" }, E, E, E, { eg_shift = 48, amount_velocity = 3 } } },	-- (an extension)
	{ algorithm = 33 }, { algorithm = 0 }, { transpose = 25 }, { feedback = 8 }, { osc_sync = 1 },
	{ lfo = { wave = "ramp" } }, { name = 12 },
	{ ops = { { detune = 8 }, E, E, E, E, E } }, { ops = { { coarse = 1.5 }, E, E, E, E, E } },
	{ ops = { { left_curve = "lin" }, E, E, E, E, E } }, { ops = { { mode = 1 }, E, E, E, E, E } },
	{ ops = { { left_curve = 2 }, E, E, E, E, E }, lfo = { wave = 5 } }, { lfo = { wave = 6 } },
	{ ops = { { rates = { 100 } }, E, E, E, E, E } }, { ops = { { level = -1 }, E, E, E, E, E } },
	{ pitch_eg = { levels = { 99, 99, 99, 100 } } },
}
for i, t in ipairs(cases) do
	local v, ext = patch.from_table(t)
	out.tables[i] = v and { table = t, bytes = hex(v, 156), ext = ext ~= nil } or { table = t, error = true }
end

-- SysEx: a ROM voice, then broken ones
local good = patch.to_sysex(unhex(out.rom[11].bytes), 3)
local function with(s, at, byte) return s:sub(1, at - 1) .. string.char(byte) .. s:sub(at + 1) end
local function resum(s) return with(s, 162, require("voices").checksum(s, 6, 155)) end
for _, data in ipairs({
	good,
	with(good, 162, (good:byte(162) + 1) % 128),		-- the checksum
	with(good, 2, 0x41),					-- not Yamaha's
	with(good, 6, 0x1C),					-- not a single voice
	resum(with(good, 7 + 134, 32)),				-- algorithm 33
	resum(with(good, 7 + 20, 15)),				-- detune past 14
	resum(with(good, 7 + 145, 200)),			-- a name byte past 127
	good:sub(1, 162),
}) do
	local v = patch.from_sysex(data)
	out.sysex[#out.sysex + 1] = v and { data = hex(data), bytes = hex(v, 156) } or { data = hex(data), error = true }
end

-- banks: files (the voice tests' banks: junk in spare bits, bare data,
-- wrong headers)
for i = 3, #arg do
	local f = assert(io.open(arg[i], "rb"))
	local data = f:read("*a")
	f:close()
	local list = patch.bank(data)
	local name = arg[i]:match("[^/]*$")
	out.banks[#out.banks + 1] = list and { name = name, data = hex(data), tables = { list[1], list[2] }, rebank = hex(assert(patch.to_bank(list, 1))) }
				    or { name = name, data = hex(data), error = true }
end

-- the nearest DX7 frequency of a TX81Z's
for _, x in ipairs({ 0.5, 0.71, 0.78, 0.87, 1, 1.41, 1.57, 2.82, 3.14, 7.07, 12.25, 25.95, 31.99, 40, 0.25 }) do
	local _, c, f = tx81z.nearest_dx7(0, x)
	out.nearest[#out.nearest + 1] = { mode = 0, x = x, coarse = c, fine = f }
end
for _, x in ipairs({ 1, 8, 10, 99, 100, 255, 1000, 2048, 9772, 32640 }) do
	local _, c, f = tx81z.nearest_dx7(1, x)
	out.nearest[#out.nearest + 1] = { mode = 1, x = x, coarse = c, fine = f }
end

io.write(json(out), "\n")
