-- midi.lua: MIDI handling in Lua.
--
-- Phase D0 of notes/lua-plan.md: Lua plays note on/off for the devices
-- routed to it, instead of the C++ MIDI handler, and measures the latency:
-- the time from when the message arrived (the IRQ, as stamped in the event
-- queue) to the keydown/keyup call. Everything else still goes through C++.
--
--   midi.route("umidi1", true)     Lua plays notes from umidi1
--   midi.route("*", true)          ... from every device
--   midi.latency                   statistics, see below
--
-- Routing is set at start from the LuaMIDINotes setting in minidexed.ini.

local bit = require "bit"
local native = require "native"
local events = require "events"

local band, rshift = bit.band, bit.rshift
local md_keydown, md_keyup, md_tg_get = native.md_keydown, native.md_keyup, native.md_tg_get
local md_tg_count, md_clock_us = native.md_tg_count, native.md_clock_us

local M = {}

local NoteOff, NoteOn = 0x8, 0x9
local NoteMask = bit.lshift(1, NoteOff) + bit.lshift(1, NoteOn)
local ParamMIDIChannel = 9	-- CMiniDexed::TGParameterMIDIChannel
local Omni = 16			-- CMIDIDevice::OmniMode

-- Latency statistics, in microseconds. bins[i] counts latencies below
-- M.bin_limits[i]; the last bin is everything above.
M.bin_limits = { 100, 250, 500, 1000, 2000, 5000, 10000, 20000, 50000, 100000 }
local latency = { count = 0, sum = 0, max = 0, bins = {} }
M.latency = latency

function M.reset_latency()
	latency.count, latency.sum, latency.max = 0, 0, 0
	for i = 1, #M.bin_limits + 1 do latency.bins[i] = 0 end
end
M.reset_latency()

local function record(time)
	-- event times are 32-bit microseconds
	local us = (tonumber(md_clock_us()) - time) % 4294967296
	latency.count = latency.count + 1
	latency.sum = latency.sum + us
	if us > latency.max then latency.max = us end
	local limits, i = M.bin_limits, 1
	while i <= #limits and us >= limits[i] do i = i + 1 end
	latency.bins[i] = latency.bins[i] + 1
end

-- The latency below which fraction p of the notes were played (an upper
-- bound: the limit of the bin it falls in)
function M.percentile(p)
	local want, seen = p * latency.count, 0
	for i, n in ipairs(latency.bins) do
		seen = seen + n
		if seen >= want and n > 0 then
			return M.bin_limits[i] or latency.max
		end
	end
	return 0
end

function M.latency_report()
	local l = latency
	if l.count == 0 then return "no notes" end
	local parts = {}
	for i, n in ipairs(l.bins) do
		if n > 0 then
			local limit = M.bin_limits[i]
			parts[#parts + 1] = (limit and ("<%d"):format(limit) or ">") .. ":" .. n
		end
	end
	return ("%d notes, mean %.0f us, p99 <%d us, max %d us; %s"):format(l.count,
		l.sum / l.count, M.percentile(0.99), l.max, table.concat(parts, " "))
end

local routes = {}		-- device name (or "*") -> true

local function handle(event, data, n)
	if event.routed == 0 or n < 3 then return end
	local status = data[0]
	local kind = rshift(status, 4)
	if kind ~= NoteOn and kind ~= NoteOff then return end
	local channel = band(status, 15)
	local note, velocity = data[1], data[2]
	-- As CMIDIDevice::MIDIMessageHandler: velocity 0 is note off, and a
	-- note on with a velocity above 127 is ignored
	local off = kind == NoteOff or velocity == 0
	if not off and velocity > 127 then return end
	record(event.time)
	for tg = 0, md_tg_count() - 1 do
		local ch = md_tg_get(tg, ParamMIDIChannel)
		if ch == channel or ch == Omni then
			if off then
				md_keyup(tg, note)
			else
				md_keydown(tg, note, velocity)
			end
		end
	end
end

-- Routes note on/off from a device (a name, or "*" for every device, also
-- those that appear later) to Lua (on true) or back to C++. C++ decides for
-- each message as it arrives (event.routed), so a note is never played by
-- both or by neither, even while the routing changes.
function M.route(device, on)
	native.md_midi_route(device, on and NoteMask or 0)
	if device == "*" then routes = {} end
	routes[device] = on or nil
end

function M.routes()
	local t = {}
	for name in pairs(routes) do t[#t + 1] = name end
	table.sort(t)
	return t
end

-- Applies the LuaMIDINotes setting ("*" or names separated by commas)
function M.configure(setting)
	for name in (setting or ""):gmatch("[^,%s]+") do
		M.route(name, true)
	end
end

function M.start(cfg)
	events.on_event(handle)
	if cfg then M.configure(cfg.LuaMIDINotes) end
end

return M
