-- midi.lua: MIDI handling in Lua.
--
-- Phases D1 and D2 of notes/lua-plan.md: Lua handles all MIDI from the
-- devices routed to it, instead of the C++ handler
-- (CMIDIDevice::MIDIMessageHandler): the TX816 and master volume SysEx, the
-- performance select
-- channel, the global expression channel, the system CCs, MIDI buttons and
-- the per-TG channel messages and voice SysEx. It does what the C++ handler
-- does, quirks included (see the "C++:" comments); notes/lua-plan.md lists
-- the quirks to clean up in step 7.
--
--   midi.route("umidi1", true)     Lua handles MIDI from umidi1
--   midi.route("*", true)          ... from every device
--   midi.parse("ttyS1", true)      Lua parses the serial bytes (and the
--                                  key reports of ukbd1) into messages
--
-- MIDI thru stays in C++ (it runs as the message arrives, in the IRQ for
-- USB). Parsed messages go back through the C++ handler (md_midi_inject),
-- for its trace and thru, and so come back to Lua if routed.
--   midi.configure(cfg)            settings from minidexed.ini (config.lua)
--   midi.latency                   note latency statistics, see below
--
-- Routing and parsing are set at start from the LuaMIDI setting in
-- minidexed.ini. USB MIDI arrives as messages (C++ joins the packets of a
-- SysEx); serial MIDI and the PC keyboard arrive as raw input.

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local events = require "events"
local midiparse = require "midiparse"
local pckeyboard = require "pckeyboard"
local performance = require "performance"

local band, bor, rshift, lshift = bit.band, bit.bor, bit.rshift, bit.lshift
local floor = math.floor
local N = native
local md_keydown, md_keyup, md_tg_get = N.md_keydown, N.md_keyup, N.md_tg_get
local md_tg_count, md_clock_us = N.md_tg_count, N.md_clock_us

local M = {}

-- Message types (status >> 4)
local NoteOff, NoteOn, ControlChange, ProgramChange = 0x8, 0x9, 0xB, 0xC
local ChannelAftertouch, PitchBend = 0xD, 0xE
local SysEx, SysExEnd = 0xF0, 0xF7

local ParamMIDIChannel = 9	-- CMiniDexed::TGParameterMIDIChannel
local ParamPerfChannel = 8	-- CMiniDexed::ParameterPerformanceSelectChannel
local Omni, Disabled = 16, 17	-- CMIDIDevice::OmniMode, Disabled
local AllRoutes = 0xFFFF	-- md_midi_route mask: every message type
local RouteRaw = 0x10000	-- ... and parse the raw input (MD_ROUTE_RAW)
local EvBytes, EvKeys = 1, 2	-- md_event.kind: MD_EV_BYTES, MD_EV_KEYS

local function log(fmt, ...)
	print("midi: " .. fmt:format(...))
end

-- C's maplong (integer division truncates toward zero)
local function maplong(x, in_min, in_max, out_min, out_max)
	local q = (x - in_min) * (out_max - out_min) / (in_max - in_min)
	return (q < 0 and -floor(-q) or floor(q)) + out_min
end

---------------------------------------------------------------------------
-- Settings

-- The system CC maps (MIDISystemCCVol, ...Pan, ...Detune): CC numbers for
-- TGs 1..8. Only 8 TGs can be controlled this way.
M.SystemCCMaps = {
	{ 16, 17, 18, 19, 80, 81, 82, 83 },	-- 1: general purpose 1-8
	{ 20, 21, 22, 23, 24, 25, 26, 27 },
	{ 52, 53, 54, 55, 56, 57, 58, 59 },
	{ 102, 103, 104, 105, 106, 107, 108, 109 },
	{ 110, 111, 112, 113, 114, 115, 116, 117 },
	{ 3, 9, 14, 15, 28, 29, 30, 31 },
	{ 35, 41, 46, 47, 60, 61, 62, 63 },
}

local settings = {
	rx_program_change = true,
	ignore_all_notes_off = false,
	expression_channel = nil,	-- 0..15: CC on it sets all TGs' expression
	system_cc = {},		-- [cc] = function(value), see configure
}
M.settings = settings

local function detune(tg, v)
	-- 0 is no detune; 1..127 is -99..99 cents
	N.md_master_tune(tg, v == 0 and 0 or maplong(v, 1, 127, -99, 99))
end

