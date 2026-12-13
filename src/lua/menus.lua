-- menus.lua: the menus' data, apart from menu.lua's engine: the voice
-- parameter numbers, how values show, the range of each editable value,
-- and the menus themselves (M.build). A card's SD:/lua/menus.lua replaces
-- this file: change it there to reorder, rename or leave out items without
-- copying the engine (scripts can also add items: the menu.build hook).
--
-- An item is { name = "Volume", handler = H.tg, param = "volume" }: the
-- handlers are menu.lua's (menu.handlers); a submenu's handler is H.menu,
-- with menu = { item, ... }.

local N = require "native"
local S = require "synth"
local voices = require "voices"
local channels = require "channels"
local perfs = require "performance"

local M = {}

local P = S.G				-- the global parameters (md_global_get/set)
M.MaxVoiceBank, M.VoicesPerBank = voices.MaxBank, voices.PerBank
local MaxVoiceBank, VoicesPerBank = M.MaxVoiceBank, M.VoicesPerBank
M.columns = 16				-- the display's (menu.reset sets it)
local Handlers				-- build's

-- DexedVoiceParameters and DexedVoiceOPParameters
local V = {
	PitchEGR1 = 0, PitchEGL1 = 4, Algorithm = 8, Feedback = 9, OscKeySync = 10,
	LFOSpeed = 11, LFODelay = 12, LFOPitchModDep = 13, LFOAmpModDep = 14,
	LFOSync = 15, LFOWave = 16, LFOPitchModSens = 17, Transpose = 18,
}
local OP = {
	EGR1 = 0, EGL1 = 4, BreakPoint = 8, LeftDepth = 9, RightDepth = 10,
	LeftCurve = 11, RightCurve = 12, RateScale = 13, AmpModSens = 14,
	KeyVelSens = 15, OutputLevel = 16, OscMode = 17, FreqCoarse = 18,
	FreqFine = 19, OscDetune = 20, Enable = 21,
}

M.V, M.OP = V, OP

---------------------------------------------------------------------------
-- Value formatting

local Block = "\255"			-- the block character

-- A bar of columns - 2 characters (14 on a 16-column display)
local function to_volume(v)
	local length = math.max(M.columns - 2, 1)
	local filled = math.floor((v * length + 63) / 127)
	local t = {}
	for i = 0, length - 1 do t[#t + 1] = i < filled and Block or "." end
	return table.concat(t)
end

-- A marker on a line of columns - 3 characters, ":" at the centre
local function to_pan(v)
	local length = math.max(M.columns - 3, 3)
	local half = math.floor(length / 2)
	local marker = ("."):rep(half) .. ":" .. ("."):rep(length - half - 1)
	local i = math.floor(v * length / 127)
	if i == length then i = length - 1 end
	return marker:sub(1, i) .. Block .. marker:sub(i + 2)
end

-- A channel by its place in channels.All (1-18: 1-16, omni, off)
local function to_midi_channel(n) return channels.name(channels.All[n]) end

local function names(list)
	return function(v) return list[v + 1] or tostring(v) end
end

local to_on_off = names { "Off", "On" }

local NoteNames = {}
do
	local n = { "A", "A#", "B", "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#" }
	for i = 0, 99 do
		-- A-1 is index 0; the octave number changes at C
		NoteNames[i] = n[i % 12 + 1] .. math.floor((i + 9) / 12 - 1)
	end
end
local NoteC3 = 39

local function to_detune(v)
	v = v - 7
	return v > 0 and "+" .. v or tostring(v)
end

-- A MIDI note number as the performances count (C3 is 60)
local MIDINoteNames = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }
local function to_note(v)
	return MIDINoteNames[v % 12 + 1] .. (math.floor(v / 12) - 2)
end

local function to_signed(v)
	return v > 0 and "+" .. v or tostring(v)
end

M.Format = {
	volume = to_volume,
	pan = to_pan,
	midi_channel = to_midi_channel,
	on_off = to_on_off,
	algorithm = function(v) return tostring(v + 1) end,
	lfo_wave = names { "Triangle", "Saw down", "Saw up", "Square", "Sine", "Sample/Hold" },
	transpose = function(v) return NoteNames[v + NoteC3 - 24] or tostring(v) end,
	breakpoint = function(v) return NoteNames[v] or tostring(v) end,
	curve = names { "-Lin", "-Exp", "+Exp", "+Lin" },
	osc_mode = names { "Ratio", "Fixed" },
	detune = to_detune,
	porta_mode = names { "Fingered", "Full time" },
	porta_gliss = names { "Off", "On" },
	poly_mono = names { "Poly", "Mono" },
	note = to_note,
	signed = to_signed,
	every = function(v) return v == 1 and "All" or "1 in " .. v end,
}
local F = M.Format

