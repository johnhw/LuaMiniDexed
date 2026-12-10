-- synth.lua: the state of the tone generators (TGs) and the global
-- parameters (phase H2 of notes/lua-plan.md).
--
-- Each function has the name and the arguments of the native it wraps (the
-- md_* setters and getters of luaapi.h), and the other modules call these
-- instead of the natives. A setter always calls its native, which traces
-- the call and applies it to the synth as before. While Lua owns the state
-- (M.enable(true): the LuaSynth setting or "synth on"), a setter also works
-- out the value CMiniDexed stores (clamped, cut to a byte, or ignored for
-- an inactive TG, as C++ did) and keeps it here, and the getters answer
-- from here. Otherwise the getters ask C++.
--
-- C++ still stores the same values (each native does), so C++ can take
-- over again at any time ("synth off", or after a Lua failure): nothing
-- needs to be handed back.
--
-- M.verify ("synth verify on") compares a TG's state here with C++'s after
-- every change, and logs "synth MISMATCH" lines: the test of this module.

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local trace = require "trace"
local voices = require "voices"

local N = native
local M = {}

local band, bor, bxor, lshift, rshift = bit.band, bit.bor, bit.bxor, bit.lshift, bit.rshift

local Omni, Disabled = 16, 17		-- CMIDIDevice::OmniMode, Disabled

-- CMiniDexed::TTGParameter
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
M.ParameterCount = 33			-- TGParameterUnknown

-- CMiniDexed::TParameter
M.G = {
	CompressorEnable = 0, ReverbEnable = 1, ReverbSize = 2, ReverbHighDamp = 3,
	ReverbLowDamp = 4, ReverbLowPass = 5, ReverbDiffusion = 6, ReverbLevel = 7,
	PerformanceSelectChannel = 8, PerformanceBank = 9,
}
M.GlobalCount = 10			-- ParameterUnknown

-- The modulation sources, in TTGParameter order: [i] = { range, target }
local Mod = {
	{ "mw_range", "mw_target" }, { "fc_range", "fc_target" },
	{ "bc_range", "bc_target" }, { "at_range", "at_target" },
}

M.enabled = false
M.verify = false
M.mismatches = 0

-- [tg] = { bank, bank_msb, program, volume, pan, master_tune, cutoff,
-- resonance, channel, prev_channel, reverb_send, pb_range, pb_step,
-- porta_mode, porta_gliss, porta_time, mono, mw_range, mw_target, ...,
-- note_low, note_high, note_shift }, for every TG (0 .. md_tg_max() - 1)
local tgs = {}
M.tgs = tgs
local globals = {}			-- [parameter] = value
local active = 0			-- md_tg_count(): the TGs that store
local expand_pc = true			-- ExpandPCAcrossBanks
local auto_dump = false			-- MIDIAutoVoiceDumpOnPC
local headerless = false		-- HeaderlessSysExVoices
local banks = nil			-- voices.load(), while Lua owns the state
local cpp_banks = false			-- C++ has its banks too (M.verify compares)
local voice_buf = ffi.new("uint8_t[156]")
local check_buf = ffi.new("uint8_t[156]")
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
-- Checking against C++

local perf_buf = ffi.new("md_tg_perf")

-- The value C++'s md_tg_get gives for parameter p of state s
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

local function mismatch(what, tg, lua, cpp)
	M.mismatches = M.mismatches + 1
	if M.mismatches <= 20 then
		print(string.format("synth MISMATCH %s tg=%d lua=%s c++=%s", what, tg, tostring(lua), tostring(cpp)))
	end
end

-- Compares TG tg (and the globals) with C++; returns the mismatches found
function M.check(tg)
	local before = M.mismatches
	local s = tgs[tg]
	if s then
		for p = 0, M.ParameterCount - 1 do
			local c = N.md_tg_get(tg, p)
			if get(s, p) ~= c then mismatch("p=" .. p, tg, get(s, p), c) end
		end
		local prev = N.md_midi_prev_channel(tg)
		if s.prev_channel ~= prev then mismatch("prev_channel", tg, s.prev_channel, prev) end
		N.md_tg_perf_get(tg, perf_buf)
		for _, f in ipairs { "bank_msb", "note_low", "note_high", "note_shift" } do
			if s[f] ~= perf_buf[f] then mismatch(f, tg, s[f], perf_buf[f]) end
		end
	end
	for p = 0, M.GlobalCount - 1 do
		local c = N.md_global_get(p)
		if globals[p] ~= c then mismatch("global p=" .. p, -1, globals[p], c) end
	end
	return M.mismatches - before
