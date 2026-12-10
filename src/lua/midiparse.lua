-- midiparse.lua: turns a MIDI byte stream (serial MIDI) into messages.
--
--   local parse = midiparse.new(function(message, length) ... end)
--   parse(bytes, n)       -- bytes: a uint8_t pointer; call for each chunk
--
-- Each parser keeps its own state between chunks. message is a uint8_t
-- pointer, valid only during the call. As MIDI 1.0 says:
--   * channel messages, with running status;
--   * system common messages: F1 and F3 (one data byte), F2 (two), F6
--     (none). They cancel running status. F4, F5 and a stray F7 are
--     dropped;
--   * real-time bytes F8 FA FB FC FE FF pass through at once, also inside
--     other messages, which go on. F9 and FD (undefined) are dropped, and
--     do not disturb the message in progress either;
--   * SysEx runs from F0 to F7, in a buffer of its own. Any other status
--     byte (not real-time) ends it: the SysEx is dropped as incomplete, and
--     the status byte starts its own message (F0 starts a new SysEx).
--     A SysEx longer than MaxSysEx is dropped, and counted in M.too_long.

local ffi = require "ffi"
local bit = require "bit"

local band = bit.band

local M = {}

M.MaxSysEx = 4104		-- MAX_MIDI_MESSAGE (a DX7 bank dump)
M.too_long = 0			-- SysEx messages dropped as too long

local RealTime = { [0xF8] = true, [0xFA] = true, [0xFB] = true, [0xFC] = true,
		   [0xFE] = true, [0xFF] = true }
-- Data bytes of system common messages (nil: dropped)
local CommonLength = { [0xF1] = 1, [0xF2] = 2, [0xF3] = 1, [0xF6] = 0 }

-- Data bytes of channel messages, by status >> 4
local ChannelLength = { [0x8] = 2, [0x9] = 2, [0xA] = 2, [0xB] = 2, [0xC] = 1,
			[0xD] = 1, [0xE] = 2 }

function M.new(emit)
	local sysex_buf = ffi.new("uint8_t[?]", M.MaxSysEx)
	local msg = ffi.new("uint8_t[3]")
	local one = ffi.new("uint8_t[1]")
	local running = 0	-- status for running status (0: none)
	local need = 0		-- data bytes the message needs
	local have = 0		-- data bytes so far
	local sysex = 0		-- SysEx bytes so far (0: not in SysEx)
	local overflow = false	-- this SysEx is too long

	-- A status byte (not real-time, not F7 ending a SysEx)
	local function status(b)
		sysex = 0
		if b == 0xF0 then
			sysex_buf[0] = b
			sysex, overflow = 1, false
			running, need = 0, 0
		elseif b < 0xF0 then
			msg[0] = b
			running, need, have = b, ChannelLength[bit.rshift(b, 4)], 0
		else
			running = 0
			local len = CommonLength[b]
			if len == 0 then
				one[0] = b
				emit(one, 1)
			elseif len then
				msg[0] = b
				need, have = len, 0
				return
			end
			need = 0
		end
	end

	return function(bytes, n)
		for i = 0, n - 1 do
			local b = bytes[i]
			if b >= 0xF8 then
				if RealTime[b] then
					one[0] = b
					emit(one, 1)
				end
			elseif sysex > 0 then
				if b < 0x80 then
					if sysex < M.MaxSysEx - 1 then
						sysex_buf[sysex] = b
						sysex = sysex + 1
					else
						overflow = true
					end
				elseif b == 0xF7 then
					if overflow then
						M.too_long = M.too_long + 1
					else
						sysex_buf[sysex] = b
						emit(sysex_buf, sysex + 1)
					end
					sysex = 0
				else
					status(b)	-- ends the SysEx unsent
				end
			elseif b >= 0x80 then
				if b ~= 0xF7 then status(b) end
			elseif need > 0 then
				have = have + 1
				msg[have] = b
				if have == need then
					emit(msg, need + 1)
					have = 0
					-- running status: the next data byte starts
					-- the same message again
					if running == 0 then need = 0 end
				end
			end
		end
	end
end

return M