-- Applies the MIDI settings of a configuration (config.lua) table
function M.configure(cfg)
	cfg = cfg or {}
	settings.rx_program_change = cfg.MIDIRXProgramChange ~= false
	settings.ignore_all_notes_off = cfg.IgnoreAllNotesOff == true
	local ch = cfg.MIDIGlobalExpression or 0
	settings.expression_channel = ch >= 1 and ch <= 16 and ch - 1 or nil	-- omni: off

	-- The system CCs. C++: the first map that has the CC wins, TG by TG.
	local cc = {}
	for tg = 0, 7 do
		for _, m in ipairs {
			{ cfg.MIDISystemCCVol, N.md_volume },
			{ cfg.MIDISystemCCPan, N.md_pan },
			{ cfg.MIDISystemCCDetune, detune },
		} do
			local map = M.SystemCCMaps[m[1] or 0]
			if map and not cc[map[tg + 1]] then
				local set = m[2]
				cc[map[tg + 1]] = function(v) set(tg, v) end
			end
		end
	end
	settings.system_cc = cc

	for name in (cfg.LuaMIDI or ""):gmatch("[^,%s]+") do
		M.route(name, true)
		M.parse(name, true)
	end
end

---------------------------------------------------------------------------
-- Latency statistics of note on/off, in microseconds: from when the
-- message arrived (the IRQ, as stamped in the event queue) to the keydown
-- or keyup call. bins[i] counts latencies below M.bin_limits[i]; the last
-- bin is everything above.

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

---------------------------------------------------------------------------
-- Per-TG channel messages

-- The handlers get more arguments than the C functions take (an error for
-- the FFI): these take just (tg, value)
local function tgv(set)
	return function(tg, v) set(tg, v) end
end
local function refresh(set)
	return function(tg, v) set(tg, v); N.md_controllers_refresh(tg) end
end
local function switch(set)
	return function(tg, v) set(tg, v >= 64 and 1 or 0) end
end
local function scaled99(set)
	return function(tg, v) set(tg, maplong(v, 0, 127, 0, 99)) end
end

-- Control changes for a TG: [cc] = function(tg, value, tg_channel, channel)
M.cc = {
	[1] = refresh(N.md_modwheel),
	[2] = refresh(N.md_breath),
	[4] = refresh(N.md_foot),
	[5] = scaled99(N.md_porta_time),
	[7] = tgv(N.md_volume),
	[10] = tgv(N.md_pan),
	[11] = function(tg, v)
		if not settings.expression_channel then N.md_expression(tg, v) end
	end,
	[0] = tgv(N.md_bank_msb),
	[32] = tgv(N.md_bank_lsb),
	[64] = switch(N.md_sustain),
	[65] = switch(N.md_porta_mode),
	[66] = switch(N.md_sostenuto),
	[69] = switch(N.md_hold),
	[71] = scaled99(N.md_resonance),
	[74] = scaled99(N.md_cutoff),
	[91] = scaled99(N.md_reverb_send),
	[94] = detune,
	[120] = tgv(N.md_panic),
	[123] = function(tg, v, tgch)
		-- MIDI 1.0: "Receivers should ignore an All Notes Off message
		-- while Omni is on"
		if not settings.ignore_all_notes_off and tgch ~= Omni then
			N.md_notes_off(tg, v)
		end
	end,
	[124] = function(tg, v, tgch, ch)	-- omni off: back to the previous channel
		if tgch == Omni then
			local prev = N.md_midi_prev_channel(tg)
			N.md_midi_channel(tg, prev ~= Disabled and prev or ch)
		end
	end,
	[125] = function(tg) N.md_midi_channel(tg, Omni) end,
	[126] = function(tg) N.md_mono(tg, 1) end,
	[127] = function(tg) N.md_mono(tg, 0) end,
}

---------------------------------------------------------------------------
-- SysEx

-- TX816/TX216 performance parameters: F0 43 1n 04 pp vv F7, n = the TG's
-- channel. [pp] = function(tg, value)
local function sens(set)		-- 0..15 to 0..99
	return function(tg, v) set(tg, floor(v * 99 / 15)) end
end
M.tx816 = {
	[2] = function(tg, v) N.md_mono(tg, v ~= 0 and 1 or 0) end,
	[3] = N.md_pb_range,
	[4] = N.md_pb_step,
	[5] = N.md_porta_time,
	[6] = N.md_porta_gliss,
	[7] = N.md_porta_mode,
	[9] = sens(N.md_mw_range),
	[10] = N.md_mw_target,
	[11] = sens(N.md_fc_range),
	[12] = N.md_fc_target,
	[13] = sens(N.md_at_range),
	[14] = N.md_at_target,
	[15] = sens(N.md_bc_range),
	[16] = N.md_bc_target,
	[26] = function(tg, v)
		-- Output level attenuator 0..7, exponential as on the TX816:
		-- 7=127, 6=63, ... 1=1, and 0 is like 1 (never silent)
		local a = band(v, 7)
		N.md_volume(tg, a == 0 and 1 or rshift(127, 7 - a))
	end,
	[64] = function(tg, v)	-- master tuning (the TX816 has -75..75 cents)
		N.md_master_tune(tg, maplong(v, 1, 127, -37, 37))
	end,
}

