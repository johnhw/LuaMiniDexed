-- midi.lua: MIDI handling: the TX816 and master volume SysEx, the
-- performance select channel, the CC map (midi.cc: a TG's settings, an
-- effect's, MIDI buttons), the per-TG channel messages and voice SysEx, for
-- every device. Every transport arrives as messages: C++ joins the packets
-- of a USB SysEx and parses the byte streams of serial and UDP MIDI
-- (CMIDIParser, as MIDI 1.0 says). The PC keyboard arrives as raw key
-- reports, which pckeyboard.lua turns into notes. Channels are 1-16 here
-- and in the hooks (channels.lua).
--
-- MIDI thru stays in C++ (it runs as the message arrives, in the IRQ for
-- USB); its routes (M.ThruRoutes) are set here (midi.set_thru: from the settings, the
-- menu or a performance). The PC keyboard's notes go back through C++
-- (md_midi_inject), for its trace and thru, and so come back here.
--   midi.configure(cfg)            settings from minidexed.lua (config.lua)
--   midi.latency                   note latency statistics, see below
--   midi.send(device, data, n [, cable])   send a message (hook midi.out)
--   midi.play(status, d1, d2)      handle a message as if received, without
--                                  the hooks (for scripts that make notes)
--   midi.panic()                   silence every TG and reset its controllers
--   midi.send_program(tg)          a TG's bank and program out (midi.program_out)
--   midi.set_thru(route, from, to) MIDI thru route 1 or 2 ("" or nil: off)
--   midi.thru[route]               { from, to } as set now
--   midi.thru_settings[route]      ... and as the settings have them
--
-- Panic messages are handled before any script sees them, so that they
-- always work: All Sound Off (CC 120), Reset All Controllers (CC 121) and
-- All Notes Off (CC 123) on their channel, and System Reset (FF) for every
-- TG; System Reset also cancels every timed task (sched.lua, tempo.lua),
-- stops every curve (curves.lua), clears the modulation (modmatrix.lua) and
-- puts the scripts back as at boot (scripts.reset): M.ResetSteps, a list
-- modules may add to. Scripts then get the midi.panic hook (to clear their
-- own state, such as held notes); the other hooks do not see these
-- messages.
--
-- Scripts see and change the messages through the hooks midi.in, the
-- per-type midi.note_on, midi.cc, ... and midi.after (hooks.lua). A change
-- that leaves no message is undone and reported (repair, below).

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local events = require "events"
local pckeyboard = require "pckeyboard"
local performance = require "performance"
local hooks = require "hooks"
local ui = require "ui"
local learn = require "learn"
local display = require "display"

local band, bor, rshift, lshift = bit.band, bit.bor, bit.rshift, bit.lshift
local floor = math.floor
local N = native
local tuning = require "tuning"
local S = require "synth"
local md_keydown, md_keyup, tg_channel = N.md_keydown, N.md_keyup, S.channel
local md_keydown_at, md_keyup_at = N.md_keydown_at, N.md_keyup_at
local play_delay = 0	-- us: midi.play's delay, while it plays
local velocity_curves = require("response").velocity	-- [tg]: 128 velocities, or nil
local md_tg_count, md_clock_us = N.md_tg_count, N.md_clock_us

local M = {}

-- Message types (status >> 4)
local NoteOff, NoteOn, ControlChange, ProgramChange = 0x8, 0x9, 0xB, 0xC
local ChannelAftertouch, PitchBend = 0xD, 0xE
local SysEx, SysExEnd = 0xF0, 0xF7
local SystemReset = 0xFF

local channels = require "channels"
local Omni, Disabled = channels.Omni, channels.Disabled
local EvKeys = 2			-- md_event.kind: MD_EV_KEYS
local MaxSysEx = 4104		-- CMIDIParser::MaxSysEx (a DX7 bank dump)

-- A TG's performance controls (md_tg_control, CMiniDexed::TTGControl)
M.Control = {
	sustain = 0, sostenuto = 1, hold = 2, panic = 3, notes_off = 4,
	modwheel = 5, breath = 6, foot = 7, aftertouch = 8, refresh = 9,
}
local C = M.Control
local md_tg_control = N.md_tg_control

local log = require("util").logger("midi")

-- C's maplong (integer division truncates toward zero)
local function maplong(x, in_min, in_max, out_min, out_max)
	local q = (x - in_min) * (out_max - out_min) / (in_max - in_min)
	return (q < 0 and -floor(-q) or floor(q)) + out_min
end

---------------------------------------------------------------------------
-- Settings

local settings = {
	rx_program_change = true,
}
M.settings = settings

local function detune(tg, v)
	-- 0 is no detune; 1..127 is -99..99 cents
	S.md_master_tune(tg, v == 0 and 0 or maplong(v, 1, 127, -99, 99))
end

-- MIDI thru: { from, to } device names per route ("": off); what the
-- routes do not pass on (1: the clock, 2: active sensing; md_midi_thru)
M.thru_ignore = 0
M.ThruRoutes = require("config").ThruRoutes	-- (CMIDIDevice::ThruRoutes, from C++)
M.thru, M.thru_settings = {}, {}
for route = 1, M.ThruRoutes do M.thru[route], M.thru_settings[route] = { "", "" }, { "", "" } end

function M.set_thru(route, from, to)
	if not M.thru[route] then return end
	from, to = from or "", to or ""
	if from == "" or to == "" then from, to = "", "" end
	M.thru[route] = { from, to }
	N.md_midi_thru(route - 1, from, to, M.thru_ignore)
end

-- Applies the MIDI settings of a configuration (config.lua) table
function M.configure(cfg)
	M.thru_ignore = (cfg.midi.thru_ignore_clock and 1 or 0)
		      + (cfg.midi.thru_ignore_active_sensing and 2 or 0)
	for route = 1, M.ThruRoutes do
		local t = cfg.midi.thru[route]
		M.thru_settings[route] = { t and t.from or "", t and t.to or "" }
		M.set_thru(route, M.thru_settings[route][1], M.thru_settings[route][2])
	end

	settings.rx_program_change = cfg.midi.program_change
	settings.program_out = cfg.midi.program_out
	N.md_midi_ignore_all_notes_off(cfg.midi.ignore_all_notes_off and 1 or 0)
	settings.dump = cfg.debug.midi_dump
	M.set_cc(cfg.midi.cc)
	-- the MIDI LED: C++'s MIDI handler flashes it
	N.md_midi_led(cfg.midi_led.pin or 0, cfg.midi_led.flash, cfg.midi_led.active_low and 1 or 0)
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
local function control(kind)
	return function(tg, v) md_tg_control(tg, kind, v) end
end
local function refresh(kind)		-- a controller the voice follows
	return function(tg, v)
		md_tg_control(tg, kind, v)
		md_tg_control(tg, C.refresh, 0)
	end
end
local function switch(set)
	return function(tg, v) set(tg, v >= 64 and 1 or 0) end
end

-- Reset All Controllers (RP-015): the wheels, pedals and pressure to rest
-- (CMiniDexed::ResetControllers, as CC 121 and System Reset do)
function M.reset_controllers(tg) N.md_reset_controllers(tg) end

-- What a CC can set on a TG (midi.cc names them): [name] =
-- function(tg, value, tg_channel, channel). A TG setting of the
-- performance file (lua/perf.lua) is one too, by its path ("cutoff",
-- "pitch_bend.range"): a number is scaled from 0-127 to its range, a
-- true/false (or one of two choices) is off below 64.
M.CCTargets = {
	mod_wheel = refresh(C.modwheel),
	breath_control = refresh(C.breath),
	foot_control = refresh(C.foot),
	expression = function(tg, v) S.md_expression(tg, v) end,
	bank_msb = tgv(S.md_bank_msb),
	bank_lsb = tgv(S.md_bank_lsb),
	sustain = switch(control(C.sustain)),
	sostenuto = switch(control(C.sostenuto)),
	hold = switch(control(C.hold)),
	detune = detune,		-- 0 is none
}

-- The channel mode messages (CCs 124-127), always. The panics (120, 121,
-- 123) are C++'s (CMiniDexed::Panic): each device takes them as they
-- arrive, and midi.play passes them there.
M.ChannelMode = {
	[124] = function(tg, v, tgch, ch)	-- omni off: back to the previous channel
		if tgch == Omni then
			local prev = S.md_midi_prev_channel(tg)
			S.md_midi_channel(tg, prev ~= Disabled and prev or ch)
		end
	end,
	[125] = function(tg) S.md_midi_channel(tg, Omni) end,
	[126] = function(tg) S.md_mono(tg, 1) end,
	[127] = function(tg) S.md_mono(tg, 0) end,
}

-- A TG target's handler (function(tg, value, tg_channel, channel)), or nil
function M.cc_target(name)
	if M.CCTargets[name] then return M.CCTargets[name] end
	for _, row in ipairs(require("perf").tg_schema) do
		if row.param and row[1] == name then
			local set = S["md_" .. row.param]
			if not set then		-- a controller's pitch, amplitude, EG bias
				local path = row[1]
				return function(tg, v) S.set(tg, path, v >= 64) end
			elseif row[2] == "bool" or (row[2] == "choice" and #row.choices == 2) then
				return switch(set)
			elseif row[2] == "number" and row.min == 0 and row.max == 127 then
				return tgv(set)
			elseif row[2] == "number" then
				local lo, hi = row.min, row.max
				return function(tg, v) set(tg, maplong(v, 0, 127, lo, hi)) end
			end
		end
	end
end

-- A target that is not a TG's on the CC's channel: "tgN.name" (TG N),
-- "all.name" (every TG) or an effect's parameter ("reverb.size", scaled
-- from 0-127 to its range). function(value), or nil.
local function any_channel_target(name)
	local which, rest = name:match("^(tg%d+)%.(.+)$")
	if not which then which, rest = name:match("^(all)%.(.+)$") end
	local set = rest and M.cc_target(rest)
	if set and which == "all" then
		return function(v)
			for tg = 1, md_tg_count() do set(tg, v, Omni, 0) end
		end
	elseif set then
		local tg = tonumber(which:sub(3))
		return function(v)
			if tg <= md_tg_count() then set(tg, v, Omni, 0) end
		end
	end
	local fx = require "fx"
	local effect, param = name:match("^([%w_]+)%.(.+)$")
	if effect and select(2, fx.find(effect, param)) then
		return function(v) fx.set_unit(effect, param, v / 127) end
	end
end

-- The CC map (midi.cc: { [cc] = target }): M.cc[cc] =
-- function(tg, value, tg_channel, channel) for the TGs on the CC's
-- channel, M.cc_any[cc] = function(value) on any channel a TG listens to.
-- The actions and buttons ("action:NAME", { click = ... }) are ui.lua's.
function M.set_cc(map)
	local cc, any = {}, {}
	for n, f in pairs(M.ChannelMode) do cc[n] = f end
	for n, name in pairs(map) do
		if type(name) == "string" and not name:match("^action:") then
			local set = M.cc_target(name)
			if set then
				cc[n] = set
			else
				any[n] = any_channel_target(name)
				if not any[n] then
					print(("midi.cc: [%d] = %q is not a TG setting, an effect's or an action"):format(n, name))
				end
			end
		end
	end
	M.cc, M.cc_any = cc, any
end
M.set_cc(require("config").default("midi.cc"))

---------------------------------------------------------------------------
-- SysEx

-- TX816/TX216 performance parameters: F0 43 1n 04 pp vv F7, n = the TG's
-- channel. [pp] = function(tg, value)
local function sens(set)		-- 0..15 to 0..99
	return function(tg, v) set(tg, floor(v * 99 / 15)) end
end
M.tx816 = {
	[2] = function(tg, v) S.md_mono(tg, v ~= 0 and 1 or 0) end,
	[3] = S.md_pb_range,
	[4] = S.md_pb_step,
	[5] = S.md_porta_time,
	[6] = S.md_porta_gliss,
	[7] = S.md_porta_mode,
	[9] = sens(S.md_mw_range),
	[10] = S.md_mw_target,
	[11] = sens(S.md_fc_range),
	[12] = S.md_fc_target,
	[13] = sens(S.md_at_range),
	[14] = S.md_at_target,
	[15] = sens(S.md_bc_range),
	[16] = S.md_bc_target,
	[26] = function(tg, v)
		-- Output level attenuator 0..7, exponential as on the TX816:
		-- 7=127, 6=63, ... 1=1, and 0 is like 1 (never silent)
		local a = band(v, 7)
		S.md_volume(tg, a == 0 and 1 or rshift(127, 7 - a))
	end,
	[64] = function(tg, v)	-- master tuning (the TX816 has -75..75 cents)
		S.md_master_tune(tg, maplong(v, 1, 127, -37, 37))
	end,
}

local voice_dump = ffi.new("uint8_t[163]")
local program_msg = ffi.new("uint8_t[3]")

-- Sends a message out of a device, unless a midi.out hook drops it.
-- data: a uint8_t pointer, or a Lua string. Returns true if sent, else
-- false and "dropped" (a hook) or "no device".
local send_buf = ffi.new("uint8_t[?]", MaxSysEx)
function M.send(device, data, n, cable)
	if type(data) == "string" then
		n = math.min(n or #data, MaxSysEx)
		ffi.copy(send_buf, data, n)
		data = send_buf
	end
	cable = cable or 0
	if hooks.lists["midi.out"] and hooks.run("midi.out", device, data, n, cable) then
		return false, "dropped"
	end
	if N.md_midi_send(device, data, n, cable) == 0 then return false, "no device" end
	return true
end
local send = M.send

-- A TG's bank (CC 0 and 32) and program out of the midi.program_out
-- device, on its channel (the menus call it when they change a voice, so
-- that a DAW or a controller can follow)
function M.send_program(tg)
	local device = settings.program_out
	local ch = tg_channel(tg)
	if not device or device == "" or type(ch) ~= "number" then return end
	local bank = S.get(tg, "bank") - 1		-- (MIDI bank select from 0)
	program_msg[0], program_msg[1], program_msg[2] = 0xB0 + ch - 1, 0, rshift(bank, 7)
	send(device, program_msg, 3)
	program_msg[1], program_msg[2] = 32, band(bank, 127)
	send(device, program_msg, 3)
	program_msg[0], program_msg[1] = 0xC0 + ch - 1, S.get(tg, "voice") - 1
	send(device, program_msg, 2)
end

local function send_voice(tg, device, cable)
	S.voice_dump(tg, voice_dump)
	send(device, voice_dump, 163, cable)	-- (no results: see voice_sysex)
end

local Algorithm = require("voices").Algorithm	-- a change stops the notes

local SysExErrors = {
	[-1] = "end status byte not detected", [-2] = "vendor not Yamaha",
	[-3] = "unknown parameter change", [-4] = "unknown voice or function",
	[-5] = "not a voice bulk upload", [-6] = "wrong voice bulk upload length",
	[-7] = "voice checksum error", [-8] = "not a bank bulk upload",
	[-9] = "wrong bank bulk upload length", [-10] = "bank checksum error",
	[-11] = "unknown message",
}

-- Dexed voice SysEx for one TG (CMIDIDevice::HandleSystemExclusive);
-- "bank" for a bank, or nil and why it was refused
local function voice_sysex(tg, data, n, device, cable)
	if n == 5 and data[1] == 0x43 then	-- F0 43 2n ff F7: a dump request
		if data[3] == 0x00 then return send_voice(tg, device, cable) end
		if data[3] == 0x09 then return end	-- a bank: not supported
	end
	local r = S.sysex_check(tg, data, n)
	if r == 100 then			-- one voice
		S.sysex_voice_load(tg, data)
	elseif r == 200 then			-- a bank: saved as a new one
		local index, err = S.sysex_bank_add(data)
		if index then
			log("bank received: saved as bank %d", index)
		else
			log("bank received, not saved: %s", tostring(err))
		end
		return "bank"
	elseif r == 455 then			-- operators enabled
		S.md_op_mask(tg, data[5])
	elseif r >= 300 and r < 500 then	-- voice parameter change
		local offset = data[4] + band(data[3], 3) * 128
		S.sysex_voice_data(tg, offset, data[5])
		if offset == Algorithm then md_tg_control(tg, C.notes_off, 0) end
	elseif r >= 500 and r < 600 then	-- voice request
		send_voice(tg, device, cable)
	elseif SysExErrors[r] then
		return nil, SysExErrors[r]
	end
end

-- SysEx for the TGs on the channel of byte 2 (or omni). One that no TG
-- takes is logged once, not once a TG.
local function tg_sysex(data, n, device, cable)
	local channel = band(data[2], 15) + 1
	local refused, refusals
	-- a TX816 parameter: F0 43 1n 04 pp vv F7, all of it checked
	local tx816 = n == 7 and data[1] == 0x43 and band(data[2], 0xF0) == 0x10
		      and data[3] == 0x04 and data[6] == SysExEnd
	for tg = 1, md_tg_count() do
		local tgch = tg_channel(tg)
		if tgch == channel or tgch == Omni then
			if tx816 then
				local set = M.tx816[data[4]]
				if set then set(tg, data[5]) end
			else
				-- a dump request is answered once, by the first TG;
				-- a bank is saved once
				local r, err = voice_sysex(tg, data, n, device, cable)
				if err then
					refused, refusals = refused or err, (refusals or 0) + 1
				end
				if r == "bank" or n == 5 then break end
			end
		end
	end
	if refused then
		log("SysEx refused: %s (%d TG%s)", refused, refusals, refusals > 1 and "s" or "")
	end
end

---------------------------------------------------------------------------
-- Messages

local matches = channels.matches	-- (selector, channel)

-- Synth-wide handling, before the TGs. Returns true if the message was
-- used up (no TG gets it).
local function global(kind, ch, data, n)
	local d1, d2 = data[1], data[2]
	local perf = S.md_global_get(S.G.PerformanceSelectChannel)
	if kind == ControlChange then
		if n < 3 then return false end
		-- a CC learnt (learn.lua) moves its parameter, and no TG gets it
		if learn.cc(ch, d1, d2) then return true end
		if matches(perf, ch) then
			-- the performance bank and the master volume, not also the
			-- TGs' voice bank and volume
			if d1 == 0 then
				performance.bank_msb(d2)
				return true
			elseif d1 == 32 then
				performance.bank_lsb(d2)
				return true
			elseif d1 == 7 then
				N.md_master_volume(d2 / 127)
				return true
			end
		end
		-- a MIDI button's CC presses the button, and no TG gets it
		if ui.midi_button(ch, kind, d1, d2) then return true end
	elseif kind == NoteOn or kind == NoteOff then
		if n >= 3 and ui.midi_button(ch, kind, d1, d2) then return true end
	elseif kind == ProgramChange then
		if settings.rx_program_change and matches(perf, ch) then
			performance.program(d1)
		end
	end
	return false
end

-- A channel message for one TG. Returns "system" for a CC that is not a
-- TG's: it may be one for any channel (M.cc_any).
local tgs = S.tgs
local function tg_message(tg, tgch, kind, ch, data, n)
	local d1, d2 = data[1], data[2]
	if kind == NoteOn or kind == NoteOff then
		if n < 3 then return end
		-- the note filter: every Nth note number only (synth.note_filter)
		local s = tgs[tg]
		if s.note_every > 1 and d1 % s.note_every ~= s.note_offset then return end
		if kind == NoteOff or d2 == 0 then
			if play_delay > 0 then md_keyup_at(tg, d1, play_delay)
			else md_keyup(tg, d1) end
		elseif d2 <= 127 then
			local curve = velocity_curves[tg]
			if curve then d2 = curve[d2] end
			if play_delay > 0 then md_keydown_at(tg, d1, d2, play_delay)
			else md_keydown(tg, d1, d2) end
		end
	elseif kind == ControlChange then
		if n < 3 then return end
		local set = M.cc[d1]
		if not set then return "system" end
		set(tg, d2, tgch, ch)
	elseif kind == ChannelAftertouch then
		md_tg_control(tg, C.aftertouch, d1)
		md_tg_control(tg, C.refresh, 0)
	elseif kind == ProgramChange then
		if settings.rx_program_change
		   and S.md_global_get(S.G.PerformanceSelectChannel) == Disabled then
			S.md_program(tg, d1)
		end
	elseif kind == PitchBend then
		if n < 3 then return end
		S.md_pitchbend(tg, bor(d1, lshift(d2, 7)) - 0x2000)
	end
end

-- The synth-wide SysEx messages, tried in order before the TGs' (voice and
-- parameter) SysEx. A message matches an entry if it has the length (n, or
-- at least min) and each byte given in bytes (index from 0: a value, or a
-- list of values); fn(data, n) then returns true if it used the message up
-- (no other entry and no TG gets it). Scripts may add entries.
M.sysex = {
	{ name = "tx816_channel", n = 7,	-- F0 43 1n 04 01 cc F7: TG n+1 to channel cc
	  bytes = { [1] = 0x43, [3] = 0x04, [4] = 0x01, [6] = SysExEnd },
	  fn = function(data)
		S.md_midi_channel(band(data[2], 15) + 1, band(data[5], 15) + 1)
		return true
	  end },
	{ name = "master_volume", n = 8,	-- F0 7F 7F 04 01 ll hh F7 (device control)
	  bytes = { [1] = 0x7F, [2] = 0x7F, [3] = 0x04, [4] = 0x01, [7] = SysExEnd },
	  fn = function(data)
		local v = bor(band(data[5], 0x7F), lshift(band(data[6], 0x7F), 7))
		N.md_master_volume(v / 16384)
		return true
	  end },
	{ name = "tuning", min = 8,		-- MIDI Tuning Standard: every TG (tuning.lua)
	  bytes = { [1] = { 0x7E, 0x7F }, [3] = 0x08 },
	  fn = tuning.mts },
}

local function sysex_matches(e, data, n)
	if n ~= (e.n or n) or n < (e.min or 0) then return false end
	for i, want in pairs(e.bytes) do
		local b = data[i]
		if type(want) == "table" then
			local any = false
			for _, w in ipairs(want) do any = any or b == w end
			if not any then return false end
		elseif b ~= want then
			return false
		end
	end
	return true
end

-- Routing by device: [tg] = { [device name] = true }, or nil (any device).
-- Messages played by scripts ("script") and the panic CCs reach every TG.
local tg_devices = {}
local tg_device_text = {}
local PanicCC = { [120] = true, [121] = true, [123] = true }

-- midi.tg_device(tg, text): the TG takes channel messages only from these
-- devices ("umidi1" or "umidi1,ttyS1"); nil or "": from any
function M.tg_device(tg, text)
	if text == nil or text == "" or text == "any" then
		tg_devices[tg], tg_device_text[tg] = nil, nil
		return
	end
	local set = {}
	for name in tostring(text):gmatch("[^,%s]+") do set[name] = true end
	tg_devices[tg], tg_device_text[tg] = set, text
end

-- The TG's devices as set ("" for any)
function M.tg_device_text(tg)
	return tg_device_text[tg] or ""
end

local function base(device, data, n, cable)
	local status = data[0]
	if status == SystemReset then return N.md_midi_panic(data, 1) end
	if n < 2 then return end

	local kind, ch = rshift(status, 4), band(status, 15) + 1
	if kind == ControlChange and n >= 3 and PanicCC[data[1]] then	-- (played: midi.play)
		return N.md_midi_panic(data, 3)
	end

	if status == SysEx then
		for _, e in ipairs(M.sysex) do
			if sysex_matches(e, data, n) and e.fn(data, n) then
				return
			end
		end
	end

	if global(kind, ch, data, n) then return end

	if status == SysEx then
		return tg_sysex(data, n, device, cable)
	end

	local any_device = device == "script"
	local checked = false
	for tg = 1, md_tg_count() do
		local tgch = tg_channel(tg)
		local only = tg_devices[tg]
		if (tgch == ch or tgch == Omni)
		   and (only == nil or any_device or only[device])
		   and tg_message(tg, tgch, kind, ch, data, n) == "system"
		   and not checked then
			-- The CCs for any channel work on the channels that
			-- TGs listen to (not on every channel, where other
			-- instruments may be). Once handled, no TG gets it.
			checked = true
			local sys = M.cc_any[data[1]]
			if sys then
				sys(data[2])
				return
			end
		end
	end
end

-- The per-type hook points, by status >> 4 (SysEx and system: by status)
local TypePoints = {
	[NoteOff] = "midi.note_off", [NoteOn] = "midi.note_on",
	[0xA] = "midi.poly_aftertouch", [ControlChange] = "midi.cc",
	[ProgramChange] = "midi.program", [ChannelAftertouch] = "midi.aftertouch",
	[PitchBend] = "midi.pitchbend",
}
local hook_lists, run = hooks.lists, hooks.run
local msg = {}

-- Runs the per-type hooks: true if one used the message up, else the
-- point if hooks ran (nil if none)
local function typed(device, data, n, cable)
	local status = data[0]
	local point
	if status >= 0xF0 then
		point = status == SysEx and "midi.sysex" or "midi.system"
	else
		local kind = rshift(status, 4)
		if kind == NoteOn and n >= 3 and data[2] == 0 then kind = NoteOff end
		point = TypePoints[kind]
	end
	if not point or not hook_lists[point] then return nil end
	msg.device, msg.data, msg.n, msg.cable = device, data, n, cable
	local r
	if status >= 0xF0 then
		r = run(point, msg)
	else
		local ch, d1, d2 = band(status, 15) + 1, data[1], data[2]
		if point == "midi.pitchbend" then
			r = run(point, ch, bor(d1, lshift(d2, 7)) - 0x2000, msg)
		elseif point == "midi.program" or point == "midi.aftertouch" then
			r = run(point, ch, d1, msg)
		else
			r = run(point, ch, d1, d2, msg)
		end
	end
	return r and true or point
end

-- Script upload over SysEx (scripts.lua): F0 7D 4D 44 ...
local scripts_sysex
local function is_script_sysex(data, n)
	return n >= 6 and data[0] == SysEx and data[1] == 0x7D and data[2] == 0x4D
	       and data[3] == 0x44
end

-- Every TG silent and its controllers at rest (System Reset)
local reset_buf = ffi.new("uint8_t[1]", 0xFF)
function M.panic() N.md_midi_panic(reset_buf, 1) end

-- A panic message from a device: the TGs were silenced as it arrived
-- (CMiniDexed::Panic); Lua's own state, then the midi.panic hooks
-- (status: FF, or the CC's status byte; cc: 120, 121, 123 or nil)
local fault			-- fault.lua, required when first needed

-- What System Reset puts back, in order, after the TGs: { name, fn }. Each
-- runs on its own (fault.call): one that fails does not stop the others.
-- A module (or SD:/lua/startup.lua) may add its own; a script uses the
-- midi.panic hook, which goes with the script.
M.ResetSteps = {
	{ "unmute", function()		-- muted (actions.lua): heard again
		if N.md_mute(-1) == 1 then N.md_mute(0) end
	end },
	{ "sched", function() require("sched").cancel_all() end },	-- no delayed note plays after it
	{ "tempo", function() require("tempo").cancel_all() end },
	{ "modmatrix", function() require("modmatrix").clear() end },	-- a performance sets it again
	{ "curves", function() require("curves").stop_all() end },	-- the settings apply again
	{ "scripts", function() require("scripts").reset() end },	-- as at boot (after the
									-- above: theirs start again)
}

local function panic(device, data, n, input)
	local status = data[0]
	if input then N.md_midi_panic(data, n) end	-- (midi.input: not from a device)
	if status == SystemReset then
		fault = fault or require("fault")
		for _, step in ipairs(M.ResetSteps) do fault.call("reset " .. step[1], step[2]) end
	end
	if hook_lists["midi.panic"] then
		if status == SystemReset then
			run("midi.panic", nil, nil, device)
		else
			run("midi.panic", band(status, 15) + 1, data[1], device)
		end
	end
end

-- The data bytes a status byte takes: nil for SysEx (any), false for no
-- message (a data byte, or a status the MIDI spec leaves undefined)
local function data_bytes(status)
	if status < 0x80 then return false end
	if status < 0xF0 then
		local kind = rshift(status, 4)
		return (kind == ProgramChange or kind == ChannelAftertouch) and 1 or 2
	end
	if status == SysEx then return nil end
	if status == 0xF1 or status == 0xF3 then return 1 end
	if status == 0xF2 then return 2 end
	if status == 0xF4 or status == 0xF5 or status == SysExEnd or status == 0xF9
	   or status == 0xFD then
		return false
	end
	return 0
end

-- The length of a message of status given as numbers (midi.play,
-- midi.input): its data bytes and the status; 3 if it has no fixed length
local function length(status)
	local d = data_bytes(status)
	return d and d + 1 or 3
end

-- After a point's hooks: a message a hook changed into one that is not
-- (a data byte over 127, a status without its bytes) is put back as it
-- came and reported: a filter gone wrong is no reason for silence, nor for
-- note 200 reaching the TGs. (Changing a message into another is fine,
-- and returning true still uses it up.)
local function repair(point, data, n, o0, o1, o2)
	if data[0] == o0 and (n < 2 or data[1] == o1) and (n < 3 or data[2] == o2) then
		return
	end
	local need = data_bytes(data[0])
	if need ~= false and n >= (need or 0) + 1
	   and (need == nil or need < 1 or data[1] < 0x80)
	   and (need == nil or need < 2 or data[2] < 0x80) then
		return
	end
	local owners = {}
	for _, e in ipairs(hook_lists[point] or {}) do owners[#owners + 1] = hooks.describe(e) end
	fault = fault or require("fault")
	fault.report(point, ("a hook (%s) left %02X %02X %02X, not a message: played as it came")
		     :format(table.concat(owners, ", "), data[0], n > 1 and data[1] or 0,
			     n > 2 and data[2] or 0))
	data[0] = o0
	if n > 1 then data[1] = o1 end
	if n > 2 then data[2] = o2 end
end

-- input: from midi.input, not a device (C++ has not seen it)
local function message(device, data, n, cable, input)
	local status = n >= 1 and data[0] or 0
	if status == SystemReset or (n >= 3 and rshift(status, 4) == ControlChange
				     and PanicCC[data[1]]) then
		return panic(device, data, n, input)
	end
	if is_script_sysex(data, n) then
		scripts_sysex = scripts_sysex or require("scripts").sysex
		return scripts_sysex(device, data, n, cable)
	end
	if n >= 1 and n <= 3 then		-- (SysEx: as the hooks leave it)
		local o0, o1, o2 = data[0], n > 1 and data[1] or 0, n > 2 and data[2] or 0
		if hook_lists["midi.in"] then
			if run("midi.in", device, data, n, cable) then return end
			repair("midi.in", data, n, o0, o1, o2)
		end
		local point = typed(device, data, n, cable)
		if point == true then return end
		if point then repair(point, data, n, o0, o1, o2) end
	else
		if hook_lists["midi.in"] and run("midi.in", device, data, n, cable) then return end
		if n >= 1 and typed(device, data, n, cable) == true then return end
	end
	base(device, data, n, cable)
	if hook_lists["midi.after"] then run("midi.after", device, data, n, cable) end
end

-- midi.play(status, d1, d2, delay_ms): the built-in handling of a message,
-- as if it came from device "script", without the hooks. With delay_ms, its
-- notes sound that much later, to 1.3 ms (a 64-frame block): finer than
-- sched, for strums, micro-delays and humanising. Other messages act at once.
local play_buf = ffi.new("uint8_t[3]")
function M.play(status, d1, d2, delay_ms)
	play_buf[0], play_buf[1], play_buf[2] = status, d1 or 0, d2 or 0
	local n = length(status)
	if delay_ms and delay_ms > 0 then
		play_delay = floor(delay_ms * 1000 + 0.5)
		local ok, err = pcall(base, "script", play_buf, n, 0)
		play_delay = 0
		if not ok then error(err, 0) end
	else
		base("script", play_buf, n, 0)
	end
end

-- debug.midi_dump: each message in the log (not the clock or active
-- sensing), SysEx 16 bytes a line
local function dump(data, n, cable)
	if n == 1 and (data[0] == 0xF8 or data[0] == 0xFE) then return end
	local hex = {}
	for i = 0, n - 1 do hex[#hex + 1] = ("%02X"):format(data[i]) end
	if n <= 3 then
		log("MIDI%d: %s", cable, table.concat(hex, " "))
		return
	end
	log("MIDI%d: %d bytes", cable, n)
	for i = 1, n, 16 do
		log("%04d: %s", i - 1, table.concat(hex, " ", i, math.min(i + 15, n)))
	end
end

local activity = display.activity
local tempo_in = require("tempo").midi_in
local function handle(event, data, n)
	if settings.dump then dump(data, n, event.cable) end
	if event.late ~= 0 then return end	-- Lua was busy: too late to play
	local status = data[0]
	if status >= 0xF8 then				-- clock, start, stop... (tempo.lua)
		tempo_in(status, event.time)
	elseif status == 0xF2 and n >= 3 then		-- song position
		tempo_in(status, event.time, data[1], data[2])
	end
	local kind = rshift(status, 4)
	if (kind == NoteOn or kind == NoteOff) and n >= 3 then
		record(event.time)
		activity("note")
	elseif kind == ControlChange then
		activity("cc")
	end
	message(events.device_name(event.device), data, n, event.cable)
end

-- midi.input(device, status, d1, d2) or midi.input(device, bytes): a
-- message handled as if it came in from device ("virtual" if nil): the
-- panic handling, midi.in and the other hooks, then the built-in handling,
-- as for a MIDI input (midi.play skips the hooks). bytes: a string, for
-- SysEx. For bridges from other protocols, scripts whose notes other
-- scripts should see, and tests.
-- A buffer per depth: a hook that inputs a message while one is handled
-- does not change the one before
local input_bufs, input_depth = {}, 0
function M.input(device, status, d1, d2)
	if type(status) == "string" then
		local n = #status
		local data = ffi.new("uint8_t[?]", n)
		ffi.copy(data, status, n)
		return message(device or "virtual", data, n, 0, true)
	end
	local n = length(status)
	input_depth = input_depth + 1
	local data = input_bufs[input_depth]
	if not data then
		data = ffi.new("uint8_t[3]")
		input_bufs[input_depth] = data
	end
	data[0], data[1], data[2] = status, d1 or 0, d2 or 0
	local ok, err = pcall(message, device or "virtual", data, n, 0, true)
	input_depth = input_depth - 1
	if not ok then error(err, 0) end
end

-- Raw input (the PC keyboard's key reports): a parser per device, made on
-- its first input
local parsers = {}

local function raw(event, data, n)
	if event.kind ~= EvKeys then return end
	local p = parsers[event.device]
	if not p then
		local name = events.device_name(event.device)
		p = pckeyboard.new(function(msg, len)
			N.md_midi_inject(name, msg, len, 0)
		end)
		parsers[event.device] = p
	end
	p(data, n)
end

-- Every device's messages and raw input come here
function M.start(cfg)
	events.on_event(handle)
	events.on("raw", raw)
	M.configure(cfg)
end

-- The settings this module applies at once when they change (config.set)
local on_change = require("config").on_change
on_change({ "midi.thru", "midi.thru_ignore_clock", "midi.thru_ignore_active_sensing",
	    "midi.program_change", "midi.program_out", "midi.ignore_all_notes_off", "debug.midi_dump", "midi_led" }, M.configure)
on_change("midi.cc", function(cfg)	-- the TGs' CCs, and the MIDI buttons
	M.configure(cfg)
	ui.configure(cfg)
end)

return M
