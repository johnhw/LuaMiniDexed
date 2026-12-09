-- midiparse.lua: turns a MIDI byte stream (serial MIDI) into messages.
--
--   local parse = midiparse.new(function(message, length) ... end)
--   parse(bytes, n)       -- bytes: a uint8_t pointer; call for each chunk
--
-- Each parser keeps its own state between chunks. message is a uint8_t
-- pointer, valid only during the call.
--
-- This is CSerialMIDIDevice's parser (phase D2 of notes/lua-plan.md), quirks
-- included, so that both give the same messages:
--   * running status for channel messages; system common messages (F1-F7
--     outside SysEx) are dropped;
--   * real-time bytes F8 FA FB FC FE FF pass through at once, also inside
--     other messages; F9 and FD are not real-time here: they restart;
--   * SysEx runs from F0 to F7. Any other status byte ends it unsent; F0
--     inside SysEx is stored as a data byte. A SysEx longer than MaxSysEx
--     is dropped;
--   * SysEx and channel messages share one buffer, so F0 in the middle of a
--     channel message overwrites its status byte.

local ffi = require "ffi"
local bit = require "bit"

local band = bit.band

local M = {}

M.MaxSysEx = 4104		-- MAX_MIDI_MESSAGE (a DX7 bank dump)

local RealTime = { [0xF8] = true, [0xFA] = true, [0xFB] = true, [0xFC] = true,
		   [0xFE] = true, [0xFF] = true }

function M.new(emit)
	local msg = ffi.new("uint8_t[?]", M.MaxSysEx)
	local one = ffi.new("uint8_t[1]")
	local state = 0		-- 0: wait for status; 1, 2: data bytes;
				-- 4: complete, running status possible
	local sysex = 0		-- SysEx bytes so far (0: not in SysEx)

	-- One byte in state 0 (a new status byte, or a byte to drop)
	local function restart(b)
		state = 0
		if band(b, 0x80) ~= 0 and band(b, 0xF0) ~= 0xF0 then
			msg[0] = b
			state = 1
		end
	end

	-- One data byte in state 1 or 2
	local function data_byte(b)
		if band(b, 0x80) ~= 0 then	-- status where data was expected
			return restart(b)
		end
		msg[state] = b
		state = state + 1
		local kind = band(msg[0], 0xF0)
		if band(msg[0], 0xE0) == 0xC0 or state == 3 or kind == 0xD0 then
			emit(msg, state)
			state = 4
		end
	end

	return function(bytes, n)
		for i = 0, n - 1 do
			local b = bytes[i]
			if b == 0xF0 then
				-- C++ writes past its buffer after MaxSysEx F0s
				if sysex < M.MaxSysEx then
					msg[sysex] = b
					sysex = sysex + 1
				end
			elseif RealTime[b] then
				one[0] = b
				emit(one, 1)
			elseif sysex > 0 then
				msg[sysex] = b
				sysex = sysex + 1
				if band(b, 0x80) ~= 0 or sysex >= M.MaxSysEx then
					if b == 0xF7 then emit(msg, sysex) end
					sysex = 0
				end
			elseif state == 0 then
				restart(b)
			elseif state == 4 then
				if band(b, 0x80) == 0 then	-- running status
					state = 1
					data_byte(b)
				else
					restart(b)
				end
			else
				data_byte(b)
			end
		end
	end
end

return M