end

function M.check_all()
	local n = 0
	for tg = 0, N.md_tg_max() - 1 do n = n + M.check(tg) end
	return n
end

local function changed(tg)
	if M.verify then M.check(tg) end
end

---------------------------------------------------------------------------
-- Taking the state over from C++

local function snapshot()
	active = N.md_tg_count()
	for tg = 0, N.md_tg_max() - 1 do
		N.md_tg_perf_get(tg, perf_buf)
		local s = {
			bank = N.md_tg_get(tg, P.VoiceBank),
			bank_msb = perf_buf.bank_msb,
			program = N.md_tg_get(tg, P.Program),
			channel = N.md_tg_get(tg, P.MIDIChannel),
			prev_channel = N.md_midi_prev_channel(tg),
			note_low = perf_buf.note_low, note_high = perf_buf.note_high,
			note_shift = perf_buf.note_shift,
			volume = perf_buf.volume, pan = perf_buf.pan,
			master_tune = perf_buf.detune, cutoff = perf_buf.cutoff,
			resonance = perf_buf.resonance, reverb_send = perf_buf.reverb_send,
			pb_range = perf_buf.pb_range, pb_step = perf_buf.pb_step,
			porta_mode = perf_buf.porta_mode, porta_gliss = perf_buf.porta_gliss,
			porta_time = perf_buf.porta_time, mono = perf_buf.mono,
			mw_range = perf_buf.mw_range, mw_target = perf_buf.mw_target,
			fc_range = perf_buf.fc_range, fc_target = perf_buf.fc_target,
			bc_range = perf_buf.bc_range, bc_target = perf_buf.bc_target,
			at_range = perf_buf.at_range, at_target = perf_buf.at_target,
		}
		tgs[tg] = s
	end
	for p = 0, M.GlobalCount - 1 do globals[p] = N.md_global_get(p) end
end

-- Lua owns the state (on) or C++ (off). On takes C++'s state over and
-- loads the voice banks; off has C++ load them, if it has none (LuaSynth
-- at start).
function M.enable(on)
	on = on and true or false
	if on == M.enabled then return end
	if on then
		snapshot()
		banks = voices.load(nil, headerless)
		for _, line in ipairs(banks.log) do print(line) end
		-- with LuaSynth at start C++ has none
		local first = voices.next_up(banks, voices.MaxBank)
		cpp_banks = voices.is_valid(banks, first) and N.md_bank_valid(first) ~= 0
	else
		banks = nil
		N.md_cpp_load_banks()
	end
	M.enabled = on
end

function M.start(cfg)
	cfg = cfg or {}
	expand_pc = cfg.ExpandPCAcrossBanks ~= false
	auto_dump = cfg.MIDIAutoVoiceDumpOnPC == true
	headerless = cfg.HeaderlessSysExVoices == true
	if cfg.LuaSynth then M.enable(true) end
end

---------------------------------------------------------------------------
-- The setters

