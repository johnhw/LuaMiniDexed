-- events.lua: drains the input event queue (src/luaapi.cpp) and passes the
-- events to the registered handlers.
--
--   events.on("midi", function(device, data, length, cable, time) ... end)
--
-- device is the device's name ("umidi1", "ttyS1", "udp", ...); data is a
-- uint8_t pointer, valid only during the call; time is in microseconds.
--
--   events.on_event(function(event, data, length) ... end)
--
-- gets the md_event itself first (fields routed, time, ...), for midi.lua.
--
--   events.on("raw", function(event, data, length) ... end)
--
-- gets the raw input that Lua parses (event.kind: 2 a USB keyboard report,
-- 3 UI input; see md_midi_route in luaapi.cpp). MIDI byte streams (serial,
-- UDP) are parsed in C++. The "event" and "midi" handlers do not see these.
--
-- Every MIDI message comes here (midi.lua routes them all); C++ handles a
-- message itself only when Lua has stopped or the queue is full.
--
-- Each event is handled on its own (fault.lua): if a handler fails, the
-- error is reported, the C++ fallback plays the message (or parses the
-- raw input), and the next event is handled as usual.

local ffi = require "ffi"
local native = require "native"
local trace = require "trace"
local fault = require "fault"

local M = {}

local event = ffi.new("md_event")
local LongSize = 65536
local long = ffi.new("uint8_t[?]", LongSize)

local handlers = { midi = {}, event = {}, raw = {} }

-- Device names by device id (0-based), looked up once
local names = {}
local function device_name(id)
	local name = names[id]
	if not name then
		name = ffi.string(native.md_ev_device_name(id))
		names[id] = name
	end
	return name
end

M.device_name = device_name

M.count = 0			-- events drained since boot
M.count_by_device = {}		-- by device name

function M.on_event(fn)
	M.on("event", fn)
end

function M.on(kind, fn)
	local list = assert(handlers[kind], "unknown event kind")
	list[#list + 1] = fn
end

function M.off(kind, fn)
	local list = assert(handlers[kind], "unknown event kind")
	for i = #list, 1, -1 do
		if list[i] == fn then table.remove(list, i) end
	end
end

function M.dropped()
	return native.md_ev_dropped()
end

-- Formats n bytes as hex ("90 3C 64") the way the C++ trace does
local function hex(data, n)
	local t = {}
	for i = 0, n - 1 do t[#t + 1] = ("%02X"):format(data[i]) end
	return table.concat(t, " ")
end
M.hex = hex

local function raw(name, data, n)
	if trace.enabled("event") then
		trace.write("event", "%s raw%u %s", name, event.kind, hex(data, n))
	end
	local list = handlers.raw
	for i = 1, #list do
		list[i](event, data, n)
	end
end

local function midi(name, data, n)
	if trace.enabled("event") then
		trace.write("event", "%s %u %s", name, event.cable, hex(data, n))
	end
	local list = handlers.event
	for i = 1, #list do
		list[i](event, data, n)
	end
	list = handlers.midi
	for i = 1, #list do
		list[i](name, data, n, event.cable, event.time)
	end
end

M.failed = 0			-- events whose handling failed

local function dispatch(name, data, n)
	if event.kind ~= 0 then
		raw(name, data, n)
	else
		midi(name, data, n)
	end
end

-- Handles all events waiting in the queue, also those that the handlers
-- queue meanwhile (a parsed raw event becomes a MIDI event)
function M.drain()
	while native.md_ev_pop(event) ~= 0 do
		local name = device_name(event.device)
		local n, data = event.length, event.data
		if n > 4 then
			n = native.md_ev_read_long(long, LongSize)
			data = long
		end

		M.count = M.count + 1
		M.count_by_device[name] = (M.count_by_device[name] or 0) + 1

		local ok, err = xpcall(dispatch, debug.traceback, name, data, n)
		if not ok then
			M.failed = M.failed + 1
			local is_raw = event.kind ~= 0
			fault.report(is_raw and "raw input" or "midi", err)
			-- an unrouted message was C++'s already
			if is_raw or event.routed ~= 0 then
				native.md_midi_fallback(name, data, n, is_raw and 1 or 0)
			end
		end
	end
end

return M