-- { min, max, step, format, to_number, from_number }: an editable value.
-- The menus step a number from min to max; a value that is not a number
-- (a channel's "omni", a switch's true) has to_number(value) and
-- from_number(n), and format(n) shows the number.
function M.range(min, max, step, format)
	return { min = min, max = max, step = step or 1, format = format }
end
local range = M.range

-- The number a menu steps for a value, and back
function M.to_number(p, v)
	if p.to_number then return p.to_number(v) end
	return v
end

function M.from_number(p, n)		-- (not "and/or": a switch's value can be false)
	if p.from_number then return p.from_number(n) end
	return n
end

local perf = require "perf"
local function channel_range()
	local p = range(1, #channels.All, 1, F.midi_channel)
	p.to_number = function(v) return perf.to_number("channel", v) end
	p.from_number = function(n) return perf.from_number("channel", n) end
	return p
end

M.GlobalParameters = {
	[P.PerformanceSelectChannel] = channel_range(),
	[P.PerformanceBank] = range(1, perf.Banks),
}

-- The TG parameters, by their path in a performance file: the range is
-- the TG setting's (lua/perf.lua: a switch is 0-1, a choice 0 to the
-- last); here only how they step and show ({ step, format }: by 1, as a
-- number, a switch as on/off, unless TGLook says)
M.TGParameters = {
	["bank"] = range(1, MaxVoiceBank),
	["voice"] = range(1, VoicesPerBank),
	["channel"] = channel_range(),		-- then omni, off
}
local TGLook = {
	volume = { 8, F.volume }, pan = { 8, F.pan },
	["portamento.mode"] = { 1, F.porta_mode }, ["portamento.glissando"] = { 1, F.porta_gliss },
	mono = { 1, F.poly_mono },
}
for _, row in ipairs(perf.tg_schema) do
	if row.param then
		local look = TGLook[row[1]] or (row[2] == "bool" and { 1, F.on_off }) or {}
		local max = row.max or (row.choices and #row.choices - 1) or 1
		local p = range(row.min or 0, max, look[1], look[2])
		if row.choices or row[2] == "bool" then
			p.to_number = function(v) return perf.to_number(row, v) end
			p.from_number = function(n) return perf.from_number(row, n) end
		end
		M.TGParameters[row[1]] = p
	end
end

-- A voice byte's range: 0 to the engine's limit (voices.Max). The voice's
-- parameter p is byte Common + p; an operator's is byte p of each
-- operator's OpSize (OP6's: 0 .. OpSize - 1).
local function voice_range(offset, format)
	return range(0, voices.Max[offset], 1, format)
end
-- How the values show (a number if none)
local VoiceFormats = {
	[V.Algorithm] = F.algorithm, [V.OscKeySync] = F.on_off, [V.LFOSync] = F.on_off,
	[V.LFOWave] = F.lfo_wave, [V.Transpose] = F.transpose,
}
local OPFormats = {
	[OP.BreakPoint] = F.breakpoint, [OP.LeftCurve] = F.curve, [OP.RightCurve] = F.curve,
	[OP.OscMode] = F.osc_mode, [OP.OscDetune] = F.detune,
}
M.VoiceParameters, M.OPParameters = {}, {}
for p = 0, V.Transpose do
	M.VoiceParameters[p] = voice_range(voices.Common + p, VoiceFormats[p])
end
for p = 0, voices.OpSize - 1 do
	M.OPParameters[p] = voice_range(p, OPFormats[p])
end
M.OPParameters[OP.Enable] = range(0, 1, 1, F.on_off)	-- a bit of the operator mask

---------------------------------------------------------------------------
-- The menus

-- A menu of items with one handler: { { name, param }, ... }
local function items(handler, list)
	local menu = {}
	for i, it in ipairs(list) do menu[i] = { name = it[1], handler = handler, param = it[2] } end
	return menu
end

local function item(name, handler, param) return { name = name, handler = handler, param = param or 0 } end
local function submenu(name, menu, param) return { name = name, handler = Handlers.menu, menu = menu, param = param or 0 } end

-- A menu of items, less those whose when is false: { item, ... }
local function list(t)
	local out = {}
	for _, it in ipairs(t) do
		if it.when ~= false then
			it.when = nil
			out[#out + 1] = it
		end
	end
	return out
end

-- The menus: { root = , main = , tg = , ... } (menu.lua keeps them as
-- menu.menus; root is the one it starts at). E: the engine's
-- { H = the handlers, fx_label, fx_menu }.
function M.build(E)
	local H, fx_label, fx_menu = E.H, E.fx_label, E.fx_menu
	Handlers = H
	local Root, Main, TGMenu, Effects, Reverb, EditVoice, Operator, Save
	local PitchBend, Portamento, Performance, Modulation, ModulationParameters
	local NoteLimits, Unison, AllTGs, MIDIMenu, Response
	local multi = N.md_tg_max() > 1

	PitchBend = items(H.tg2, {
		{ "Bend Range", "pitch_bend.range" }, { "Bend Step", "pitch_bend.step" },
	})
	Portamento = items(H.tg2, {
		{ "Mode", "portamento.mode" }, { "Glissando", "portamento.glissando" },
		{ "Time", "portamento.time" },
	})
	-- param: the parameter, after the controller (Modulation's param):
	-- "mod_wheel" .. "." .. "range"
	ModulationParameters = items(H.modulation, {
		{ "Range", "range" }, { "Pitch", "pitch" }, { "Amplitude", "amplitude" }, { "EG Bias", "eg_bias" },
	})
	Modulation = {
		submenu("Mod. Wheel", ModulationParameters, "mod_wheel"),
		submenu("Foot Control", ModulationParameters, "foot_control"),
		submenu("Breath Control", ModulationParameters, "breath_control"),
		submenu("Aftertouch", ModulationParameters, "aftertouch"),
	}

	Operator = items(H.op, {
		{ "Output Level", OP.OutputLevel }, { "Freq Coarse", OP.FreqCoarse },
		{ "Freq Fine", OP.FreqFine }, { "Osc Detune", OP.OscDetune },
		{ "Osc Mode", OP.OscMode },
		{ "EG Rate 1", OP.EGR1 }, { "EG Rate 2", OP.EGR1 + 1 },
		{ "EG Rate 3", OP.EGR1 + 2 }, { "EG Rate 4", OP.EGR1 + 3 },
		{ "EG Level 1", OP.EGL1 }, { "EG Level 2", OP.EGL1 + 1 },
		{ "EG Level 3", OP.EGL1 + 2 }, { "EG Level 4", OP.EGL1 + 3 },
		{ "Break Point", OP.BreakPoint }, { "L Key Depth", OP.LeftDepth },
		{ "R Key Depth", OP.RightDepth }, { "L Key Scale", OP.LeftCurve },
		{ "R Key Scale", OP.RightCurve }, { "Rate Scaling", OP.RateScale },
		{ "A Mod Sens.", OP.AmpModSens }, { "K Vel. Sens.", OP.KeyVelSens },
		{ "Enable", OP.Enable },
	})

	EditVoice = {}
	for op = 1, 6 do EditVoice[#EditVoice + 1] = submenu("OP" .. op, Operator, op) end
	for _, it in ipairs(items(H.voice, {
		{ "Algorithm", V.Algorithm }, { "Feedback", V.Feedback },
		{ "P EG Rate 1", V.PitchEGR1 }, { "P EG Rate 2", V.PitchEGR1 + 1 },
		{ "P EG Rate 3", V.PitchEGR1 + 2 }, { "P EG Rate 4", V.PitchEGR1 + 3 },
		{ "P EG Level 1", V.PitchEGL1 }, { "P EG Level 2", V.PitchEGL1 + 1 },
		{ "P EG Level 3", V.PitchEGL1 + 2 }, { "P EG Level 4", V.PitchEGL1 + 3 },
		{ "Osc Key Sync", V.OscKeySync }, { "LFO Speed", V.LFOSpeed },
		{ "LFO Delay", V.LFODelay }, { "LFO PMD", V.LFOPitchModDep },
		{ "LFO AMD", V.LFOAmpModDep }, { "LFO Sync", V.LFOSync },
		{ "LFO Wave", V.LFOWave }, { "P Mod Sens.", V.LFOPitchModSens },
		{ "Transpose", V.Transpose },
	})) do EditVoice[#EditVoice + 1] = it end
	EditVoice[#EditVoice + 1] = item("Name", H.text, "voice_name")
	EditVoice[#EditVoice + 1] = item("Store", H.store)
	EditVoice[#EditVoice + 1] = item("Randomize", H.randomize, "voice")

	NoteLimits = items(H.notes, {
		{ "Low", "low" }, { "High", "high" }, { "Shift", "shift" }, { "Filter", "filter" },
		{ "Filter Pos", "filter_pos" }, { "Split", "split" },
	})
	Unison = items(H.unison, { { "Voices", "voices" }, { "Detune", "detune" }, { "Spread", "spread" } })
	Response = items(H.response, {
		{ "Velocity", "velocity" }, { "Mod Wheel", "mod_wheel" }, { "Foot", "foot_control" },
		{ "Breath", "breath_control" }, { "Aftertouch", "aftertouch" },
	})

	TGMenu = list {
		item("Voice", H.program),
		item("Bank", H.voice_bank),
		item("Volume", H.tg, "volume"),
		{ name = "Pan", handler = H.tg, param = "pan", when = multi },
		{ name = "Reverb-Send", handler = H.tg, param = "reverb_send", when = multi },
		{ name = "Delay-Send", handler = H.tg, param = "delay_send", when = multi },
		item("Detune", H.tg, "detune"),
		item("Cutoff", H.tg, "cutoff"),
		item("Resonance", H.tg, "resonance"),
		submenu("Pitch Bend", PitchBend),
		submenu("Portamento", Portamento),
		item("Poly/Mono", H.tg, "mono"),
		submenu("Modulation", Modulation),
		item("Channel", H.tg, "channel"),
		{ name = "Device", handler = H.device, param = 0 },
		submenu("Edit Voice", EditVoice),
		submenu("Note Limits", NoteLimits),
		{ name = "Unison", handler = H.menu, menu = Unison, param = 0, when = multi },
		item("Delay", H.tg_delay),
		item("Compressor", H.tg, "compressor"),
		submenu("Response", Response),
	}

	-- each effect in the route (those in another's section are in its
	-- menu: Dattorro's in the reverb's)
	Effects = {}
	for _, effect in ipairs(require("fx").effects) do
		if not effect.section:match("%.") then
			Effects[#Effects + 1] = { name = fx_label(effect.name), handler = H.menu,
						  menu = fx_menu(effect), param = 0 }
		end
	end
	Reverb = Effects[1] and Effects[1].menu

	Save = {
		item("Overwrite", H.save, "overwrite"),
		item("New", H.text, "performance_name"),
		item("Save as default", H.save, "default"),
	}
	Save[1].detail = function() return perfs.name(perfs.current()) end
	Performance = {
		item("Load", H.performance, "load"),
		submenu("Save", Save),
		item("Delete", H.performance, "delete"),
		item("Bank", H.perf_bank),
		item("PCCH", H.global, P.PerformanceSelectChannel),
		item("Randomize", H.randomize, "every_tg"),
	}
	AllTGs = {
		item("Voice", H.all_voice, "voice"), item("Bank", H.all_voice, "bank"),
	}
	for _, it in ipairs(items(H.all, {
		{ "Volume", "volume" }, { "Pan", "pan" }, { "Reverb-Send", "reverb_send" },
		{ "Detune", "detune" }, { "Cutoff", "cutoff" }, { "Resonance", "resonance" },
		{ "Bend Range", "pitch_bend.range" }, { "Porta Time", "portamento.time" },
		{ "Poly/Mono", "mono" }, { "Channel", "channel" },
	})) do AllTGs[#AllTGs + 1] = it end
	AllTGs[#AllTGs + 1] = item("Delay-Send", H.all, "delay_send")
	AllTGs[#AllTGs + 1] = item("Compressor", H.all, "compressor")
	MIDIMenu = {
		item("Thru In", H.thru, "from"), item("Thru Out", H.thru, "to"),
		item("Learn CC", H.learn, "learn"), item("Forget CCs", H.learn, "forget"),
	}

	Main = {}
	for tg = 1, N.md_tg_max() do Main[#Main + 1] = submenu("TG" .. tg, TGMenu, tg) end
	for _, it in ipairs(list {
		{ name = "Effects", handler = H.menu, menu = Effects, param = 0, when = multi },
		item("Master Volume", H.master_volume),
		submenu("Performance", Performance),
		{ name = "All TGs", handler = H.menu, menu = AllTGs, param = 0, when = multi },
		submenu("MIDI", MIDIMenu),
	}) do Main[#Main + 1] = it end
	Root = { submenu("MiniDexed", Main) }

	local m = {}
	m.root, m.main, m.tg, m.effects, m.reverb = Root, Main, TGMenu, Effects, Reverb
	m.edit_voice, m.operator, m.save = EditVoice, Operator, Save
	m.pitch_bend, m.portamento, m.performance = PitchBend, Portamento, Performance
	m.modulation, m.modulation_parameters = Modulation, ModulationParameters
	m.note_limits, m.unison, m.all_tgs, m.midi = NoteLimits, Unison, AllTGs, MIDIMenu
	m.response = Response
	return m
end

return M