-- The state of tg if it is active (C++'s setters ignore the others)
local function state(tg)
	if not M.enabled or tg >= active then return nil end
	return tgs[tg]
end

-- Simple setters: name = { field, convert(value) -> stored value }
local simple = {
	md_volume = { "volume", function(v) return clamp(uint(v), 0, 127) end },
	md_pan = { "pan", function(v) return clamp(uint(v), 0, 127) end },
	md_reverb_send = { "reverb_send", function(v) return clamp(uint(v), 0, 99) end },
	md_master_tune = { "master_tune", function(v) return clamp(int(v), -99, 99) end },
	md_cutoff = { "cutoff", function(v) return clamp(int(v), 0, 99) end },
	md_resonance = { "resonance", function(v) return clamp(int(v), 0, 99) end },
	md_mono = { "mono", function(v) return u8(v) ~= 0 and 1 or 0 end },
	md_pb_range = { "pb_range", function(v) return clamp(u8(v), 0, 12) end },
	md_pb_step = { "pb_step", function(v) return clamp(u8(v), 0, 12) end },
	md_porta_mode = { "porta_mode", function(v) return clamp(u8(v), 0, 1) end },
	md_porta_gliss = { "porta_gliss", function(v) return clamp(u8(v), 0, 1) end },
	md_porta_time = { "porta_time", function(v) return clamp(u8(v), 0, 99) end },
	md_mw_range = { "mw_range", u8 }, md_mw_target = { "mw_target", u8 },
	md_fc_range = { "fc_range", u8 }, md_fc_target = { "fc_target", u8 },
	md_bc_range = { "bc_range", u8 }, md_bc_target = { "bc_target", u8 },
	md_at_range = { "at_range", u8 }, md_at_target = { "at_target", u8 },
}

for name, def in pairs(simple) do
	local field, convert, set = def[1], def[2], N[name]
	M[name] = function(tg, v)
		set(tg, v)
		local s = state(tg)
		if s then
			s[field] = convert(v)
			changed(tg)
		end
	end
end

-- Natives that change no state kept here
for _, name in ipairs { "md_expression" } do M[name] = N[name] end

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
		changed(tg)
	end
end

---------------------------------------------------------------------------
-- Voice banks, bank select and program change. While Lua owns the state
-- it has the voice banks too (voices.lua, loaded by M.enable) and does
-- these itself, with C++'s trace lines: C++ only stores the result
-- (md_tg_store_voice) and loads the voice into the TG (md_perf_voice_load).

local function u32(v)			-- an int as printed with %u
	v = int(v)
	return v < 0 and v + 4294967296 or v
end

local function store(tg, s)
	N.md_tg_store_voice(tg, s.bank, s.bank_msb, s.program)
end

function M.md_bank_valid(bank)
	if not banks then return N.md_bank_valid(bank) end
	return voices.is_valid(banks, bank) and 1 or 0
end

function M.md_bank_next(bank, up)
	if not banks then return N.md_bank_next(bank, up) end
	if bank < 0 or bank > voices.MaxBank then return 0 end
	return up ~= 0 and voices.next_up(banks, bank) or voices.next_down(banks, bank)
end

local name_buf = ffi.new("char[256]")
function M.bank_name(bank)
	if not banks then
		N.md_bank_name(bank, name_buf, 256)
		return ffi.string(name_buf)
	end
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
	if M.verify and cpp_banks and valid ~= (N.md_bank_valid(bank) ~= 0) then
		mismatch("bank valid " .. bank, tg, valid, not valid)
	end
	if valid then
		s.bank = bank
		store(tg, s)
		N.md_parameter_changed()
	end
	changed(tg)
end

local function bank_msb(tg, msb)
	trace.write("synth", "bank_msb tg=%d msb=%d", tg, u32(msb))
	local s = state(tg)
	if not s then return end
	s.bank_msb = clamp(int(msb), 0, 127)
	store(tg, s)
	changed(tg)
end

local function bank_lsb(tg, lsb)
	trace.write("synth", "bank_lsb tg=%d lsb=%d", tg, u32(lsb))
	local s = state(tg)
	if not s then return end
	bank_select(tg, lshift(s.bank_msb, 7) + clamp(int(lsb), 0, 127))
end

local function same_voice(a, b)
	for i = 0, voices.VoiceSize - 1 do
		if a[i] ~= b[i] then return false end
	end
	return true
end

-- ProgramChange: with ExpandPCAcrossBanks, programs 32..127 are those of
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
	if M.verify and cpp_banks then
		N.md_bank_voice(s.bank + offset, program, check_buf)
		if not same_voice(voice, check_buf) then
			mismatch("voice " .. (s.bank + offset) .. "/" .. program, tg, "lua", "c++")
		end
	end
	N.md_perf_voice_load(tg, voice)
	store(tg, s)
	-- the voice back out over serial MIDI, if the TG has a channel
	if auto_dump and s.channel < 16 then
		N.md_voice_dump(tg, dump_buf)
		if N.md_midi_send("ttyS1", dump_buf, 163, 0) == 0 then
			print("No device found for name: ttyS1")
		end
	end
	N.md_parameter_changed()
	changed(tg)
end

function M.md_bank_select(tg, bank)
	if not banks then return N.md_bank_select(tg, bank) end
	if tg < N.md_tg_max() then bank_select(tg, bank) end
end

function M.md_bank_msb(tg, msb)
	if not banks then return N.md_bank_msb(tg, msb) end
	if tg < active then bank_msb(tg, msb) end
end

function M.md_bank_lsb(tg, lsb)
	if not banks then return N.md_bank_lsb(tg, lsb) end
	if tg < active then bank_lsb(tg, lsb) end
end

function M.md_program(tg, program)
	if not banks then return N.md_program(tg, program) end
	if tg < N.md_tg_max() then program_change(tg, program) end
end

-- The start-up state (phase J), set by M.boot() before the start-up
-- performance: what CMiniDexed's constructor and Initialize() set. Change
-- before main.start() runs, e.g. from a script on the SD card.
M.defaults = {
	-- global parameters, in this order
	globals = {
		{ "ReverbEnable", 1 }, { "ReverbSize", 70 }, { "ReverbHighDamp", 50 },
		{ "ReverbLowDamp", 50 }, { "ReverbLowPass", 30 }, { "ReverbDiffusion", 65 },
		{ "ReverbLevel", 99 }, { "CompressorEnable", 1 },
	},
	-- each active TG
	volume = 100, expression = 127, program = 0,
	-- Quirk: the voice's transpose is set to 24 (middle C), which stays if
	-- the start-up performance is not applied
	transpose = 24,
	-- the engine's controllers, without the stored parameters (a quirk:
	-- the stored targets say otherwise until a performance sets them):
	-- { kind (md_tg_controller), range, assignment or step, mode }
	controllers = {
		{ 0, 2, 0, 0 },		-- pitch bend: range 2, step 0
		{ 1, 99, 1, 0 },	-- modulation wheel
		{ 2, 99, 1, 0 },	-- foot
		{ 3, 99, 1, 0 },	-- breath
		{ 4, 99, 1, 0 },	-- aftertouch
	},
}