local voice_dump = ffi.new("uint8_t[163]")

local function send_voice(tg, device, cable)
	N.md_voice_dump(tg, voice_dump)
	N.md_midi_send(device, voice_dump, 163, cable)
end

local SysExErrors = {
	[-1] = "end status byte not detected", [-2] = "vendor not Yamaha",
	[-3] = "unknown parameter change", [-4] = "unknown voice or function",
	[-5] = "not a voice bulk upload", [-6] = "wrong voice bulk upload length",
	[-7] = "voice checksum error", [-8] = "not a bank bulk upload",
	[-9] = "wrong bank bulk upload length", [-10] = "bank checksum error",
	[-11] = "unknown message",
}

-- Dexed voice SysEx for one TG (CMIDIDevice::HandleSystemExclusive)
local function voice_sysex(tg, data, n, device, cable)
	if n == 5 and data[3] == 0x00 then	-- F0 43 2n 00 F7: voice dump request
		return send_voice(tg, device, cable)
	elseif n == 5 and data[3] == 0x09 then	-- bank dump request: not supported
		return
	end
	local r = N.md_sysex_check(tg, data, n)
	if r == 100 then			-- one voice
		N.md_voice_load(tg, data)
	elseif r == 200 then
		log("bank bulk upload is not supported")
	elseif r == 455 then			-- operators enabled
		N.md_op_mask(tg, data[5])
	elseif r >= 300 and r < 500 then	-- voice parameter change
		local offset = data[4] + band(data[3], 3) * 128
		N.md_voice_data(tg, offset, data[5])
		if offset == 134 then N.md_notes_off(tg, 0) end	-- algorithm
	elseif r >= 500 and r < 600 then	-- voice request
		send_voice(tg, device, cable)
	elseif SysExErrors[r] then
		log("SysEx for TG%d: %s", tg + 1, SysExErrors[r])
	end
end

-- SysEx for the TGs on the channel of byte 2 (or omni)
local function tg_sysex(data, n, device, cable)
	local channel = band(data[2], 15)
	for tg = 0, md_tg_count() - 1 do
		local tgch = md_tg_get(tg, ParamMIDIChannel)
		if tgch == channel or tgch == Omni then
			if n == 7 and data[3] == 0x04 then
				local set = M.tx816[data[4]]
				if set then set(tg, data[5]) end
			else
				voice_sysex(tg, data, n, device, cable)
				-- C++: a dump request goes to the first TG only
				if n == 5 then break end
			end
		end
	end
end

---------------------------------------------------------------------------
-- Messages

local function matches(ch, sel)
	return sel ~= Disabled and (ch == sel or sel == Omni)
end

-- Synth-wide handling, before the TGs. Returns true if the message was
-- used up (no TG gets it).
local function global(kind, ch, data, n)
	local d1, d2 = data[1], data[2]
	local perf = N.md_global_get(ParamPerfChannel)
	if kind == ControlChange then
		if matches(ch, perf) then
			if d1 == 0 then
				performance.bank_msb(d2)
			elseif d1 == 32 then
				performance.bank_lsb(d2)
			elseif n >= 3 and d1 == 7 then
				-- the master volume: not also a TG volume
				N.md_master_volume(d2 / 127)
				return true
			end
		end
		if ch == settings.expression_channel then
			-- C++: any CC on this channel sets the expression
			for tg = 0, md_tg_count() - 1 do N.md_expression(tg, d2) end
		end
		if n == 3 then N.md_ui_midi(ch, kind, d1, d2) end
	elseif kind == NoteOn or kind == NoteOff then
		if n >= 3 then N.md_ui_midi(ch, kind, d1, d2) end
	elseif kind == ProgramChange then
		if settings.rx_program_change and matches(ch, perf) then
			performance.program(d1)
		end
	end
	return false
end

