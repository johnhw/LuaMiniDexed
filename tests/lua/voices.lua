-- Equivalence test for lua/voices.lua against CSysExFileLoader (phase C of
-- notes/lua-plan.md). Run with the console command "test voices".
--
-- For each voice directory (generated test banks, the real SD:/sysex and a
-- missing one), with and without headerless banks, both load the banks and
-- dump the bank names, next bank up and down, voice names and a hash of
-- every unpacked voice (see md_test_voices). The dumps must be the same.

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local voices = require "voices"

local M = {}

local BufferSize = 1024 * 1024
local buffer = ffi.new("char[?]", BufferSize)

local Probes = { [0] = true, [1] = true, [2] = true, [100] = true, [voices.MaxBank] = true }

-- FNV-1a, as VoiceHash in luatest.cpp
local function hash(v)
	local h = 2166136261
	for i = 0, voices.VoiceSize - 1 do
		h = bit.bxor(h, v[i])
		-- 32-bit multiply without losing precision: split the factor
		h = (bit.tobit(h * 403) + bit.lshift(h, 24)) -- 16777619 = 2^24 + 403
		h = bit.tobit(h)
	end
	return bit.tohex(h):upper()
end

-- The same text as md_test_voices
local function dump(banks)
	local out = { ("highest=%d\n"):format(banks.highest) }
	local indices = {}
	for i in pairs(banks.data) do indices[#indices + 1] = i end
	for i in pairs(Probes) do
		if not banks.data[i] then indices[#indices + 1] = i end
	end
	table.sort(indices)
	for _, b in ipairs(indices) do
		out[#out + 1] = ("bank %d valid=%d up=%d down=%d %s\n"):format(b,
			voices.is_valid(banks, b) and 1 or 0, voices.next_up(banks, b),
			voices.next_down(banks, b), voices.bank_name(banks, b))
		for v = 0, voices.PerBank - 1 do
			out[#out + 1] = ("voice %d %d %s %s\n"):format(b, v,
				hash(voices.get_voice(banks, b, v)), voices.voice_name(banks, b, v))
		end
	end
	out[#out + 1] = ("outside %s\n"):format(hash(voices.get_voice(banks, voices.MaxBank + 1, 0)))
	return table.concat(out)
end

local function first_difference(a, b)
	local la, lb = {}, {}
	for l in (a .. "\n"):gmatch("([^\n]*)\n") do la[#la + 1] = l end
	for l in (b .. "\n"):gmatch("([^\n]*)\n") do lb[#lb + 1] = l end
	for i = 1, math.max(#la, #lb) do
		if la[i] ~= lb[i] then
			return ("line %d: C++ '%s', Lua '%s'"):format(i, la[i] or "<end>", lb[i] or "<end>")
		end
	end
	return "same lines"
end

function M.run(log)
	local failed = 0
	for _, dir in ipairs { "SD:/test/sysex", "SD:/sysex", "SD:/test/nosuch" } do
		for _, headerless in ipairs { false, true } do
			local tc = tonumber(native.md_clock_us())
			local n = native.md_test_voices(dir, headerless and 1 or 0, buffer, BufferSize)
			local cpp = ffi.string(buffer, n)
			local t0 = tonumber(native.md_clock_us())
			local banks = voices.load(dir .. "/voice", headerless)
			local t1 = tonumber(native.md_clock_us())
			local lua = dump(banks)
			local _, lines = cpp:gsub("\n", "")
			local what = ("%s headerless=%s: %d banks, %d lines, C++ load+dump %.0f ms, Lua load %.0f ms"):format(
				dir, tostring(headerless), banks.count, lines, (t0 - tc) / 1000, (t1 - t0) / 1000)
			if n >= BufferSize - 1 then
				log(what .. ": dump too long")
				failed = failed + 1
			elseif cpp == lua then
				log(what .. ": match")
			else
				log(what .. ": differs, " .. first_difference(cpp, lua))
				failed = failed + 1
			end
		end
	end
	return failed == 0
end

return M