-- The start-up with LuaSynth (main.lua): the master volume and the
-- performance select channel from the settings, the defaults above, and
-- program 0 of each TG's bank.
local Transpose = 144			-- offset in the voice data
function M.boot(cfg)
	cfg = cfg or {}
	local d = M.defaults
	N.md_master_volume((cfg.MasterVolume or 64) / 127)
	for _, g in ipairs(d.globals) do
		M.md_global_set(M.G[g[1]], g[2])
	end
	-- 0: off, 1-15: that channel, more: omni (SetPerformanceSelectChannel;
	-- quirk: 16 is omni too)
	local ch = cfg.PerformanceSelectChannel or 0
	M.md_global_set(M.G.PerformanceSelectChannel,
			ch == 0 and Disabled or ch < 16 and ch - 1 or Omni)
	for tg = 0, active - 1 do
		local s = tgs[tg]
		M.md_volume(tg, d.volume)
		N.md_expression(tg, d.expression)
		M.md_program(tg, d.program)
		N.md_voice_data(tg, Transpose, d.transpose)
		for _, c in ipairs(d.controllers) do
			N.md_tg_controller(tg, c[1], c[2], c[3], c[4] or 0)
		end
		M.md_pan(tg, s.pan)
		M.md_reverb_send(tg, s.reverb_send)
	end
end

function M.md_note_limits(tg, low, high, shift)
	N.md_note_limits(tg, low, high, shift)
	-- SetNoteLimits stores for inactive TGs too
	local s = M.enabled and tgs[tg]
	if s then
		s.note_low, s.note_high, s.note_shift = uint(low), uint(high), int(shift)
		changed(tg)
	end
end

-- SetTGParameter
local tg_set = {
	[P.MIDIChannel] = function(s, v) store_channel(s, u8(v)) end,
}
for name, def in pairs(simple) do
	local p = ({ md_volume = P.Volume, md_pan = P.Pan, md_master_tune = P.MasterTune,
		md_cutoff = P.Cutoff, md_resonance = P.Resonance,
		md_reverb_send = P.ReverbSend, md_pb_range = P.PitchBendRange,
		md_pb_step = P.PitchBendStep, md_porta_mode = P.PortamentoMode,
		md_porta_gliss = P.PortamentoGlissando, md_porta_time = P.PortamentoTime,
		md_mono = P.MonoMode })[name]
	if p then
		local field, convert = def[1], def[2]
		tg_set[p] = function(s, v) s[field] = convert(v) end
	end
