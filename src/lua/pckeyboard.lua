-- pckeyboard.lua: plays notes from a USB PC keyboard (device "ukbd1").
--
--   local kbd = pckeyboard.new(function(message, length) ... end)
--   kbd(report, n)        -- report: modifiers, then 6 key codes
--
-- Each key press is a note on (velocity M.Velocity) and each release a note
-- off on channel 1, like CPCKeyboard (phase D2 of notes/lua-plan.md). The
-- keys are two piano rows of a QWERTY keyboard: Z S X D C V ... is C3 to
-- C4, Q 2 W 3 E ... is C2 to B3 (the C++ note names). Change M.Keys to
-- remap them: [USB HID key code] = note.

local ffi = require "ffi"

local M = {}

M.Velocity = 100
M.Channel = 0

-- USB HID key codes: A..Z are 0x04..0x1D, 1..9 are 0x1E..0x26, "," is 0x36
local function letter(c) return 0x04 + c:byte() - ("A"):byte() end
local function digit(c) return 0x1E + c:byte() - ("1"):byte() end

M.Keys = {
	[0x36] = 72,			-- ,
	[letter "M"] = 71, [letter "J"] = 70, [letter "N"] = 69,
	[letter "H"] = 68, [letter "B"] = 67, [letter "G"] = 66,
	[letter "V"] = 65, [letter "C"] = 64, [letter "D"] = 63,
	[letter "X"] = 62, [letter "S"] = 61, [letter "Z"] = 60,
	[letter "U"] = 59, [digit "7"] = 58, [letter "Y"] = 57,
	[digit "6"] = 56, [letter "T"] = 55, [digit "5"] = 54,
	[letter "R"] = 53, [letter "E"] = 52, [digit "3"] = 51,
	[letter "W"] = 50, [digit "2"] = 49, [letter "Q"] = 48,
}

function M.new(emit)
	local last = { 0, 0, 0, 0, 0, 0 }
	local msg = ffi.new("uint8_t[3]")

	local function find(keys, code)
		for i = 1, 6 do
			if keys[i] == code then return true end
		end
		return false
	end

	local function note(status, code, velocity)
		local n = M.Keys[code]
		if n then
			msg[0], msg[1], msg[2] = status + M.Channel, n, velocity
			emit(msg, 3)
		end
	end

	return function(report, n)
		if n < 7 then return end
		local keys = {}
		for i = 1, 6 do keys[i] = report[i] end
		for i = 1, 6 do		-- released keys
			local code = last[i]
			if code ~= 0 and not find(keys, code) then
				note(0x80, code, 0)
			end
		end
		for i = 1, 6 do		-- pressed keys
			local code = keys[i]
			if code ~= 0 and not find(last, code) then
				note(0x90, code, M.Velocity)
			end
		end
		last = keys
	end
end

return M
