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
local perfs = require "performance"

local M = {}

local P = S.G				-- the global parameters (md_global_get/set)
M.MaxVoiceBank, M.VoicesPerBank = 16383, 32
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

local to_midi_channel = require("channels").name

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

-- { min, max, step, format }: an editable value
function M.range(min, max, step, format)
	return { min = min, max = max, step = step or 1, format = format }
end
local range = M.range

M.GlobalParameters = {
	[P.PerformanceSelectChannel] = range(0, 17, 1, F.midi_channel),
	[P.PerformanceBank] = range(0, require("perf").Banks - 1),
}

M.TGParameters = {
	["bank"] = range(0, MaxVoiceBank),
	["program"] = range(0, VoicesPerBank - 1),
	["volume"] = range(0, 127, 8, F.volume),
	["pan"] = range(0, 127, 8, F.pan),
	["master_tune"] = range(-99, 99),
	["cutoff"] = range(0, 99), ["resonance"] = range(0, 99),
	["channel"] = range(0, 17, 1, F.midi_channel),
	["reverb_send"] = range(0, 99),
	["pb_range"] = range(0, 12), ["pb_step"] = range(0, 12),
	["porta_mode"] = range(0, 1, 1, F.porta_mode),
	["porta_gliss"] = range(0, 1, 1, F.porta_gliss),
	["porta_time"] = range(0, 99),
	["mono"] = range(0, 1, 1, F.poly_mono),
	["delay_send"] = range(0, 99),
	["compressor"] = range(0, 1, 1, F.on_off),
}
-- Modulation: range, then pitch, amplitude and EG bias, per controller
for _, c in ipairs { "mw", "fc", "bc", "at" } do
	M.TGParameters[c .. "_range"] = range(0, 99)
	for _, k in ipairs { "pitch", "amplitude", "eg_bias" } do
		M.TGParameters[c .. "_" .. k] = range(0, 1, 1, F.on_off)
	end
end

M.VoiceParameters = {
	[V.Algorithm] = range(0, 31, 1, F.algorithm),
	[V.Feedback] = range(0, 7),
	[V.OscKeySync] = range(0, 1, 1, F.on_off),
	[V.LFOSpeed] = range(0, 99), [V.LFODelay] = range(0, 99),
	[V.LFOPitchModDep] = range(0, 99), [V.LFOAmpModDep] = range(0, 99),
	[V.LFOSync] = range(0, 1, 1, F.on_off),
	[V.LFOWave] = range(0, 5, 1, F.lfo_wave),
	[V.LFOPitchModSens] = range(0, 7),
	[V.Transpose] = range(0, 48, 1, F.transpose),
}
M.OPParameters = {
	[OP.BreakPoint] = range(0, 99, 1, F.breakpoint),
	[OP.LeftDepth] = range(0, 99), [OP.RightDepth] = range(0, 99),
	[OP.LeftCurve] = range(0, 3, 1, F.curve), [OP.RightCurve] = range(0, 3, 1, F.curve),
	[OP.RateScale] = range(0, 7), [OP.AmpModSens] = range(0, 3),
	[OP.KeyVelSens] = range(0, 7), [OP.OutputLevel] = range(0, 99),
	[OP.OscMode] = range(0, 1, 1, F.osc_mode),
	[OP.FreqCoarse] = range(0, 31), [OP.FreqFine] = range(0, 99),
	[OP.OscDetune] = range(0, 14, 1, F.detune),
	[OP.Enable] = range(0, 1, 1, F.on_off),
}
-- The EG rates and levels: 4 of each
for i = 0, 7 do
	M.VoiceParameters[V.PitchEGR1 + i] = range(0, 99)
	M.OPParameters[OP.EGR1 + i] = range(0, 99)