end
-- setModController: the range, or one bit of the target
for i, m in ipairs(Mod) do
	local base = P.MWRange + (i - 1) * 4
	tg_set[base] = function(s, v) s[m[1]] = u8(v) end
	for bitno = 0, 2 do
		tg_set[base + 1 + bitno] = function(s, v)
			local mask = lshift(1, bitno)
			if clamp(u8(v), 0, 1) == 1 then
				s[m[2]] = band(bor(s[m[2]], mask), 255)
			else
				s[m[2]] = band(s[m[2]], bxor(mask, 255))
			end
		end
	end
end

local voice_set = {
	[P.VoiceBank] = bank_select, [P.VoiceBankMSB] = bank_msb,
	[P.VoiceBankLSB] = bank_lsb, [P.Program] = program_change,
}

function M.md_tg_set(tg, p, v)
	if banks and voice_set[p] then
		if tg < active then	-- md_tg_set: active TGs only
			trace.write("synth", "tg_set tg=%d p=%d v=%d", tg, p, int(v))
			voice_set[p](tg, v)
		end
		return
	end
	N.md_tg_set(tg, p, v)
	local s = state(tg)
	local set = tg_set[p]
	if s and set then
		set(s, int(v))
		changed(tg)
	end
end

function M.md_tg_get(tg, p)
	local s = M.enabled and tgs[tg]
	if not s or p < 0 or p >= M.ParameterCount then return N.md_tg_get(tg, p) end
	return get(s, p)
end

function M.md_midi_prev_channel(tg)
	local s = M.enabled and tgs[tg]
	if not s then return N.md_midi_prev_channel(tg) end
	return s.prev_channel
end

-- The MIDI channel of a TG (as md_tg_get(tg, MIDIChannel), but quicker)
function M.channel(tg)
	local s = M.enabled and tgs[tg]
	if not s then return N.md_tg_get(tg, P.MIDIChannel) end
	return s.channel
end

-- SetParameter stores the value as it is given
function M.md_global_set(p, v)
	N.md_global_set(p, v)
	if M.enabled and p >= 0 and p < M.GlobalCount then
		globals[p] = int(v)
		if M.verify then M.check(-1) end
	end
end

function M.md_global_get(p)
	if not M.enabled or p < 0 or p >= M.GlobalCount then return N.md_global_get(p) end
	return globals[p]
end

-- The state as C++ has it, one line per TG and one for the globals, with a
-- hash of each TG's voice (its SysEx dump): to compare two runs
function M.dump()
	local lines = {}
	for tg = 0, N.md_tg_max() - 1 do
		local v = {}
		for p = 0, M.ParameterCount - 1 do v[#v + 1] = N.md_tg_get(tg, p) end
		N.md_tg_perf_get(tg, perf_buf)
		N.md_voice_dump(tg, dump_buf)
		local h = 0			-- exact in a double: h * 31 < 2^37
		for i = 0, 162 do h = (h * 31 + dump_buf[i]) % 4294967296 end
		lines[#lines + 1] = string.format("tg%d %s limits %d %d %d msb %d prev %d voice %08x",
			tg, table.concat(v, " "), perf_buf.note_low, perf_buf.note_high,
			perf_buf.note_shift, perf_buf.bank_msb, N.md_midi_prev_channel(tg), h)
	end
	local g = {}
	for p = 0, M.GlobalCount - 1 do g[#g + 1] = N.md_global_get(p) end
	lines[#lines + 1] = "globals " .. table.concat(g, " ")
	-- the engine's own state (phase J): what no parameter shows
	for tg = 0, N.md_tg_count() - 1 do
		N.md_test_engine(tg, engine_buf, 512)
		lines[#lines + 1] = ("engine tg%d %s"):format(tg, ffi.string(engine_buf))
	end
	N.md_test_engine(-1, engine_buf, 512)
	lines[#lines + 1] = "engine " .. ffi.string(engine_buf)
	return lines
end

-- The state of a TG for saving a performance (the fields of md_tg_perf),
-- or nil while C++ owns the state
function M.tg_state(tg)
	return M.enabled and tgs[tg] or nil
end

return M