-- A channel message for one TG. Returns "system" for a CC that is not a
-- TG's: it may be a system CC.
local function tg_message(tg, tgch, kind, ch, data, n)
	local d1, d2 = data[1], data[2]
	if kind == NoteOn or kind == NoteOff then
		if n < 3 then return end
		if kind == NoteOff or d2 == 0 then
			md_keyup(tg, d1)
		elseif d2 <= 127 then
			md_keydown(tg, d1, d2)
		end
	elseif kind == ControlChange then
		if n < 3 then return end
		local set = M.cc[d1]
		if not set then return "system" end
		set(tg, d2, tgch, ch)
	elseif kind == ChannelAftertouch then
		N.md_aftertouch(tg, d1)
		N.md_controllers_refresh(tg)
	elseif kind == ProgramChange then
		if settings.rx_program_change
		   and N.md_global_get(ParamPerfChannel) == Disabled then
			N.md_program(tg, d1)
		end
	elseif kind == PitchBend then
		if n < 3 then return end
		N.md_pitchbend(tg, bor(d1, lshift(d2, 7)) - 0x2000)
	end
end

local function message(device, data, n, cable)
	if n < 2 then return end

	local status = data[0]
	local kind, ch = rshift(status, 4), band(status, 15)

	if n == 7 and status == SysEx and data[1] == 0x43 and data[3] == 0x04
	   and data[4] == 0x01 and data[6] == SysExEnd then
		-- TX816: F0 43 1n 04 01 cc F7 sets TG n+1 to channel cc
		N.md_midi_channel(band(data[2], 15), band(data[5], 15))
		return
	elseif n == 8 and status == SysEx and data[1] == 0x7F and data[2] == 0x7F
	   and data[3] == 0x04 and data[4] == 0x01 and data[7] == SysExEnd then
		-- Master volume (device control): F0 7F 7F 04 01 ll hh F7
		local v = bor(band(data[5], 0x7F), lshift(band(data[6], 0x7F), 7))
		N.md_master_volume(v / 16384)
		return
	end

	if global(kind, ch, data, n) then return end

	if status == SysEx then
		return tg_sysex(data, n, device, cable)
	end

	local checked = false
	for tg = 0, md_tg_count() - 1 do
		local tgch = md_tg_get(tg, ParamMIDIChannel)
		if (tgch == ch or tgch == Omni)
		   and tg_message(tg, tgch, kind, ch, data, n) == "system"
		   and not checked then
			-- C++: system CCs work only on the channels of TGs, and
			-- only with 8 TGs or more. Once handled, no TG gets it.
			checked = true
			local sys = settings.system_cc[data[1]]
			if sys and md_tg_count() >= 8 then
				sys(data[2])
				return
			end
		end
	end
end

local function handle(event, data, n)
	if event.routed == 0 then return end
	local kind = rshift(data[0], 4)
	if (kind == NoteOn or kind == NoteOff) and n >= 3 then
		record(event.time)
	end
	message(events.device_name(event.device), data, n, event.cable)
end

---------------------------------------------------------------------------
-- Routing

-- Per device name (or "*", for every device, also those that appear
-- later): { route = true, parse = true }
local routes = {}

local function apply(device)
	local r = routes[device] or routes["*"] or {}
	local mask = (r.route and AllRoutes or 0) + (r.parse and RouteRaw or 0)
	N.md_midi_route(device, mask)
end

local function set(device, what, on)
	if device == "*" then
		local all = routes["*"] or {}
		routes = { ["*"] = all }
		all[what] = on or nil
	else
		local r = routes[device]
		if not r then
			local all = routes["*"] or {}
			r = { route = all.route, parse = all.parse }
			routes[device] = r
		end
		r[what] = on or nil
	end
	apply(device)
end

-- Routes all MIDI messages from a device (a name, or "*") to Lua (on true)
-- or back to C++. C++ decides for each message as it arrives
-- (event.routed), so a message is never handled by both or by neither,
-- even while the routing changes.
function M.route(device, on)
	set(device, "route", on)
end

-- Has Lua parse the raw input of a device (serial MIDI bytes, PC keyboard
-- reports) into messages (on true), or C++.
function M.parse(device, on)
	set(device, "parse", on)
end

-- The routing, as text: "umidi1 route, ttyS1 route parse, ..."
function M.routes()
	local t = {}
	for name, r in pairs(routes) do
		local s = name
		if r.route then s = s .. " route" end
		if r.parse then s = s .. " parse" end
		t[#t + 1] = s
	end
	table.sort(t)
	return t
end

-- Raw input: a parser per device, made on its first input
local parsers = {}

local function raw(event, data, n)
	local p = parsers[event.device]
	if not p then
		local name = events.device_name(event.device)
		local function emit(msg, len)
			N.md_midi_inject(name, msg, len, 0)
		end
		if event.kind == EvBytes then
			p = midiparse.new(emit)
		elseif event.kind == EvKeys then
			p = pckeyboard.new(emit)
		else
			return
		end
		parsers[event.device] = p
	end
	p(data, n)
end

function M.start(cfg)
	events.on_event(handle)
	events.on("raw", raw)
	M.configure(cfg)
end

return M