end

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
		{ "Bend Range", "pb_range" }, { "Bend Step", "pb_step" },
	})
	Portamento = items(H.tg2, {
		{ "Mode", "porta_mode" }, { "Glissando", "porta_gliss" },
		{ "Time", "porta_time" },
	})
	-- param: the parameter, after the controller (Modulation's param): "mw" .. "_range"
	ModulationParameters = items(H.modulation, {
		{ "Range", "range" }, { "Pitch", "pitch" }, { "Amplitude", "amplitude" }, { "EG Bias", "eg_bias" },
	})
	Modulation = {
		submenu("Mod. Wheel", ModulationParameters, "mw"),
		submenu("Foot Control", ModulationParameters, "fc"),
		submenu("Breath Control", ModulationParameters, "bc"),
		submenu("Aftertouch", ModulationParameters, "at"),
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

	-- The OPs come first: items before them would change the OP shortcuts
	EditVoice = {}
	for op = 0, 5 do EditVoice[#EditVoice + 1] = submenu("OP" .. (op + 1), Operator, op) end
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
	EditVoice[#EditVoice + 1] = item("Name", H.text, 3)
	EditVoice[#EditVoice + 1] = item("Store", H.store)
	EditVoice[#EditVoice + 1] = item("Randomize", H.randomize, 0)

	NoteLimits = items(H.notes, {
		{ "Low", 0 }, { "High", 1 }, { "Shift", 2 }, { "Filter", 3 }, { "Filter Pos", 4 },
		{ "Split", 5 },
	})
	Unison = items(H.unison, { { "Voices", 0 }, { "Detune", 1 }, { "Spread", 2 } })
	Response = items(H.response, {
		{ "Velocity", 0 }, { "Mod Wheel", 1 }, { "Foot", 2 }, { "Breath", 3 },
		{ "Aftertouch", 4 },
	})

	TGMenu = list {
		item("Voice", H.program),
		item("Bank", H.voice_bank),
		item("Volume", H.tg, "volume"),
		{ name = "Pan", handler = H.tg, param = "pan", when = multi },
		{ name = "Reverb-Send", handler = H.tg, param = "reverb_send", when = multi },
		{ name = "Delay-Send", handler = H.tg, param = "delay_send", when = multi },
		item("Detune", H.tg, "master_tune"),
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
		item("Overwrite", H.save, 0),
		item("New", H.text, 1),
		item("Save as default", H.save, 1),
	}
	Save[1].detail = function() return perfs.name(perfs.current()) end
	Performance = {
		item("Load", H.performance, 0),
		submenu("Save", Save),
		item("Delete", H.performance, 1),
		item("Bank", H.perf_bank),
		item("PCCH", H.global, P.PerformanceSelectChannel),
		item("Randomize", H.randomize, 1),
	}
	AllTGs = {
		item("Voice", H.all_voice, 0), item("Bank", H.all_voice, 1),
	}
	for _, it in ipairs(items(H.all, {
		{ "Volume", "volume" }, { "Pan", "pan" }, { "Reverb-Send", "reverb_send" },
		{ "Detune", "master_tune" }, { "Cutoff", "cutoff" }, { "Resonance", "resonance" },
		{ "Bend Range", "pb_range" }, { "Porta Time", "porta_time" },
		{ "Poly/Mono", "mono" }, { "Channel", "channel" },
	})) do AllTGs[#AllTGs + 1] = it end
	AllTGs[#AllTGs + 1] = item("Delay-Send", H.all, "delay_send")
	AllTGs[#AllTGs + 1] = item("Compressor", H.all, "compressor")
	MIDIMenu = {
		item("Thru In", H.thru, 0), item("Thru Out", H.thru, 1),
		item("Learn CC", H.learn, 0), item("Forget CCs", H.learn, 1),
	}

	-- The TGs come first: items before them would change the TG shortcuts
	-- (stack_selection[0])
	Main = {}
	for tg = 0, N.md_tg_max() - 1 do Main[#Main + 1] = submenu("TG" .. (tg + 1), TGMenu, tg) end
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
