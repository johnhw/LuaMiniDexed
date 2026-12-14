-- synth.lua: the state of the tone generators (TGs) and the global
-- parameters, the voice banks, bank select and program change.
--
-- Scripts set and read a TG's settings with M.set(tg, path, value) and
-- M.get(tg, path): by their path in a performance file ("volume",
-- "pitch_bend.range"), in the file's form (TGs from 1; voice 1-32; channel
-- 1-16, "omni" or "off"; portamento.mode "full_time"; switches true and
-- false). The getters answer from here: this is the only copy of the state.
--
-- Underneath, the setters M.md_<name>(tg, value) other modules call (MIDI
-- CCs, SysEx): C++'s parameters (core/tgparam.h), with C++'s numbers. They
-- call md_tg_param, which clamps, traces and applies the value, and keep
-- the value of a setting (clamped; an inactive TG's are not kept). Scripts
-- use M.set and M.get: the md_ names follow C++, and may change with it.

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local trace = require "trace"
local voices = require "voices"

local N = native
local M = {}

local band, bor, bxor, lshift, rshift = bit.band, bit.bor, bit.bxor, bit.lshift, bit.rshift

local channels = require "channels"
local Omni, Disabled = channels.Omni, channels.Disabled

-- The settings M.dump shows, in order: the voice and channel, and those
-- that are C++ parameters (perf.lua's rows with a param)
M.Names = { "bank", "voice", "channel" }
for _, row in ipairs(require("perf").tg_schema) do
	if row.param then M.Names[#M.Names + 1] = row[1] end
end

-- The synth-wide settings (M.global_get, M.global_set), by name, in the
-- order M.dump shows them; the menus and MIDI learn set them by name
M.Globals = { "performance_select_channel", "performance_bank" }

-- The TG parameters M.boot sets again from the state, in order, after the
-- defaults below: the engine's controllers as the stored parameters say
-- (each modulation source's range and target: perf.Controllers)
M.BootParams = { "pb_range", "pb_step" }
for _, c in ipairs(require("perf").Controllers) do
	M.BootParams[#M.BootParams + 1] = c[2] .. "_range"
	M.BootParams[#M.BootParams + 1] = c[2] .. "_target"
end
for _, name in ipairs { "pan", "reverb_send", "delay_send", "compressor" } do
	M.BootParams[#M.BootParams + 1] = name
end


-- [tg] = { bank (1-16384), bank_msb (as MIDI bank select sets it), voice
-- (1-32), volume, pan, master_tune, cutoff, resonance, channel,
-- prev_channel, reverb_send, pb_range, pb_step,
-- porta_mode, porta_gliss, porta_time, mono, mw_range, mw_target, ...,
-- note_low, note_high, note_shift }, for every TG (1 .. md_tg_max())
local tgs = {}
M.tgs = tgs
local globals = {}			-- [name] = value (M.global_set)
local active = 0			-- md_tg_count(): the TGs that store
local expand_pc = true			-- midi.expand_pc_across_banks
local auto_dump = false			-- midi.auto_voice_dump_on_pc
local dump_device = "ttyS1"		-- midi.voice_dump_device
local headerless = false		-- midi.headerless_sysex_voices
local banks = nil			-- voices.load()
local compressor = nil			-- sound.compressor: nil, or forced on or off
local voice_buf = ffi.new("uint8_t[156]")
local engine_buf = ffi.new("char[512]")
local dump_buf = ffi.new("uint8_t[163]")

local clamp = require("util").clamp

local function int(v)			-- as passed to an int parameter
	v = tonumber(v) or 0
	return v >= 0 and math.floor(v) or -math.floor(-v)
end

local function u8(v)			-- cast to uint8_t
	return band(int(v), 255)
end

---------------------------------------------------------------------------
-- The state

-- Every TG's state before the start-up: what the engine starts with
-- (CMiniDexed's constructor), for the inactive TGs too
M.initial = {
	bank = 1, bank_msb = 0, voice = 1, channel = Disabled, prev_channel = Disabled,
	note_low = 0, note_high = 127, note_shift = 0,
	note_every = 1, note_offset = 0,
	op_mask = 63,
	-- and the default of each TG parameter that is a setting (below)
}

local function init_state()
	active = N.md_tg_count()
	for tg = 1, N.md_tg_max() do
		local s = {}
		for k, v in pairs(M.initial) do s[k] = v end
		tgs[tg] = s
	end
	globals.performance_select_channel, globals.performance_bank = Disabled, 1
end

-- The settings synth.lua reads (again when they change: config.set)
function M.configure(cfg)
	expand_pc = cfg.midi.expand_pc_across_banks
	auto_dump = cfg.midi.auto_voice_dump_on_pc
	dump_device = cfg.midi.voice_dump_device
	headerless = cfg.midi.headerless_sysex_voices
	local forced = compressor
	compressor = cfg.sound.compressor
	if forced ~= compressor and tgs then		-- each TG's again, or forced
		for tg, s in pairs(tgs) do M.md_compressor(tg, s.compressor) end
	end
end

function M.start(cfg)
	M.configure(cfg)
	init_state()
	banks = voices.load(nil, headerless)
	for _, line in ipairs(banks.log) do print(line) end
end

---------------------------------------------------------------------------
-- The setters

-- The state of tg if it is active (C++'s setters ignore the others)
local function state(tg)
	if tg > active then return nil end
	return tgs[tg]
end

-- The redraws asked for, taken by menu.lua: M.Redraw (the screen) and
-- M.RedrawParameter (a parameter shown may have changed)
M.Redraw, M.RedrawParameter = 1, 2
local pending = 0
function M.parameter_changed() pending = bor(pending, M.RedrawParameter) end
function M.display_changed() pending = bor(pending, M.Redraw) end
function M.take_pending()
	local p = pending
	pending = 0
	return p
end
local changed = M.parameter_changed

-- The TG parameters (core/tgparam.h, in its order): [name] = { id, min,
-- max, default, setting }. A setting is kept in tgs[tg][name]; a controller
-- (expression, pitchbend) is not.
M.params = {}
do
	local info = ffi.new("md_param_info")
	local set = N.md_tg_param
	local id = 0
	while N.md_tg_param_info(id, info) ~= 0 do
		local p, name = id, ffi.string(info.name)
		local lo, hi = info.min, info.max
		local def = { id = p, min = lo, max = hi, default = info.def, setting = info.setting ~= 0 }
		M.params[name] = def
		if def.setting then
			M.initial[name] = def.default
			M["md_" .. name] = function(tg, v)
				set(tg, p, v)
				local s = state(tg)
				if s then
					s[name] = clamp(int(v), lo, hi)
					changed()
				end
			end
		else
			M["md_" .. name] = function(tg, v) set(tg, p, v) end
		end
		id = id + 1
	end
end

-- The TG's delay in ms, decimals allowed (C++ keeps hundredths of a ms and
-- rounds to the nearest sample); the state keeps ms
do
	local d = M.params.delay
	M.DelayMax = d.max / 100
	function M.md_delay(tg, ms)
		local v = clamp(math.floor((tonumber(ms) or 0) * 100 + 0.5), d.min, d.max)
		N.md_tg_param(tg, d.id, v)
		local s = state(tg)
		if s then
			s.delay = v / 100
			changed()
		end
	end
end

-- The compressor: as the settings force it (sound.compressor), if they
-- do; the state keeps the TG's own (a performance's, saved with it)
do
	local c = M.params.compressor
	function M.md_compressor(tg, on)
		local v = (on == true or (type(on) == "number" and on ~= 0)) and 1 or 0
		local forced = compressor == nil and v or (compressor and 1 or 0)
		N.md_tg_param(tg, c.id, forced)
		local s = state(tg)
		if s then
			s.compressor = v
			changed()
		end
	end
end

-- SetMIDIChannel (channels.lua's values: 1-16, omni, off; others are
-- ignored): going to omni remembers the channel for omni off
local ValidChannel = {}
for _, ch in ipairs(channels.All) do ValidChannel[ch] = true end

function M.md_midi_channel(tg, ch)
	if not ValidChannel[ch] then return end
	N.md_midi_channel(tg, channels.engine(ch))
	local s = state(tg)
	if s then
		if ch == Omni and s.channel ~= Omni then s.prev_channel = s.channel end
		s.channel = ch
		changed()
	end
end

---------------------------------------------------------------------------
-- The voice of each TG. The engine keeps it: md_tg_voice reads it,
-- md_voice_load loads a whole one (with all operators on) and
-- md_voice_write changes some bytes. The voice SysEx, the voice dump and
-- the menus' voice parameters are done here.

local NameOffset, NameSize = voices.NameOffset, voices.NameSize
local OpSize, OpsOn = voices.OpSize, voices.OpsOn
local OpEnable, NoOP = OpSize, 0	-- an operator's on/off; the voice's own (not an operator)
local read_buf = ffi.new("uint8_t[156]")
local write_buf = ffi.new("uint8_t[156]")
M.NoOP = NoOP

-- The voice of an active TG (in a buffer the next call reuses), else nil
local function voice_of(tg)
	if not state(tg) then return nil end
	N.md_tg_voice(tg, read_buf)
	return read_buf
end

local function write_byte(tg, offset, value)
	write_buf[0] = value
	N.md_voice_write(tg, offset, write_buf, 1)
end

-- The operator mask (bit 0: OP1)
function M.md_op_mask(tg, mask)
	N.md_op_mask(tg, mask)
	local s = state(tg)
	if s then s.op_mask = u8(mask) end
end

-- A whole voice (156 bytes, the engine uses 155), all operators on
function M.md_voice_load(tg, voice)
	N.md_voice_load(tg, voice)
	local s = state(tg)
	if s then s.op_mask = 63 end
end

-- Parameter p (the byte of its operator, or of the voice's own from
-- voices.Common) of operator op (1-6: OP1-OP6), or of the voice (op
-- NoOP); OpEnable is the operator's bit of the mask (bit 5: OP1). The
-- voice keeps OP6 first.
local function param_offset(op, p)
	return (op == NoOP and 6 or 6 - op) * OpSize + p
end

local function valid_param(op, p)
	return op >= 0 and op <= 6 and p >= 0 and p <= OpEnable
end

function M.md_voice_param_get(tg, op, p)
	local s = state(tg)
	if not s or not valid_param(op, p) then return 0 end
	if op ~= NoOP and p == OpEnable then
		return band(rshift(s.op_mask, 6 - op), 1)
	end
	return voice_of(tg)[param_offset(op, p)]
end

function M.md_voice_param_set(tg, op, p, value)
	local s = state(tg)
	if not s or not valid_param(op, p) then return end
	value = u8(value)
	trace.write("synth", "voice_set tg=%d op=%d offset=%d v=%d", tg, op, p, value)
	if op ~= NoOP and p == OpEnable then
		local mask = lshift(1, 6 - op)
		M.md_op_mask(tg, value ~= 0 and bor(s.op_mask, mask)
			or band(s.op_mask, bxor(mask, 255)))
	else
		write_byte(tg, param_offset(op, p), value)
	end
end

-- The voice name, up to 10 characters ("" for an inactive TG)
function M.md_voice_name(tg)
	local v = voice_of(tg)
	if not v then return "" end
	local n = 0
	while n < NameSize and v[NameOffset + n] ~= 0 do n = n + 1 end
	return ffi.string(v + NameOffset, n)
end

function M.md_voice_name_set(tg, name)
	if not state(tg) then return end
	trace.write("synth", "voice_name tg=%d name=%s", tg, name)
	ffi.fill(write_buf, NameSize)
	ffi.copy(write_buf, name, math.min(#name, NameSize))
	N.md_voice_write(tg, NameOffset, write_buf, NameSize)
end

-- The DX7 checksum of n bytes from first
local function checksum(data, first, n)
	local sum = 0
	for i = first, first + n - 1 do sum = sum - data[i] end
	return band(sum, 0x7F)
end

-- The codes of Dexed's checkSystemExclusive (midi.lua's SysExErrors): 100
-- one voice, 200 a bank, 300 + offset a voice parameter, else the function
-- parameter's number. 0 for an inactive TG.
function M.sysex_check(tg, msg, n)
	if not state(tg) then return 0 end
	if n < 2 or msg[n - 1] ~= 0xF7 then return -1 end
	if msg[1] ~= 0x43 then return -2 end
	if n == 7 then				-- parameter change
		local group = rshift(band(msg[3], 0x7C), 2)
		if group == 0 then
			return band(msg[4], 0x7F) + band(msg[3], 3) * 128 + 300
		elseif group == 2 then
			return msg[4]
		end
		return -3
	elseif n == 163 then			-- one voice
		if band(msg[3], 0x7F) ~= 0 then return -5 end
		if bor(lshift(msg[4], 7), msg[5]) ~= 0x9B then return -6 end
		return checksum(msg, 6, OpsOn) == msg[n - 2] and 100 or -7
	elseif n == 4104 then			-- a bank
		if band(msg[3], 0x7F) ~= 9 then return -8 end
		if bor(lshift(msg[4], 7), msg[5]) ~= 0x1000 then return -9 end
		return checksum(msg, 6, 4096) == msg[n - 2] and 200 or -10
	end
	return -11
end

-- A single voice dump (163 bytes, checked) loaded into a TG; name
-- characters above 126 become spaces
function M.sysex_voice_load(tg, msg)
	if not state(tg) then return end
	ffi.copy(write_buf, msg + 6, OpsOn)
	write_buf[OpsOn] = 0
	for i = NameOffset, NameOffset + NameSize - 1 do
		if write_buf[i] > 126 then write_buf[i] = 32 end
	end
	local name = ffi.string(write_buf + NameOffset, NameSize):match("^[^%z]*")
	trace.write("synth", "voice_load tg=%d name=%s", tg, name)
	M.md_voice_load(tg, write_buf)
	changed()
end

-- A voice parameter change: the byte at offset (0..155). The engine holds
-- each byte to its range (CMiniDexed::WriteVoice: an algorithm to 31, a
-- feedback to 7, a name character to 127); M.on_voice_edit(tg, offset,
-- value), if set, is told the value kept (the menus show it).
function M.sysex_voice_data(tg, offset, value)
	if not state(tg) then return end
	trace.write("synth", "voice_data tg=%d n=%d v=%d", tg, u8(offset), u8(value))
	if offset >= 0 and offset <= OpsOn then
		write_byte(tg, offset, band(u8(value), 0x7F))
		if M.on_voice_edit then M.on_voice_edit(tg, offset, voice_of(tg)[offset]) end
	end
	changed()
end

-- A single voice dump (163 bytes) of a TG's voice: INIT VOICE for an
-- inactive TG
function M.voice_dump(tg, out)
	local s = tgs[tg]
	if not s then return end
	ffi.copy(out + 6, voice_of(tg) or voices.InitVoice, OpsOn)
	out[0], out[1], out[2] = 0xF0, 0x43, channels.engine(s.channel)
	out[3], out[4], out[5] = 0x00, 0x01, 0x1B
	out[161], out[162] = checksum(out, 6, OpsOn), 0xF7
end

---------------------------------------------------------------------------
-- Voice banks (voices.lua, loaded by M.start), bank select and program
-- change, with the trace lines C++ wrote: the engine only gets the voice
-- (md_voice_load).

-- Banks are numbered from 1 (the number their file name starts with) and
-- voices from 1 (1-32), as the performance files and the menus have them

function M.bank_valid(bank)
	return voices.is_valid(banks, bank)
end

-- The next loaded bank up or down from bank, wrapping around
function M.bank_next(bank, up)
	if bank < 1 or bank > voices.MaxBank then return 1 end
	return up and voices.next_up(banks, bank) or voices.next_down(banks, bank)
end

function M.bank_name(bank)
	if bank < 1 or bank > voices.MaxBank then return "" end
	return voices.bank_name(banks, bank)
end

-- BankSelect: only a bank that is loaded
local function bank_select(tg, bank)
	trace.write("synth", "bank tg=%d bank=%d", tg, int(bank))
	bank = clamp(int(bank), 1, voices.MaxBank)
	local s = state(tg)
	if not s then return end
	if voices.is_valid(banks, bank) then
		s.bank = bank
		changed()
	end
end

-- MIDI bank select (CC 0 and 32): MSB and LSB 0-127; bank MSB * 128 +
-- LSB + 1
local function bank_msb(tg, msb)
	trace.write("synth", "bank_msb tg=%d msb=%d", tg, int(msb))
	local s = state(tg)
	if not s then return end
	s.bank_msb = clamp(int(msb), 0, 127)
end

local function bank_lsb(tg, lsb)
	trace.write("synth", "bank_lsb tg=%d lsb=%d", tg, int(lsb))
	local s = state(tg)
	if not s then return end
	bank_select(tg, lshift(s.bank_msb, 7) + clamp(int(lsb), 0, 127) + 1)
end

-- A voice (1-32) of the TG's bank, or of a bank after it
local function voice_select(tg, voice, offset)
	local s = state(tg)
	if not s then return end
	s.voice = voice
	M.md_voice_load(tg, voices.get_voice(banks, s.bank + (offset or 0), voice, voice_buf))
	-- the voice back out (midi.voice_dump_device), if the TG has a channel
	if auto_dump and type(s.channel) == "number" then
		M.voice_dump(tg, dump_buf)
		-- (midi.send: midi.lua requires this module)
		local _, why = require("midi").send(dump_device, dump_buf, 163, 0)
		if why == "no device" then
			print("No device found for name: " .. dump_device)
		end
	end
	changed()
end

-- MIDI program change (0-127): with midi.expand_pc_across_banks, programs
-- 32..127 are the voices of the next three banks (the TG's bank stays)
local function program_change(tg, program)
	trace.write("synth", "program tg=%d pgm=%d", tg, int(program))
	program = int(program)
	local offset = 0
	if expand_pc then
		program = clamp(program, 0, 127)
		offset = rshift(program, 5)
		program = program % 32
	else
		program = clamp(program, 0, 31)
	end
	voice_select(tg, program + 1, offset)
end

function M.md_bank_select(tg, bank)
	if tgs[tg] then bank_select(tg, bank) end
end

function M.md_bank_msb(tg, msb)
	if state(tg) then bank_msb(tg, msb) end
end

function M.md_bank_lsb(tg, lsb)
	if state(tg) then bank_lsb(tg, lsb) end
end

function M.md_program(tg, program)
	if tgs[tg] then program_change(tg, program) end
end

-- A TG's voice: n (1-32) of its bank (a performance file's voice)
function M.voice_select(tg, n)
	if not tgs[tg] then return end
	trace.write("synth", "voice tg=%d voice=%d", tg, int(n))
	voice_select(tg, clamp(int(n), 1, voices.PerBank))
end

-- The name of voice n (1-32) of a bank, as the bank has it
function M.bank_voice_name(bank, n)
	return voices.voice_name(banks, bank, n)
end

-- Stores a TG's voice as it is now (edits and all) as voice n (1-32) of a
-- bank, and writes the bank's file (voices.store); the TG then has that
-- bank and voice. Returns true, or nil and an error.
function M.store_voice(tg, bank, n)
	local v = voice_of(tg)
	if not v then return nil, "no such TG" end
	local ok, err = voices.store(banks, bank, n, v)
	trace.write("synth", "store_voice tg=%d bank=%d voice=%d ok=%d", tg, bank, n, ok and 1 or 0)
	if not ok then return nil, err end
	local s = state(tg)
	s.bank, s.voice = bank, n
	changed()
	return true
end

-- A bank bulk dump (4104 bytes, checked by M.sysex_check) saved as a new
-- bank (voices.add). Returns its number, or nil and an error.
function M.sysex_bank_add(msg)
	local bank, err = voices.add(banks, ffi.string(msg + 6, voices.BankSize), "received")
	trace.write("synth", "bank_add bank=%d", bank or 0)
	return bank, err
end

-- The start-up state, set by M.boot() before the start-up performance.
-- Change it before main.start() runs, e.g. from a script on the SD card.
M.defaults = {
	-- each active TG (the controllers come from M.initial)
	volume = 100, expression = 127, voice = 1,
}

-- The master volume in steps of 1/127 (0..127): moved by delta (0: only
-- read) and returned. The engine squares it for loudness. M.VolumeStep:
-- the menu's step, and volume_up's and volume_down's (actions.lua).
M.VolumeStep = 8
function M.master_volume_step(delta)
	local v = require("curves").setting("master_volume") or 0
	v = math.floor(v * 127 + 0.5)
	if delta ~= 0 then
		v = math.max(0, math.min(127, v + delta))
		N.md_master_volume(v / 127)
	end
	return v
end

-- The effects by name (fx.lua): M.reverb(name[, value]), M.dattorro,
-- M.delay, M.chorus, M.eq set a parameter if value is given (clamped) and
-- return it (nil: no such parameter)
for _, e in ipairs { "reverb", "dattorro", "delay", "chorus", "eq" } do
	M[e] = function(name, value)
		local fx = require "fx"
		if value ~= nil then return fx.set(e, name, value) end
		return fx.get(e, name)
	end
end

-- The reverb's type, "plate" or "dattorro" (another name, or nil: only
-- read); returns the type before
function M.reverb_type(name)
	local fx = require "fx"
	local before = fx.value("reverb", "type")
	if name ~= nil then fx.set("reverb", "type", name) end
	return before
end

-- The start-up (main.lua): the master volume, the effects (their route
-- and the settings' values) and the performance select channel from the
-- settings, the defaults above, and voice 1 of each TG's bank (with that
-- voice's own transpose).
function M.boot(cfg)
	local d = M.defaults
	local fx = require "fx"
	N.md_master_volume(cfg.sound.master_volume / 127)
	local ok, err = fx.route(cfg.sound.effects_route or fx.DefaultRoute)
	if not ok then
		print("sound.effects_route: " .. err .. ": the default route is used")
		fx.route(fx.DefaultRoute)
	end
	fx.configure(cfg)
	M.global_set("performance_select_channel", cfg.performance.select_channel)
	for tg = 1, active do
		local s = tgs[tg]
		M.md_volume(tg, d.volume)
		M.md_expression(tg, d.expression)
		M.voice_select(tg, d.voice)
		for _, name in ipairs(M.BootParams) do M["md_" .. name](tg, s[name]) end
	end
end

function M.md_note_limits(tg, low, high, shift)
	N.md_note_limits(tg, low, high, shift)
	-- SetNoteLimits stores for inactive TGs too
	local s = tgs[tg]
	if s then
		s.note_low, s.note_high, s.note_shift = int(low), int(high), int(shift)
	end
end

-- The note filter (as the DX7II's odd/even notes, to share the notes of a
-- channel among TGs for more polyphony): the TG plays only the notes whose
-- number mod every is offset. every 1: all notes. Kept for inactive TGs
-- too (as the note limits).
function M.note_filter(tg, every, offset)
	local s = tgs[tg]
	if not s then return end
	every = clamp(int(every), 1, 12)
	offset = clamp(int(offset), 0, every - 1)
	if s.note_every ~= every or s.note_offset ~= offset then
		trace.write("synth", "note_filter tg=%d every=%d offset=%d", tg, every, offset)
	end
	s.note_every, s.note_offset = every, offset
end

---------------------------------------------------------------------------
-- The TG settings by their path in a performance file (perf.tg_schema), in
-- the file's form: M.set, M.get, and performance.lua's load and save.
--
-- M.Bindings, in perf.tg_schema's order: { path, ..., set = fn(tg, value,
-- ...), get = fn(tg, state) -> value, ... }. A row with a C++ parameter
-- (its param) is bound to it; the others are bound here, and a binding of
-- several settings sets them together. A param row's range is the
-- setting's; C++'s (core/tgparam.h) is what the engine takes, and the
-- setting's must be in it (checked here, once).

local perf = require "perf"
for _, row in ipairs(perf.tg_schema) do
	local name = row.param
	if name and not name:match("^%a%a_[pae]") then	-- (not a controller's target bit)
		local info = M.params[name]
		assert(info, "perf.lua: " .. row[1] .. ": no parameter " .. name)
		local lo, hi = row.min or 0, row.max or (row.choices and #row.choices - 1) or 1
		assert(info.min <= lo and hi <= info.max,
			("perf.lua: %s: range %s..%s, outside C++'s %d..%d"):format(row[1],
			tostring(lo), tostring(hi), info.min, info.max))
	end
end

-- get: the state's values as they are
local function kept(...)
	local keys = { ... }
	return function(_, s)
		local out = {}
		for i, key in ipairs(keys) do out[i] = s[key] end
		return unpack(out)
	end
end
-- M's setter by name, looked up when called (a script may wrap it)
local function call(name) return function(...) return M[name](...) end end
local function midi() return require "midi" end		-- (it requires this module)

-- A voice as text, "AB 01 ..." (156 bytes as hex), and back (nil if the
-- text is not that)
local text_buf = ffi.new("uint8_t[156]")
local function voice_from_text(text)
	local i = 0
	for byte in text:gmatch("%S+") do
		if i >= 156 or not byte:match("^%x%x$") then return nil end
		text_buf[i] = tonumber(byte, 16)
		i = i + 1
	end
	if i ~= 156 then return nil end
	return text_buf
end

local function voice_text(tg)
	local v = voice_of(tg)
	if not v then return "" end
	local t = {}
	for i = 0, 155 do t[i + 1] = ("%02X"):format(v[i]) end
	return table.concat(t, " ")
end

local Special = {
	{ "bank", set = call "md_bank_select", get = kept "bank" },
	{ "voice", set = call "voice_select", get = kept "voice" },
	{ "channel", set = call "md_midi_channel", get = kept "channel" },
	{ "note_low", "note_high", "note_shift", set = call "md_note_limits",
	  get = kept("note_low", "note_high", "note_shift") },
	{ "note_filter.every", "note_filter.offset", set = call "note_filter",
	  get = kept("note_every", "note_offset") },
	{ "delay_ms", set = call "md_delay", get = kept "delay" },
	{ "device", set = function(tg, v) midi().tg_device(tg, v) end,
	  get = function(tg) return midi().tg_device_text(tg) end },
	{ "voice_data",
	  set = function(tg, text)
		if text == "" or not state(tg) then return end
		local v = voice_from_text(text)
		if v then
			M.md_voice_load(tg, v)
		else
			print(("synth: TG%d voice_data is not 156 hex bytes: ignored"):format(tg))
		end
	  end,
	  get = voice_text },
}
-- The responses (response.lua): one binding
do
	local Sources = require("response").Sources
	local b = {}
	for i, source in ipairs(Sources) do b[i] = "response." .. source end
	b.set = function(tg, ...)
		local response = require "response"
		for i, source in ipairs(Sources) do
			local ok, err = response.set(tg, source, (select(i, ...)))
			if not ok then
				print(("synth: TG%d %s response: %s: linear"):format(tg, source, err))
				response.set(tg, source, "linear")
			end
		end
	end
	b.get = function(tg)
		local response, out = require "response", {}
		for i, source in ipairs(Sources) do out[i] = response.get(tg, source) end
		return unpack(out)
	end
	Special[#Special + 1] = b
end
-- Each controller's pitch, amplitude and EG bias: the bits of its target,
-- set together
for _, c in ipairs(perf.Controllers) do
	local file, target = c[1], c[2] .. "_target"
	Special[#Special + 1] = {
		file .. ".pitch", file .. ".amplitude", file .. ".eg_bias",
		set = function(tg, pitch, amplitude, eg_bias)
			M["md_" .. target](tg, (pitch and 1 or 0) + (amplitude and 2 or 0) + (eg_bias and 4 or 0))
		end,
		get = function(_, s)
			local v = s[target]
			return band(v, 1) ~= 0, band(v, 2) ~= 0, band(v, 4) ~= 0
		end,
	}
end

M.Bindings = {}
local binding_of = {}		-- [path] = { binding, index }
do
	local special = {}
	for _, b in ipairs(Special) do special[b[1]] = b end
	for _, row in ipairs(perf.tg_schema) do
		local path = row[1]
		local b = special[path]
		if not b and not binding_of[path] then
			local param = row.param
			assert(param, "performance setting with no binding: " .. path)
			b = { path,
			      set = function(tg, v) M["md_" .. param](tg, perf.to_number(row, v)) end,
			      get = function(_, s) return perf.from_number(row, s[param]) end }
		end
		if b then
			M.Bindings[#M.Bindings + 1] = b
			for i, p in ipairs(b) do binding_of[p] = { b, i } end
		end
	end
end

-- Sets a TG setting by its path, as a performance file has it ("voice",
-- 1-32; "channel", 1-16, "omni" or "off"; "portamento.mode", "full_time";
-- a number is kept to the setting's range). Returns true, or nil and why
-- (not a setting, not a value of it, or the TG is not playing).
function M.set(tg, path, v)
	local e = binding_of[path]
	if not e then return nil, tostring(path) .. " is not a TG setting" end
	local value = perf.check(path, v)
	if value == nil then return nil, ("%s: %s is not a value of it"):format(path, tostring(v)) end
	local s = state(tg)
	if not s then return nil, ("TG%s is not playing"):format(tostring(tg)) end
	trace.write("synth", "tg_set tg=%d %s=%s", tg, path,
		    type(value) == "table" and "{...}" or tostring(value))
	local b, i = e[1], e[2]
	local values = { b.get(tg, s) }
	values[i] = value
	b.set(tg, unpack(values, 1, #b))
	return true
end

-- A TG setting by its path, as a performance file has it; nil for a path
-- that is not one
function M.get(tg, path)
	local e, s = binding_of[path], tgs[tg]
	if not e or not s then return nil end
	return (select(e[2], e[1].get(tg, s)))
end

function M.md_midi_prev_channel(tg)
	local s = tgs[tg]
	return s and s.prev_channel or Disabled
end

-- The MIDI channel of a TG (as M.get(tg, "channel"), but quicker)
function M.channel(tg)
	local s = tgs[tg]
	return s and s.channel or Disabled
end

-- What a global does when set, past keeping its value: [name] =
-- function(v) -> the value kept, before it applies (after: M.GlobalApply)
local GlobalValue = {
	performance_bank = int,		-- (the select channel: channels.lua's values)
}
local GlobalApply = {
	performance_bank = function(v) require("performance").bank_perf(v) end,
}

function M.global_set(name, v)
	if globals[name] == nil then
		print(("synth: %s is not a global setting"):format(tostring(name)))
		return
	end
	if GlobalValue[name] then v = GlobalValue[name](v) end
	trace.write("synth", "global_set %s v=%s", name, tostring(v))
	globals[name] = v
	if GlobalApply[name] then GlobalApply[name](v) end
end

function M.global_get(name)
	return globals[name] or 0
end

-- The state, one line per TG and one for the globals, with a hash of each
-- TG's voice (its SysEx dump from the engine) and the engine's own state:
-- to compare two runs
function M.dump()
	local lines = {}
	for tg = 1, N.md_tg_max() do
		local s = tgs[tg]
		local v = {}
		for _, name in ipairs(M.Names) do v[#v + 1] = tostring(M.get(tg, name)) end
		M.voice_dump(tg, dump_buf)
		local h = 0			-- exact in a double: h * 31 < 2^37
		for i = 0, 162 do h = (h * 31 + dump_buf[i]) % 4294967296 end
		lines[#lines + 1] = string.format("tg%d %s limits %d %d %d msb %d prev %s voice %08x",
			tg, table.concat(v, " "), s.note_low, s.note_high,
			s.note_shift, s.bank_msb, s.prev_channel, h)
	end
	local g = {}
	for _, name in ipairs(M.Globals) do g[#g + 1] = globals[name] end
	lines[#lines + 1] = "globals " .. table.concat(g, " ")
	-- the engine's own state: what no parameter shows
	for tg = 1, N.md_tg_count() do
		N.test.md_test_engine(tg, engine_buf, 512)
		lines[#lines + 1] = ("engine tg%d %s"):format(tg, ffi.string(engine_buf))
	end
	N.test.md_test_engine(0, engine_buf, 512)
	lines[#lines + 1] = "engine " .. ffi.string(engine_buf)
	return lines
end

-- The state of a TG, for saving a performance
function M.tg_state(tg)
	return tgs[tg]
end

-- A TG's voices: how many sound (not yet silent), and how many have their
-- key down
local voice_down = ffi.new("unsigned[1]")
function M.voice_count(tg)
	local sounding = N.md_voice_count(tg, voice_down)
	return sounding, voice_down[0]
end

-- Voice i of a TG (1 up to md_voices(0)): { note (-1: not in use), down,
-- sustained, sounding, level (log2, 0 silent: 1 is 6 dB), gain and pitch
-- (semitones): its own (expression.lua) }, or nil
local voice_info = ffi.new("md_voice")
function M.voice_info(tg, i)
	if N.md_voice_info(tg, i - 1, voice_info) == 0 then return nil end
	local v = voice_info
	return { note = v.note, down = v.down ~= 0, sustained = v.sustained ~= 0,
		 sounding = v.sounding ~= 0, level = v.level, gain = v.gain, pitch = v.pitch }
end

-- The settings this module applies at once when they change (config.set)
local on_change = require("config").on_change
on_change({ "midi.expand_pc_across_banks", "midi.auto_voice_dump_on_pc", "midi.voice_dump_device",
	    "midi.headerless_sysex_voices", "sound.compressor" }, M.configure)
on_change("sound.master_volume", function(cfg) N.md_master_volume(cfg.sound.master_volume / 127) end)

return M
