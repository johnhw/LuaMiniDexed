-- synth.lua: the state of the tone generators (TGs) and the global
-- parameters, the voice banks, bank select and program change.
--
-- The TG parameters come from C++'s table (core/tgparam.h): each has a
-- setter M.md_<name>(tg, value), which the other modules call. It calls
-- md_tg_param, which clamps, traces and applies the value, and keeps the
-- value of a setting as CMiniDexed stored it (clamped, or ignored for an
-- inactive TG). The getters answer from here: this is the only copy of the
-- state.

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local trace = require "trace"
local voices = require "voices"

local N = native
local M = {}

local band, bor, bxor, lshift, rshift = bit.band, bit.bor, bit.bxor, bit.lshift, bit.rshift

local Omni, Disabled = 16, 17		-- CMIDIDevice::OmniMode, Disabled

-- The TG parameters (numbered as CMiniDexed::TTGParameter was)
local P = {
	VoiceBank = 0, VoiceBankMSB = 1, VoiceBankLSB = 2, Program = 3,
	Volume = 4, Pan = 5, MasterTune = 6, Cutoff = 7, Resonance = 8,
	MIDIChannel = 9, ReverbSend = 10, PitchBendRange = 11,
	PitchBendStep = 12, PortamentoMode = 13, PortamentoGlissando = 14,
	PortamentoTime = 15, MonoMode = 16,
	MWRange = 17, MWPitch = 18, MWAmplitude = 19, MWEGBias = 20,
	FCRange = 21, FCPitch = 22, FCAmplitude = 23, FCEGBias = 24,
	BCRange = 25, BCPitch = 26, BCAmplitude = 27, BCEGBias = 28,
	ATRange = 29, ATPitch = 30, ATAmplitude = 31, ATEGBias = 32,
}
M.P = P
M.ParameterCount = 33

-- CMiniDexed::TParameter
M.G = {
	CompressorEnable = 0, ReverbEnable = 1, ReverbSize = 2, ReverbHighDamp = 3,
	ReverbLowDamp = 4, ReverbLowPass = 5, ReverbDiffusion = 6, ReverbLevel = 7,
	PerformanceSelectChannel = 8, PerformanceBank = 9,
}
M.EngineGlobals = 8			-- ParameterUnknown: the rest are Lua's
M.GlobalCount = 10
local PerformanceBank = M.G.PerformanceBank

-- The modulation sources, in P order: [i] = { range, target }
local Mod = {
	{ "mw_range", "mw_target" }, { "fc_range", "fc_target" },
	{ "bc_range", "bc_target" }, { "at_range", "at_target" },
}


-- [tg] = { bank, bank_msb, program, volume, pan, master_tune, cutoff,
-- resonance, channel, prev_channel, reverb_send, pb_range, pb_step,
-- porta_mode, porta_gliss, porta_time, mono, mw_range, mw_target, ...,
-- note_low, note_high, note_shift }, for every TG (0 .. md_tg_max() - 1)
local tgs = {}
M.tgs = tgs
local globals = {}			-- [parameter] = value
local active = 0			-- md_tg_count(): the TGs that store
local expand_pc = true			-- midi.expand_pc_across_banks
local auto_dump = false			-- midi.auto_voice_dump_on_pc
local headerless = false		-- midi.headerless_sysex_voices
local banks = nil			-- voices.load()
local compressor = nil			-- sound.compressor: nil, or forced on or off
local voice_buf = ffi.new("uint8_t[156]")
local engine_buf = ffi.new("char[512]")
local dump_buf = ffi.new("uint8_t[163]")

local function clamp(v, lo, hi)
	return v < lo and lo or v > hi and hi or v
end

local function int(v)			-- as passed to an int parameter
	v = tonumber(v) or 0
	return v >= 0 and math.floor(v) or -math.floor(-v)
end

local function uint(v)			-- ... and read back as (int) of unsigned
	return int(v)
end

local function u8(v)			-- cast to uint8_t
	return band(int(v), 255)
end

---------------------------------------------------------------------------
-- The state

