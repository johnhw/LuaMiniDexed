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

local bit = require "bit"
local native = require "native"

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

local perf_buf = require("ffi").new("md_tg_perf")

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

-- Lua owns the state (on) or C++ (off). On takes C++'s state over.
function M.enable(on)
	if on and not M.enabled then snapshot() end
	M.enabled = on and true or false
end

function M.start(cfg)
	expand_pc = not cfg or cfg.ExpandPCAcrossBanks ~= false
	if cfg and cfg.LuaSynth then M.enable(true) end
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

-- BankSelect: only a bank that is loaded
local function store_bank(s, bank)
	bank = clamp(bank, 0, 16383)
	if N.md_bank_valid(bank) ~= 0 then s.bank = bank end
end

function M.md_bank_select(tg, bank)
	N.md_bank_select(tg, bank)
	local s = state(tg)
	if s then
		store_bank(s, uint(bank))
		changed(tg)
	end
end

function M.md_bank_msb(tg, msb)
	N.md_bank_msb(tg, msb)
	local s = state(tg)
	if s then
		s.bank_msb = clamp(uint(msb), 0, 127)
		changed(tg)
	end
end

function M.md_bank_lsb(tg, lsb)
	N.md_bank_lsb(tg, lsb)
	local s = state(tg)
	if s then
		store_bank(s, lshift(s.bank_msb, 7) + clamp(uint(lsb), 0, 127))
		changed(tg)
	end
end

-- ProgramChange: with ExpandPCAcrossBanks, programs 32..127 are those of
-- the next three banks (the TG's bank stays)
function M.md_program(tg, program)
	N.md_program(tg, program)
	local s = state(tg)
	if s then
		program = uint(program)
		s.program = expand_pc and clamp(program, 0, 127) % 32 or clamp(program, 0, 31)
		changed(tg)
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
	[P.VoiceBank] = function(s, v) store_bank(s, v) end,
	[P.VoiceBankMSB] = function(s, v) s.bank_msb = clamp(v, 0, 127) end,
	[P.VoiceBankLSB] = function(s, v) store_bank(s, lshift(s.bank_msb, 7) + clamp(v, 0, 127)) end,
	[P.Program] = function(s, v)
		s.program = expand_pc and clamp(v, 0, 127) % 32 or clamp(v, 0, 31)
	end,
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

function M.md_tg_set(tg, p, v)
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

-- The state of a TG for saving a performance (the fields of md_tg_perf),
-- or nil while C++ owns the state
function M.tg_state(tg)
	return M.enabled and tgs[tg] or nil
end

return M