-- The value of parameter p (P) of state s
local function get(s, p)
	if p == P.VoiceBank then return s.bank
	elseif p == P.VoiceBankMSB then return rshift(s.bank, 7)
	elseif p == P.VoiceBankLSB then return band(s.bank, 127)
	elseif p == P.Program then return s.program
	elseif p == P.Volume then return s.volume
	elseif p == P.Pan then return s.pan
	elseif p == P.MasterTune then return s.master_tune
	elseif p == P.Cutoff then return s.cutoff
	elseif p == P.Resonance then return s.resonance
	elseif p == P.MIDIChannel then return s.channel
	elseif p == P.ReverbSend then return s.reverb_send
	elseif p == P.PitchBendRange then return s.pb_range
	elseif p == P.PitchBendStep then return s.pb_step
	elseif p == P.PortamentoMode then return s.porta_mode
	elseif p == P.PortamentoGlissando then return s.porta_gliss
	elseif p == P.PortamentoTime then return s.porta_time
	elseif p == P.MonoMode then return s.mono
	elseif p >= P.MWRange and p <= P.ATEGBias then
		local i = p - P.MWRange
		local m = Mod[rshift(i, 2) + 1]
		local which = band(i, 3)
		if which == 0 then return s[m[1]] end
		return band(rshift(s[m[2]], which - 1), 1)
	end
	return 0
end

-- Every TG's state before the start-up: what the engine starts with
-- (CMiniDexed's constructor), for the inactive TGs too
M.initial = {
	bank = 0, bank_msb = 0, program = 0, channel = Disabled, prev_channel = Disabled,
	note_low = 0, note_high = 127, note_shift = 0,
	note_every = 1, note_offset = 0,
	op_mask = 63,
	-- and the default of each TG parameter that is a setting (below)
}

local function init_state()
	active = N.md_tg_count()
	for tg = 0, N.md_tg_max() - 1 do
		local s = {}
		for k, v in pairs(M.initial) do s[k] = v end
		tgs[tg] = s
	end
	for p = 0, M.GlobalCount - 1 do globals[p] = 0 end
end

function M.start(cfg)
	expand_pc = cfg.midi.expand_pc_across_banks
	auto_dump = cfg.midi.auto_voice_dump_on_pc
	headerless = cfg.midi.headerless_sysex_voices
	compressor = cfg.sound.compressor
	init_state()
	banks = voices.load(nil, headerless)
	for _, line in ipairs(banks.log) do print(line) end
end

---------------------------------------------------------------------------
-- The setters

-- The state of tg if it is active (C++'s setters ignore the others)
local function state(tg)
	if tg >= active then return nil end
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

-- SetMIDIChannel: going to omni remembers the channel for omni off
local function store_channel(s, ch)
	if ch == Omni and s.channel ~= Omni then s.prev_channel = s.channel end
	s.channel = ch
end

function M.md_midi_channel(tg, ch)
	N.md_midi_channel(tg, ch)
	local s = state(tg)
	if s then
		store_channel(s, u8(ch))
		changed()
	end
end

---------------------------------------------------------------------------
-- The voice of each TG. The engine keeps it: md_tg_voice reads it,
-- md_voice_load loads a whole one (with all operators on) and
-- md_voice_write changes some bytes. The voice SysEx, the voice dump and
-- the menus' voice parameters are done here.

local NameOffset, NameSize = 145, 10
local OpSize, OpEnable, NoOP = 21, 21, 6	-- DEXED_OP_ENABLE, CMiniDexed::NoOP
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

-- Parameter p of operator op (0: OP1), or of the voice (op NoOP), as the
-- menus number them (CMiniDexed::GetVoiceParameter); OpEnable is the
-- operator's bit of the mask. The voice keeps OP6 first.
local function param_offset(op, p)
	if op < NoOP then op = 5 - op end
	return op * OpSize + p
end

local function valid_param(op, p)
	return op >= 0 and op <= NoOP and p >= 0 and p <= OpEnable
end

function M.md_voice_param_get(tg, op, p)
	local s = state(tg)
	if not s or not valid_param(op, p) then return 0 end
	if op < NoOP and p == OpEnable then
		return band(rshift(s.op_mask, 5 - op), 1)
	end
	return voice_of(tg)[param_offset(op, p)]
end

function M.md_voice_param_set(tg, op, p, value)
	local s = state(tg)
	if not s or not valid_param(op, p) then return end
	value = u8(value)
	trace.write("synth", "voice_set tg=%d op=%d offset=%d v=%d", tg, op, p, value)
	if op < NoOP and p == OpEnable then
		local mask = lshift(1, 5 - op)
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
		return checksum(msg, 6, 155) == msg[n - 2] and 100 or -7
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
	ffi.copy(write_buf, msg + 6, 155)
	write_buf[155] = 0
	for i = NameOffset, NameOffset + NameSize - 1 do
		if write_buf[i] > 126 then write_buf[i] = 32 end
	end
	local name = ffi.string(write_buf + NameOffset, NameSize):match("^[^%z]*")
	trace.write("synth", "voice_load tg=%d name=%s", tg, name)
	M.md_voice_load(tg, write_buf)
	changed()
end

-- A voice parameter change: the byte at offset (0..155), at most 99.
-- M.on_voice_edit(tg, offset, value), if set, is told (the menus show it).
function M.sysex_voice_data(tg, offset, value)
	if not state(tg) then return end
	trace.write("synth", "voice_data tg=%d n=%d v=%d", tg, u8(value), u8(offset))
	if offset >= 0 and offset <= 155 then
		value = clamp(u8(value), 0, 99)
		write_byte(tg, offset, value)
		if M.on_voice_edit then M.on_voice_edit(tg, offset, value) end
	end
	changed()
end

-- A single voice dump (163 bytes) of a TG's voice: INIT VOICE for an
-- inactive TG
function M.voice_dump(tg, out)
	local s = tgs[tg]
	if not s then return end
	ffi.copy(out + 6, voice_of(tg) or voices.InitVoice, 155)
	out[0], out[1], out[2] = 0xF0, 0x43, band(s.channel, 255)
	out[3], out[4], out[5] = 0x00, 0x01, 0x1B
	out[161], out[162] = checksum(out, 6, 155), 0xF7
end

---------------------------------------------------------------------------
-- Voice banks (voices.lua, loaded by M.start), bank select and program
-- change, with the trace lines C++ wrote: the engine only gets the voice
-- (md_voice_load).

local function u32(v)			-- an int as printed with %u
	v = int(v)
	return v < 0 and v + 4294967296 or v
end

function M.md_bank_valid(bank)
	return voices.is_valid(banks, bank) and 1 or 0
end

function M.md_bank_next(bank, up)
	if bank < 0 or bank > voices.MaxBank then return 0 end
	return up ~= 0 and voices.next_up(banks, bank) or voices.next_down(banks, bank)
end

function M.bank_name(bank)
	if bank < 0 or bank > voices.MaxBank then return "" end
	return voices.bank_name(banks, bank)
end

-- BankSelect: only a bank that is loaded
local function bank_select(tg, bank)
	trace.write("synth", "bank tg=%d bank=%d", tg, u32(bank))
	bank = clamp(int(bank), 0, voices.MaxBank)
	local s = state(tg)
	if not s then return end
	local valid = voices.is_valid(banks, bank)
	if valid then
		s.bank = bank
		changed()
	end
end

local function bank_msb(tg, msb)
	trace.write("synth", "bank_msb tg=%d msb=%d", tg, u32(msb))
	local s = state(tg)
	if not s then return end
	s.bank_msb = clamp(int(msb), 0, 127)
end

local function bank_lsb(tg, lsb)
	trace.write("synth", "bank_lsb tg=%d lsb=%d", tg, u32(lsb))
	local s = state(tg)
	if not s then return end
	bank_select(tg, lshift(s.bank_msb, 7) + clamp(int(lsb), 0, 127))
end

-- ProgramChange: with midi.expand_pc_across_banks, programs 32..127 are those of
-- the next three banks (the TG's bank stays)
local function program_change(tg, program)
	trace.write("synth", "program tg=%d pgm=%d", tg, u32(program))
	program = int(program)
	local offset = 0
	if expand_pc then
		program = clamp(program, 0, 127)
		offset = rshift(program, 5)
		program = program % 32
	else
		program = clamp(program, 0, 31)
	end
	local s = state(tg)
	if not s then return end
	s.program = program
	local voice = voices.get_voice(banks, s.bank + offset, program, voice_buf)
	M.md_voice_load(tg, voice)
	-- the voice back out over serial MIDI, if the TG has a channel
	if auto_dump and s.channel < 16 then
		M.voice_dump(tg, dump_buf)
		-- (midi.send: midi.lua requires this module)
		local _, why = require("midi").send("ttyS1", dump_buf, 163, 0)
		if why == "no device" then
			print("No device found for name: ttyS1")
		end
	end
	changed()
end

function M.md_bank_select(tg, bank)
	if tg < N.md_tg_max() then bank_select(tg, bank) end
end

function M.md_bank_msb(tg, msb)
	if tg < active then bank_msb(tg, msb) end
end

function M.md_bank_lsb(tg, lsb)
	if tg < active then bank_lsb(tg, lsb) end
end

function M.md_program(tg, program)
	if tg < N.md_tg_max() then program_change(tg, program) end
end

-- The name of the voice in slot (0-31) of a bank, as the bank has it
function M.bank_voice_name(bank, slot)
	return voices.voice_name(banks, bank, slot)
end

-- Stores a TG's voice as it is now (edits and all) into slot (0-31) of a
-- bank, and writes the bank's file (voices.store); the TG then has that
-- bank and program. Returns true, or nil and an error.
function M.store_voice(tg, bank, slot)
	local v = voice_of(tg)
	if not v then return nil, "no such TG" end
	local ok, err = voices.store(banks, bank, slot, v)
	trace.write("synth", "store_voice tg=%d bank=%d slot=%d ok=%d", tg, bank, slot, ok and 1 or 0)
	if not ok then return nil, err end
	local s = state(tg)
	s.bank, s.program = bank, slot
	changed()
	return true
end

-- A bank bulk dump (4104 bytes, checked by M.sysex_check) saved as a new
-- bank (voices.add). Returns its index, or nil and an error.
function M.sysex_bank_add(msg)
	local index, err = voices.add(banks, ffi.string(msg + 6, voices.BankSize), "received")
	trace.write("synth", "bank_add bank=%d", index or -1)
	return index, err
end

-- The start-up state, set by M.boot() before the start-up performance.
-- Change it before main.start() runs, e.g. from a script on the SD card.
M.defaults = {
	-- global parameters, in this order
	globals = {
		{ "ReverbEnable", 1 }, { "ReverbSize", 70 }, { "ReverbHighDamp", 50 },
		{ "ReverbLowDamp", 50 }, { "ReverbLowPass", 30 }, { "ReverbDiffusion", 65 },
		{ "ReverbLevel", 99 }, { "CompressorEnable", 1 },
	},
	-- each active TG (the controllers come from M.initial)
	volume = 100, expression = 127, program = 0,
}

-- The master volume in steps of 1/127 (0..127): moved by delta (0: only
-- read) and returned. The engine squares it for loudness.
function M.master_volume_step(delta)
	local v = require("curves").setting("master_volume") or 0
	v = math.floor(v * 127 + 0.5)
	if delta ~= 0 then
		v = math.max(0, math.min(127, v + delta))
		N.md_master_volume(v / 127)
	end
	return v
end

-- The reverb's type, "plate" or "dattorro" (config.ReverbTypes; nil or
-- another name: only read); returns the type before
function M.reverb_type(name)
	local types = require("config").ReverbTypes
	local before = N.md_reverb_type(name and types[name] or -1)
	for type_name, id in pairs(types) do
		if id == before then return type_name end
	end
end

-- Dattorro's parameters, in CDattorroReverb::TParameter order (see
-- src/audio/effect_dattorro.h for their units and ranges)
M.DattorroParameters = {
	"predelay", "bandwidth", "damping", "decay", "decay_diffusion_1",
	"decay_diffusion_2", "input_diffusion_1", "input_diffusion_2",
	"modulation", "modulation_rate", "size",
}
local dattorro_id = {}
for i, name in ipairs(M.DattorroParameters) do dattorro_id[name] = i - 1 end

-- One of Dattorro's parameters by name: set to value if given (clamped);
-- returns it (nil: no such parameter)
function M.dattorro(name, value)
	local id = dattorro_id[name]
	if not id then return nil end
	if value ~= nil then N.md_dattorro_set(id, value) end
	return N.md_dattorro_get(id)
end

-- The reverb of the settings (config's reverb section): the type and
-- Dattorro's own parameters (the performance sets the others); decay
-- diffusion 2 follows the decay. Only what differs is set.
function M.set_reverb(r)
	M.reverb_type(r.type)
	local want = { decay_diffusion_2 = -1 }
	for name, v in pairs(r.dattorro) do want[name] = v end
	for _, name in ipairs(M.DattorroParameters) do
		local v = want[name]
		if v ~= nil and math.abs(M.dattorro(name) - v) > 1e-6 then
			M.dattorro(name, v)
		end
	end
end

-- An effect's parameters by name, with the natives that set and get them
-- (by index, in the C++ TParameter order): returns get-or-set(name,
-- value), which sets the parameter if value is given (clamped) and returns
-- it (nil: no such parameter), and set-all(t), which sets those of t that
-- differ (a settings section).
local function effect(names, set, get)
	local id = {}
	for i, name in ipairs(names) do id[name] = i - 1 end
	local function param(name, value)
		local i = id[name]
		if not i then return nil end
		if value ~= nil then set(i, value) end
		return get(i)
	end
	local function set_all(t)
		for _, name in ipairs(names) do
			local v = t[name]
			if v ~= nil and math.abs(param(name) - v) > 1e-6 then
				param(name, v)
			end
		end
	end
	return param, set_all
end

-- The feedback delay's parameters, in CFeedbackDelay::TParameter order (see
-- src/audio/effect_delay.h for their units and ranges). It is fed from the
-- reverb's send; level 0 turns it off.
M.DelayParameters = {
	"time_left", "time_right", "feedback", "tone", "ping_pong", "level",
	"reverb_send",
}
-- M.delay(name[, value]); M.set_delay(t) (config's delay section)
M.delay, M.set_delay = effect(M.DelayParameters,
	function(i, v) N.md_delay_set(i, v) end, function(i) return N.md_delay_get(i) end)

-- The chorus's parameters, in CChorus::TParameter order (see
-- src/audio/effect_chorus.h). An insert on the TGs' mix; level 0 turns it
-- off.
M.ChorusParameters = { "rate", "depth", "delay", "level" }
-- M.chorus(name[, value]); M.set_chorus(t) (config's chorus section)
M.chorus, M.set_chorus = effect(M.ChorusParameters,
	function(i, v) N.md_chorus_set(i, v) end, function(i) return N.md_chorus_get(i) end)

-- The equalizer's parameters, in CEqualizer::TParameter order (see
-- src/audio/effect_eq.h): a low shelf, three peaks and a high shelf, in Hz
-- and dB, on the whole mix. A band at 0 dB is off; all at 0 dB, the EQ is
-- out of the path.
M.EQParameters = {
	"low_freq", "low_gain",
	"mid1_freq", "mid1_gain", "mid1_q",
	"mid2_freq", "mid2_gain", "mid2_q",
	"mid3_freq", "mid3_gain", "mid3_q",
	"high_freq", "high_gain",
}
-- M.eq(name[, value]); M.set_eq(t) (config's eq section)
M.eq, M.set_eq = effect(M.EQParameters,
	function(i, v) N.md_eq_set(i, v) end, function(i) return N.md_eq_get(i) end)

-- The start-up (main.lua): the master volume, the effects and the
-- performance select channel from the settings, the defaults above, and
-- program 0 of each TG's bank (with that voice's own transpose).
function M.boot(cfg)
	local d = M.defaults
	N.md_master_volume(cfg.sound.master_volume / 127)
	M.set_reverb(cfg.reverb)
	M.set_delay(cfg.delay)
	M.set_chorus(cfg.chorus)
	M.set_eq(cfg.eq)
	for _, g in ipairs(d.globals) do
		M.md_global_set(M.G[g[1]], g[2])
	end
	-- 0: off, 1-16: that channel, more: omni
	local ch = cfg.performance.select_channel
	M.md_global_set(M.G.PerformanceSelectChannel,
			ch == 0 and Disabled or ch <= 16 and ch - 1 or Omni)
	for tg = 0, active - 1 do
		local s = tgs[tg]
		M.md_volume(tg, d.volume)
		M.md_expression(tg, d.expression)
		M.md_program(tg, d.program)
		-- the engine's controllers as the stored parameters say
		M.md_pb_range(tg, s.pb_range)
		M.md_pb_step(tg, s.pb_step)
		for _, m in ipairs(Mod) do
			M["md_" .. m[1]](tg, s[m[1]])
			M["md_" .. m[2]](tg, s[m[2]])
		end
		M.md_pan(tg, s.pan)
		M.md_reverb_send(tg, s.reverb_send)
	end
end

function M.md_note_limits(tg, low, high, shift)
	N.md_note_limits(tg, low, high, shift)
	-- SetNoteLimits stores for inactive TGs too
	local s = tgs[tg]
	if s then
		s.note_low, s.note_high, s.note_shift = uint(low), uint(high), int(shift)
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

-- SetTGParameter (once C++): the setter of each parameter, called with
-- (tg, value)
local tg_set = { [P.MIDIChannel] = M.md_midi_channel }
for name, p in pairs { md_volume = P.Volume, md_pan = P.Pan,
		md_master_tune = P.MasterTune, md_cutoff = P.Cutoff,
		md_resonance = P.Resonance, md_reverb_send = P.ReverbSend,
		md_pb_range = P.PitchBendRange, md_pb_step = P.PitchBendStep,
		md_porta_mode = P.PortamentoMode, md_porta_gliss = P.PortamentoGlissando,
		md_porta_time = P.PortamentoTime, md_mono = P.MonoMode } do
	tg_set[p] = M[name]
end
-- setModController (once C++): the range, or one bit of the target
for i, m in ipairs(Mod) do
	local base = P.MWRange + (i - 1) * 4
	local set_target = M["md_" .. m[2]]
	tg_set[base] = M["md_" .. m[1]]
	for bitno = 0, 2 do
		local mask = lshift(1, bitno)
		tg_set[base + 1 + bitno] = function(tg, v)
			local bits = tgs[tg][m[2]]
			if clamp(u8(v), 0, 1) == 1 then
				bits = bor(bits, mask)
			else
				bits = band(bits, bxor(mask, 255))
			end
			set_target(tg, band(bits, 255))
		end
	end
end

tg_set[P.VoiceBank], tg_set[P.VoiceBankMSB] = bank_select, bank_msb
tg_set[P.VoiceBankLSB], tg_set[P.Program] = bank_lsb, program_change

-- Active TGs only
function M.md_tg_set(tg, p, v)
	local set = tg_set[p]
	if set and state(tg) then
		trace.write("synth", "tg_set tg=%d p=%d v=%d", tg, p, int(v))
		set(tg, v)
	end
end

function M.md_tg_get(tg, p)
	local s = tgs[tg]
	if not s or p < 0 or p >= M.ParameterCount then return 0 end
	return get(s, p)
end

function M.md_midi_prev_channel(tg)
	local s = tgs[tg]
	return s and s.prev_channel or Disabled
end

-- The MIDI channel of a TG (as md_tg_get(tg, MIDIChannel), but quicker)
function M.channel(tg)
	local s = tgs[tg]
	return s and s.channel or Disabled
end

-- The engine's own (SetParameter) get the value as it is given; each is
-- kept here
function M.md_global_set(p, v)
	if p < M.EngineGlobals then
		-- the compressor as the settings force it (the performance's
		-- own value is kept, and saved)
		if p == M.G.CompressorEnable and compressor ~= nil then
			N.md_global_set(p, compressor and 1 or 0)
		else
			N.md_global_set(p, v)
		end
	else
		trace.write("synth", "global_set p=%d v=%d", p, v)
	end
	if p >= 0 and p < M.GlobalCount then
		globals[p] = int(v)
	end
	if p == PerformanceBank then
		require("performance").bank_perf(int(v))
	end
end

function M.md_global_get(p)
	return globals[p] or 0
end

-- The state, one line per TG and one for the globals, with a hash of each
-- TG's voice (its SysEx dump from the engine) and the engine's own state:
-- to compare two runs
function M.dump()
	local lines = {}
	for tg = 0, N.md_tg_max() - 1 do
		local s = tgs[tg]
		local v = {}
		for p = 0, M.ParameterCount - 1 do v[#v + 1] = get(s, p) end
		M.voice_dump(tg, dump_buf)
		local h = 0			-- exact in a double: h * 31 < 2^37
		for i = 0, 162 do h = (h * 31 + dump_buf[i]) % 4294967296 end
		lines[#lines + 1] = string.format("tg%d %s limits %d %d %d msb %d prev %d voice %08x",
			tg, table.concat(v, " "), s.note_low, s.note_high,
			s.note_shift, s.bank_msb, s.prev_channel, h)
	end
	local g = {}
	for p = 0, M.GlobalCount - 1 do g[#g + 1] = globals[p] end
	lines[#lines + 1] = "globals " .. table.concat(g, " ")
	-- the engine's own state: what no parameter shows
	for tg = 0, N.md_tg_count() - 1 do
		N.md_test_engine(tg, engine_buf, 512)
		lines[#lines + 1] = ("engine tg%d %s"):format(tg, ffi.string(engine_buf))
	end
	N.md_test_engine(-1, engine_buf, 512)
	lines[#lines + 1] = "engine " .. ffi.string(engine_buf)
	return lines
end

-- The state of a TG, for saving a performance
function M.tg_state(tg)
	return tgs[tg]
end

return M
