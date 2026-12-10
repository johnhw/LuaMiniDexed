-- menu.lua: the menus, a port of CUIMenu. The UI input (ui.lua) sends its
-- menu events here, and the display is written with display.write
-- (lua/display.lua). The state is read and changed through synth.lua.
--
-- The menus are data: each menu is a list of items
--   { name, handler, menu = submenu, param = n }
-- Scripts add items with the menu.build hook (hooks.lua): a handler gets
-- the menu events (M.Events) and writes the display; M.value_item makes
-- an item that edits a value.
-- and each editable parameter has a { min, max, step, format } entry.
-- Behaviour is CUIMenu's (notes/lua-plan.md, phase F), less the quirks
-- fixed in Step 7 (devplan.md).
--
-- Redraws that C++ asks for (a parameter changed, a performance loaded)
-- come through md_menu_pending and are done in M.tick().

local ffi = require "ffi"
local native = require "native"
local trace = require "trace"
local perfs = require "performance"
local hooks = require "hooks"

local N = native
local S = require "synth"
local M = {}

local RouteMenu = 0x20000		-- MD_ROUTE_MENU
local PendingUpdate, PendingParameter = 1, 2

-- Menu events (CUIMenu::TMenuEvent)
local Update, UpdateParameter, Select, Back, Home = 0, 1, 2, 3, 4
local StepDown, StepUp, PressAndStepDown, PressAndStepUp = 5, 6, 7, 8
local PgmUp, PgmDown, BankUp, BankDown, TGUp, TGDown = 9, 10, 11, 12, 13, 14
M.Events = {
	Update = Update, UpdateParameter = UpdateParameter, Select = Select,
	Back = Back, Home = Home, StepDown = StepDown, StepUp = StepUp,
	PressAndStepDown = PressAndStepDown, PressAndStepUp = PressAndStepUp,
	PgmUp = PgmUp, PgmDown = PgmDown, BankUp = BankUp, BankDown = BankDown,
	TGUp = TGUp, TGDown = TGDown,
}

local Omni, Disabled = 16, 17		-- CMIDIDevice
local NoOP = 6				-- CMiniDexed::NoOP
local MaxVoiceBank, VoicesPerBank = 16383, 32
M.MessageTime = 1500000			-- us a "Completed" message stays

-- CMiniDexed::TParameter
local P = {
	CompressorEnable = 0, ReverbEnable = 1, ReverbSize = 2, ReverbHighDamp = 3,
	ReverbLowDamp = 4, ReverbLowPass = 5, ReverbDiffusion = 6, ReverbLevel = 7,
	PerformanceSelectChannel = 8, PerformanceBank = 9,
}

-- CMiniDexed::TTGParameter
local TG = {
	VoiceBank = 0, Program = 3, Volume = 4, Pan = 5, MasterTune = 6,
	Cutoff = 7, Resonance = 8, MIDIChannel = 9, ReverbSend = 10,
	PitchBendRange = 11, PitchBendStep = 12, PortamentoMode = 13,
	PortamentoGlissando = 14, PortamentoTime = 15, MonoMode = 16,
	MWRange = 17, FCRange = 21, BCRange = 25, ATRange = 29,
}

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

---------------------------------------------------------------------------
-- Value formatting

local Block = "\255"			-- the block character
local columns = 16			-- LCDColumns (M.reset)

-- A bar of columns - 2 characters (14 on a 16-column display)
local function to_volume(v)
	local length = math.max(columns - 2, 1)
	local filled = math.floor((v * length + 63) / 127)
	local t = {}
	for i = 0, length - 1 do t[#t + 1] = i < filled and Block or "." end
	return table.concat(t)
end

-- A marker on a line of columns - 3 characters, ":" at the centre
local function to_pan(v)
	local length = math.max(columns - 3, 3)
	local half = math.floor(length / 2)
	local marker = ("."):rep(half) .. ":" .. ("."):rep(length - half - 1)
	local i = math.floor(v * length / 127)
	if i == length then i = length - 1 end
	return marker:sub(1, i) .. Block .. marker:sub(i + 2)
end

local function to_midi_channel(v)
	if v == Omni then return "Omni" end
	if v == Disabled then return "Off" end
	return tostring(v + 1)
end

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
}
local F = M.Format

-- { min, max, step, format }
local function range(min, max, step, format)
	return { min = min, max = max, step = step or 1, format = format }
end

M.GlobalParameters = {
	[P.CompressorEnable] = range(0, 1, 1, F.on_off),
	[P.ReverbEnable] = range(0, 1, 1, F.on_off),
	[P.ReverbSize] = range(0, 99), [P.ReverbHighDamp] = range(0, 99),
	[P.ReverbLowDamp] = range(0, 99), [P.ReverbLowPass] = range(0, 99),
	[P.ReverbDiffusion] = range(0, 99), [P.ReverbLevel] = range(0, 99),
	[P.PerformanceSelectChannel] = range(0, 17, 1, F.midi_channel),
	[P.PerformanceBank] = range(0, require("perf").Banks - 1),
}

M.TGParameters = {
	[TG.VoiceBank] = range(0, MaxVoiceBank),
	[TG.Program] = range(0, VoicesPerBank - 1),
	[TG.Volume] = range(0, 127, 8, F.volume),
	[TG.Pan] = range(0, 127, 8, F.pan),
	[TG.MasterTune] = range(-99, 99),
	[TG.Cutoff] = range(0, 99), [TG.Resonance] = range(0, 99),
	[TG.MIDIChannel] = range(0, 17, 1, F.midi_channel),
	[TG.ReverbSend] = range(0, 99),
	[TG.PitchBendRange] = range(0, 12), [TG.PitchBendStep] = range(0, 12),
	[TG.PortamentoMode] = range(0, 1, 1, F.porta_mode),
	[TG.PortamentoGlissando] = range(0, 1, 1, F.porta_gliss),
	[TG.PortamentoTime] = range(0, 99),
	[TG.MonoMode] = range(0, 1, 1, F.poly_mono),
}
-- Modulation: range, then pitch, amplitude and EG bias, per controller
for _, base in ipairs { TG.MWRange, TG.FCRange, TG.BCRange, TG.ATRange } do
	M.TGParameters[base] = range(0, 99)
	for i = 1, 3 do M.TGParameters[base + i] = range(0, 1, 1, F.on_off) end
end

M.VoiceParameters = {}
for i = V.PitchEGR1, V.PitchEGL1 + 3 do M.VoiceParameters[i] = range(0, 99) end
M.VoiceParameters[V.Algorithm] = range(0, 31, 1, F.algorithm)
M.VoiceParameters[V.Feedback] = range(0, 7)
M.VoiceParameters[V.OscKeySync] = range(0, 1, 1, F.on_off)
M.VoiceParameters[V.LFOSpeed] = range(0, 99)
M.VoiceParameters[V.LFODelay] = range(0, 99)
M.VoiceParameters[V.LFOPitchModDep] = range(0, 99)
M.VoiceParameters[V.LFOAmpModDep] = range(0, 99)
M.VoiceParameters[V.LFOSync] = range(0, 1, 1, F.on_off)
M.VoiceParameters[V.LFOWave] = range(0, 5, 1, F.lfo_wave)
M.VoiceParameters[V.LFOPitchModSens] = range(0, 7)
M.VoiceParameters[V.Transpose] = range(0, 48, 1, F.transpose)

M.OPParameters = {}
for i = OP.EGR1, OP.EGL1 + 3 do M.OPParameters[i] = range(0, 99) end
M.OPParameters[OP.BreakPoint] = range(0, 99, 1, F.breakpoint)
M.OPParameters[OP.LeftDepth] = range(0, 99)
M.OPParameters[OP.RightDepth] = range(0, 99)
M.OPParameters[OP.LeftCurve] = range(0, 3, 1, F.curve)
M.OPParameters[OP.RightCurve] = range(0, 3, 1, F.curve)
M.OPParameters[OP.RateScale] = range(0, 7)
M.OPParameters[OP.AmpModSens] = range(0, 3)
M.OPParameters[OP.KeyVelSens] = range(0, 7)
M.OPParameters[OP.OutputLevel] = range(0, 99)
M.OPParameters[OP.OscMode] = range(0, 1, 1, F.osc_mode)
M.OPParameters[OP.FreqCoarse] = range(0, 31)
M.OPParameters[OP.FreqFine] = range(0, 99)
M.OPParameters[OP.OscDetune] = range(0, 14, 1, F.detune)
M.OPParameters[OP.Enable] = range(0, 1, 1, F.on_off)

local function format_value(params, n, value)
	local p = params[n]
	return p and p.format and p.format(value) or tostring(value)
end

---------------------------------------------------------------------------
-- Natives that return strings

local buffer = ffi.new("char[256]")
local function str(fn, ...)
	local args = { ... }
	args[#args + 1] = buffer
	args[#args + 1] = 256
	fn(unpack(args))
	return ffi.string(buffer)
end

local function voice_name(tg) return str(N.md_voice_name, tg) end

local display = require("display").write

---------------------------------------------------------------------------
-- State, as in CUIMenu. Stacks are indexed from 0 and are not cleared when
-- popped: read only entries below s.depth.

local s = {
	tgs = 1,		-- active tone generators
	parent = nil, current = nil, item = 0, selection = 0, parameter = 0,
	depth = 0,
	stack_parent = {}, stack_menu = {}, stack_item = {},
	stack_selection = {}, stack_parameter = {},
	input_text = "1234567890ABCD", input_position = 0,
	delete_mode = false, confirm_delete = false,
	selected_perf = 0, selected_perf_bank = 0,
	seen_perf_bank = nil,	-- the loaded bank when last looked at
	splash = false,
	timer = nil,		-- { time, handler }
}
M.state = s

local function at(menu, i) return menu and menu[i + 1] end

local handle			-- M.event, forward
local flush			-- the redraws C++ asked for, forward

-- A change that asks for a redraw (CUserInterface::ParameterChanged) had
-- the C++ menus redraw at once, inside the change: so the redraw is done
-- right after it here, before the rest of the handler
local function tg_set(tg, p, v)
	S.md_tg_set(tg, p, v)
	flush()
end

local function global_set(p, v)
	S.md_global_set(p, v)
	flush()
end

local function start_timer(fn)
	s.timer = { time = N.md_clock_us() + M.MessageTime, fn = fn }
end

---------------------------------------------------------------------------
-- Menu definitions (filled in below, once the handlers exist)

local Root, Main, TGMenu, Effects, Reverb, EditVoice, Operator, Save
local PitchBend, Portamento, Performance, Modulation, ModulationParameters
M.menus = {}

-- The current TG for TG-level handlers: n levels up the stack
local function stack_tg(n) return s.stack_parameter[s.depth - n] end

local function step(value, p, event)
	if event == StepDown then
		value = value - p.step
		if value < p.min then value = p.min end
	else
		value = value + p.step
		if value > p.max then value = p.max end
	end
	return value
end

local function item_name() return at(s.parent, s.item).name end

local function tg_shortcut(event)
	local tg = s.stack_selection[0]
	tg = event == PressAndStepDown and tg - 1 or tg + 1
	if tg >= 0 and tg < s.tgs then
		s.stack_selection[0] = tg
		s.stack_item[1] = tg
		s.stack_parameter[1] = tg
		handle(Update)
	end
end

local function op_shortcut(event)
	local op = s.stack_selection[s.depth - 2]
	op = event == PressAndStepDown and op - 1 or op + 1
	if op >= 0 and op < 6 then
		s.stack_selection[s.depth - 2] = op
		s.stack_item[s.depth - 1] = op
		s.stack_parameter[s.depth - 1] = op
		handle(Update)
	end
end

local function is_shortcut(event)
	return event == PressAndStepDown or event == PressAndStepUp
end

---------------------------------------------------------------------------
-- Handlers: handler(event)

local H = {}
M.handlers = H

local function is_main_tg_unused(menu, i)
	local it = at(menu, i)
	return it.menu == TGMenu and it.param >= s.tgs and it.param < N.md_tg_max()
end

function H.menu(event)
	if event == Update then
		-- nothing
	elseif event == Select then		-- push the submenu
		local d = s.depth
		s.stack_parent[d] = s.parent
		s.stack_menu[d] = s.current
		s.stack_item[d] = s.item
		s.stack_selection[d] = s.selection
		s.stack_parameter[d] = s.parameter
		s.depth = d + 1
		s.parent = s.current
		local it = at(s.current, s.selection)
		s.parameter = it.param or 0
		s.current = it.menu
		s.item = s.selection
		s.selection = 0
	elseif event == StepDown then
		if s.selection == 0 then
			if s.current == Main then	-- wrap around
				while at(s.current, s.selection + 1) do
					s.selection = s.selection + 1
				end
			end
		else
			s.selection = s.selection - 1
		end
		while s.current == Main and s.selection > 0
		      and is_main_tg_unused(s.current, s.selection) do
			s.selection = s.selection - 1
		end
	elseif event == StepUp then
		s.selection = s.selection + 1
		if not at(s.current, s.selection) then
			if s.current == Main then
				s.selection = 0
			else
				s.selection = s.selection - 1
			end
		end
		while s.current == Main and at(s.current, s.selection + 1)
		      and is_main_tg_unused(s.current, s.selection) do
			s.selection = s.selection + 1
		end
	else
		return
	end

	if s.current then
		local main = s.current == Main
		display(item_name(), "", at(s.current, s.selection).name,
			s.selection > 0 or main,
			at(s.current, s.selection + 1) ~= nil or main)
	else
		handle(Update)		-- a parameter: show it
	end
end

function H.global(event)
	local param = s.parameter
	local p = M.GlobalParameters[param]
	local value = S.md_global_get(param)

	if event == Update or event == UpdateParameter then
		-- nothing
	elseif event == StepDown or event == StepUp then
		value = step(value, p, event)
		global_set(param, value)
	else
		return
	end

	local d = s.depth - 1
	local menu_name = at(s.stack_parent[d], s.stack_item[d]).name
	display(menu_name, item_name(),
		format_value(M.GlobalParameters, param, S.md_global_get(param)),
		value > p.min, value < p.max)
end

-- An item for scripts that edits a Lua value (see the menu.build hook):
--   menu.value_item { name = "Transpose", get = fn(), set = fn(v),
--                     min = -24, max = 24, step = 1, format = fn(v) }
function M.value_item(spec)
	local p = { min = spec.min or 0, max = spec.max or 127, step = spec.step or 1 }
	local format = spec.format or tostring
	return { name = spec.name, handler = function(event)
		local value = spec.get()
		if event == StepDown or event == StepUp then
			value = step(value, p, event)
			spec.set(value)
			value = spec.get()
		elseif event ~= Update and event ~= UpdateParameter then
			return
		end
		local d = s.depth - 1
		display(at(s.stack_parent[d], s.stack_item[d]).name, item_name(),
			format(value), value > p.min, value < p.max)
	end }
end

function H.voice_bank(event)
	local tg = stack_tg(1)
	local value = S.md_tg_get(tg, TG.VoiceBank)

	if event == Update or event == UpdateParameter then
		-- nothing
	elseif event == StepDown or event == StepUp then
		value = S.md_bank_next(value, event == StepUp and 1 or 0)
		tg_set(tg, TG.VoiceBank, value)
	elseif is_shortcut(event) then
		return tg_shortcut(event)
	else
		return
	end

	display("TG" .. (tg + 1), item_name(),
		(value + 1) .. "=" .. S.bank_name(value),
		value > 0, value < MaxVoiceBank)
end

local EmptyVoices = {
	["EMPTY     "] = true, ["          "] = true,
	["----------"] = true, ["~~~~~~~~~~"] = true,
}

local function pad3(n)
	return ("000" .. n):sub(-3)
end

-- Program up or down in a TG, changing the bank at the ends
local function step_program(tg, value, up)
	if not up then
		value = value - 1
		if value < 0 then
			value = VoicesPerBank - 1
			local bank = S.md_tg_get(tg, TG.VoiceBank)
			tg_set(tg, TG.VoiceBank, S.md_bank_next(bank, 0))
		end
	else
		value = value + 1
		if value > VoicesPerBank - 1 then
			value = 0
			local bank = S.md_tg_get(tg, TG.VoiceBank)
			tg_set(tg, TG.VoiceBank, S.md_bank_next(bank, 1))
		end
	end
	tg_set(tg, TG.Program, value)
	return value
end

-- Program up or down, skipping empty voices. One pass round the banks at
-- most: if all are empty, it stops where it started.
local function step_program_skip(tg, up)
	local bank0, value0 = S.md_tg_get(tg, TG.VoiceBank), S.md_tg_get(tg, TG.Program)
	local value, tries = value0, 0
	repeat
		value = step_program(tg, value, up)
		tries = tries + 1
	until not EmptyVoices[voice_name(tg)]
	      or (value == value0 and S.md_tg_get(tg, TG.VoiceBank) == bank0)
	      or tries > (MaxVoiceBank + 1) * VoicesPerBank
	return value
end

function H.program(event)
	local tg = stack_tg(1)

	if event ~= Update and event ~= UpdateParameter and event ~= StepDown
	   and event ~= StepUp then
		if is_shortcut(event) then return tg_shortcut(event) end
		return
	end

	local value = S.md_tg_get(tg, TG.Program)
	if event == StepDown or event == StepUp then
		value = step_program_skip(tg, event == StepUp)
	end

	if EmptyVoices[voice_name(tg)] then
		return			-- shown empty on an update: nothing written
	end

	local bank = S.md_tg_get(tg, TG.VoiceBank)
	local left = pad3(bank + 1) .. ":" .. pad3(value + 1)
	local label = "TG" .. (tg + 1)
	local pad = 0
	if columns > #left + #label then pad = columns - (#left + #label) end
	display(left .. string.rep(" ", pad) .. label, "", voice_name(tg),
		value > 0, value < VoicesPerBank)
end

local function tg_parameter(event, tg, param)
	local p = M.TGParameters[param]
	local value = S.md_tg_get(tg, param)

	if event == Update or event == UpdateParameter then
		-- nothing
	elseif event == StepDown or event == StepUp then
		value = step(value, p, event)
		tg_set(tg, param, value)
	elseif is_shortcut(event) then
		return tg_shortcut(event)
	else
		return
	end

	display("TG" .. (tg + 1), item_name(),
		format_value(M.TGParameters, param, S.md_tg_get(tg, param)),
		value > p.min, value < p.max)
end

function H.tg(event) return tg_parameter(event, stack_tg(1), s.parameter) end
function H.tg2(event) return tg_parameter(event, stack_tg(2), s.parameter) end

function H.modulation(event)
	return tg_parameter(event, stack_tg(3), s.parameter + s.stack_parameter[s.depth - 1])
end

function H.voice(event)
	local tg = stack_tg(2)
	local param = s.parameter
	local p = M.VoiceParameters[param]
	local value = N.md_voice_param_get(tg, NoOP, param)

	if event == Update or event == UpdateParameter then
		-- nothing
	elseif event == StepDown or event == StepUp then
		value = step(value, p, event)
		N.md_voice_param_set(tg, NoOP, param, value)
	elseif is_shortcut(event) then
		return tg_shortcut(event)
	else
		return
	end

	display("TG" .. (tg + 1), item_name(), format_value(M.VoiceParameters, param, value),
		value > p.min, value < p.max)
end

-- Single-precision arithmetic, as C++ computed the frequencies
local f32buf = ffi.new("float[1]")
local function f32(x) f32buf[0] = x; return f32buf[0] end
local FixedMultiplier = { [0] = 1, 10, 100, 1000 }

function H.op(event)
	local tg = stack_tg(3)
	local op = s.stack_parameter[s.depth - 1]
	local param = s.parameter
	local p = M.OPParameters[param]
	local value = N.md_voice_param_get(tg, op, param)

	if event == Update or event == UpdateParameter then
		-- nothing
	elseif event == StepDown or event == StepUp then
		value = step(value, p, event)
		N.md_voice_param_set(tg, op, param, value)
	elseif is_shortcut(event) then
		return op_shortcut(event)
	else
		return
	end

	local text
	local fixed = N.md_voice_param_get(tg, op, OP.OscMode) ~= 0
	if param == OP.FreqCoarse then
		if not fixed then
			text = value == 0 and "0.50" or value .. ".00"
		else
			text = tostring(FixedMultiplier[value % 4])
		end
	elseif param == OP.FreqFine then
		local coarse = N.md_voice_param_get(tg, op, OP.FreqCoarse)
		if not fixed then
			local f = f32(1 + f32(value / 100))
			f = f32(f * (coarse == 0 and 0.5 or coarse))
			text = string.format("%.2f", f)
		else
			local f = f32(f32(1.023293) ^ value)
			f = f32(f * FixedMultiplier[coarse % 4])
			text = string.format("%.3fHz", f)
		end
	else
		text = format_value(M.OPParameters, param, value)
	end

	display("OP" .. (op + 1), item_name(), text, value > p.min, value < p.max)
end

function H.save(event)
	if event ~= Update then return end

	local ok = perfs.save_as(s.parameter == 1)
	local d = s.depth - 1
	display(at(s.stack_parent[d], s.stack_item[d]).name, item_name(),
		ok and "Completed" or "Error", false, false)
	start_timer(function() handle(Back) end)
end

local function select_to_load()
	return M.config ~= nil and M.config.PerformanceSelectToLoad == true
end

-- The next valid performance (or bank) up or down, wrapping around; stops
-- where it started if there is none
local function next_valid(value, start, last, up, valid)
	repeat
		if not up then
			if value == 0 then value = last else value = value - 1 end
		else
			if value == last then value = 0 elseif value < last then value = value + 1 end
		end
	until valid(value) or value == start
	return value
end

local function perf_valid(id) return perfs.valid(id) end
local function bank_valid(bank) return perfs.bank_valid(bank) end

-- The performance bank the menus show follows the loaded one when that
-- changes (at the start, or by MIDI); else it is the one last chosen
local function perf_bank()
	local loaded = perfs.bank()
	if loaded ~= s.seen_perf_bank then
		s.seen_perf_bank = loaded
		s.selected_perf_bank = loaded
	end
	return s.selected_perf_bank
end

local function change_perf_bank(bank)
	s.selected_perf_bank = bank
	global_set(P.PerformanceBank, bank)
	perfs.first()
end

function H.performance(event)
	local to_load = select_to_load()
	local last = perfs.last()
	local value = s.selected_perf
	local start = value
	local last_bank = perfs.last_bank()
	local bank = perf_bank()
	local bank_start = bank

	if not perf_valid(value) then
		-- a bank change left the selection out of step
		value = perfs.current()
		s.selected_perf = value
	end

	if event == Update or event == UpdateParameter then
		s.delete_mode = false
		s.selected_perf = perfs.current()
	end

	if s.splash then return end

	if not s.delete_mode then
		if event == Update then
			-- nothing
		elseif event == StepDown or event == StepUp then
			value = next_valid(value, start, last, event == StepUp, perf_valid)
			s.selected_perf = value
			if not to_load and s.parameter == 0 then
				perfs.select(value)
			end
		elseif is_shortcut(event) then
			bank = next_valid(bank, bank_start, last_bank, event == PressAndStepUp,
					  bank_valid)
			change_perf_bank(bank)
		elseif event == Select then
			if s.parameter == 0 then
				if to_load then perfs.select(value) end
			elseif s.parameter == 1 then
				if perf_valid(s.selected_perf) then
					s.delete_mode = true
					s.confirm_delete = false
				end
			end
		else
			return
		end
	else
		if event == Update then
			-- nothing
		elseif event == StepDown then
			s.confirm_delete = false
		elseif event == StepUp then
			s.confirm_delete = true
		elseif event == Select then
			s.delete_mode = false
			if s.confirm_delete then
				s.selected_perf = 0
				s.confirm_delete = false
				local ok = perfs.delete(value)
				display("", "Delete", ok and "Completed" or "Error", false, false)
				s.splash = true
				start_timer(function()
					s.splash = false
					handle(Update)
				end)
				return
			end
		else
			return
		end
	end

	if not s.delete_mode then
		local label = pad3(perfs.bank() + 1) .. ":" .. pad3(value + 1)
		if to_load and value == perfs.current() then
			label = label .. " [L]"
		end
		display(item_name(), label, perfs.name(value), true, true)
	else
		display("", "Delete?", s.confirm_delete and "Yes" or "No", false, false)
	end
end

function H.perf_bank(event)
	local to_load = select_to_load()
	local last = perfs.last_bank()
	local value = perf_bank()
	local start = value

	if event == Update then
		-- nothing
	elseif event == StepDown or event == StepUp then
		value = next_valid(value, start, last, event == StepUp, bank_valid)
		s.selected_perf_bank = value
		if not to_load then
			change_perf_bank(value)
		end
	elseif event == Select then
		if to_load then
			global_set(P.PerformanceBank, value)
			perfs.first()
		end
	else
		return
	end

	local label = pad3(value + 1)
	if to_load and value == S.md_global_get(P.PerformanceBank) then
		label = label .. " [L]"
	end
	display(item_name(), label, perfs.bank_name(value), true, true)
end

-- Text entry: performance name (parameter 1) or voice name (3)
local PerfNameInvalid = { [92] = true, [47] = true, [58] = true, [42] = true,
			  [63] = true, [34] = true, [60] = true, [62] = true, [124] = true }
local VoiceNameInvalid = { [127] = true }

function H.text(event)
	local tg = 0
	local invalid, max_chars, title_left, title_right, ok_left, ok_right
	if s.parameter == 1 then		-- a new performance
		invalid, max_chars = PerfNameInvalid, 14
		title_left, title_right = "Performance Name", ""
		ok_left, ok_right = "New Performance", ""
	elseif s.parameter == 3 then		-- the voice name
		tg = stack_tg(2)
		invalid, max_chars = VoiceNameInvalid, 10
		title_left, title_right = "Name", "TG" .. (tg + 1)
		ok_left, ok_right = "", ""
	else
		return
	end

	local position = s.input_position
	local char = s.input_text:byte(position + 1) or 0

	if event == Update then
		local text
		if s.parameter == 1 then
			text = perfs.new_name() .. string.rep(" ", 14)
			s.input_text = text:sub(1, 14)
		else
			text = voice_name(tg) .. string.rep(" ", 10)
			s.input_text = text:sub(1, 10)
		end
		s.input_position = 0
		position = 0
		char = s.input_text:byte(1) or 0
	elseif event == StepDown or event == StepUp then
		-- printable characters only: one outside them (a voice name
		-- may have any byte) goes to the nearest end first
		if char < 32 then
			char = 32
		elseif char > 126 then
			char = 126
		elseif event == StepDown then
			if char > 32 then
				repeat char = char - 1 until not invalid[char] or char == 32
			end
		elseif char < 126 then
			repeat char = char + 1 until not invalid[char] or char == 126
		end
	elseif event == Select then
		if s.parameter == 1 then
			local ok = perfs.save_new(s.input_text)
			display(ok_right, ok_left, ok and "Completed" or "Error", false, false)
			start_timer(function() handle(Back) end)
			return
		end
		-- the voice name: shown again
	elseif event == PressAndStepDown then
		if position > 0 then position = position - 1 end
		s.input_position = position
		char = s.input_text:byte(position + 1) or 0
	elseif event == PressAndStepUp then
		if position < max_chars - 1 then position = position + 1 end
		s.input_position = position
		char = s.input_text:byte(position + 1) or 0
	else
		return
	end

	local text = s.input_text
	text = text:sub(1, position) .. string.char(char) .. text:sub(position + 2)
	s.input_text = text

	-- the voice name is written when a character changes, not when viewed
	if s.parameter == 3 and (event == StepDown or event == StepUp) then
		N.md_voice_name_set(tg, text)
	end

	-- cursor on and moved to the character: ESC [?25h ESC [2;<column>H
	local cursor = "\27[?25h\27[2;" .. (position + 2) .. "H"
	display(title_right, title_left, text .. " " .. cursor, false, false)
end

function H.master_volume(event)
	local step_size = 8
	local value = N.md_master_volume_get()
	if event == Update or event == UpdateParameter then
		-- nothing
	elseif event == StepDown then
		N.md_master_volume_change(-step_size)
		value = N.md_master_volume_get()
	elseif event == StepUp then
		N.md_master_volume_change(step_size)
		value = N.md_master_volume_get()
	else
		return
	end

	local length = columns > 2 and columns - 2 or 0
	local filled = math.floor((value * length + 63) / 127)
	local t = {}
	for i = 0, length - 1 do t[#t + 1] = i < filled and Block or "." end
	display("Master Volume", "", table.concat(t), true, true)
end

---------------------------------------------------------------------------
-- Program, bank and TG up/down (buttons)

-- The TG whose menus are open (at any depth), else TG1
local function current_tg()
	if s.depth >= 1 and s.stack_menu[0] == Main then
		local it = at(Main, s.stack_selection[0])
		if it and it.menu == TGMenu then return it.param end
	end
	return 0
end

local function perf_select_channel_on()
	return S.md_global_get(P.PerformanceSelectChannel) ~= Disabled
end

local function pgm_up_down(event)
	if perf_select_channel_on() then
		local value = perfs.current()
		value = next_valid(value, value, perfs.last(), event == PgmUp, perf_valid)
		s.selected_perf = value
		perfs.select(value)
	else
		local tg = current_tg()
		if tg < s.tgs then
			step_program_skip(tg, event == PgmUp)
		end
	end
end

local function bank_up_down(event)
	if perf_select_channel_on() then
		local bank = perf_bank()
		bank = next_valid(bank, bank, perfs.last_bank(), event == BankUp, bank_valid)
		change_perf_bank(bank)
	else
		local tg = current_tg()
		if tg < s.tgs then
			local bank = S.md_tg_get(tg, TG.VoiceBank)
			tg_set(tg, TG.VoiceBank, S.md_bank_next(bank, event == BankUp and 1 or 0))
		end
	end
end

local function tg_up_down(event)
	if s.tgs <= 1 then return end

	local tg = current_tg()
	if event == TGDown then
		if tg > 0 then tg = tg - 1 end
	else
		if tg < s.tgs - 1 then tg = tg + 1 end
	end

	s.parent, s.current = Main, TGMenu
	s.item, s.selection, s.parameter, s.depth = tg, 0, tg, 1
	s.stack_parent[0], s.stack_menu[0] = Root, Main
	s.stack_item[0], s.stack_selection[0], s.stack_parameter[0] = 0, tg, 0
	handle(Update)
end

local function home()
	if s.tgs == 1 then
		-- Home is the TG1 menu if there is only one TG
		s.parent, s.current = Main, TGMenu
		s.item, s.selection, s.parameter, s.depth = 0, 0, 0, 1
		s.stack_parent[0], s.stack_menu[0] = Root, Main
		s.stack_item[0], s.stack_selection[0], s.stack_parameter[0] = 0, 0, 0
	else
		s.parent, s.current = Root, Main
		s.item, s.selection, s.parameter, s.depth = 0, 0, 0, 0
	end
end

---------------------------------------------------------------------------
-- The menus

local function build()
	local multi = N.md_tg_max() > 1

	Root = { { name = "MiniDexed", handler = H.menu } }

	TGMenu = {}
	Main = {}
	-- Items before the TGs would change TG shortcuts (stack_selection[0])
	for tg = 0, N.md_tg_max() - 1 do
		Main[#Main + 1] = { name = "TG" .. (tg + 1), handler = H.menu, menu = TGMenu, param = tg }
	end
	Root[1].menu = Main

	PitchBend = {
		{ name = "Bend Range", handler = H.tg2, param = TG.PitchBendRange },
		{ name = "Bend Step", handler = H.tg2, param = TG.PitchBendStep },
	}
	Portamento = {
		{ name = "Mode", handler = H.tg2, param = TG.PortamentoMode },
		{ name = "Glissando", handler = H.tg2, param = TG.PortamentoGlissando },
		{ name = "Time", handler = H.tg2, param = TG.PortamentoTime },
	}
	ModulationParameters = {
		{ name = "Range", handler = H.modulation, param = 0 },
		{ name = "Pitch", handler = H.modulation, param = 1 },
		{ name = "Amplitude", handler = H.modulation, param = 2 },
		{ name = "EG Bias", handler = H.modulation, param = 3 },
	}
	Modulation = {
		{ name = "Mod. Wheel", handler = H.menu, menu = ModulationParameters, param = TG.MWRange },
		{ name = "Foot Control", handler = H.menu, menu = ModulationParameters, param = TG.FCRange },
		{ name = "Breath Control", handler = H.menu, menu = ModulationParameters, param = TG.BCRange },
		{ name = "Aftertouch", handler = H.menu, menu = ModulationParameters, param = TG.ATRange },
	}

	local op_items = {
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
	}
	Operator = {}
	for _, it in ipairs(op_items) do
		Operator[#Operator + 1] = { name = it[1], handler = H.op, param = it[2] }
	end

	-- Items before the OPs would change OP shortcuts
	EditVoice = {}
	for op = 0, 5 do
		EditVoice[#EditVoice + 1] = { name = "OP" .. (op + 1), handler = H.menu, menu = Operator, param = op }
	end
	local voice_items = {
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
	}
	for _, it in ipairs(voice_items) do
		EditVoice[#EditVoice + 1] = { name = it[1], handler = H.voice, param = it[2] }
	end
	EditVoice[#EditVoice + 1] = { name = "Name", handler = H.text, param = 3 }

	local tg_items = {
		{ name = "Voice", handler = H.program, param = 0 },
		{ name = "Bank", handler = H.voice_bank, param = 0 },
		{ name = "Volume", handler = H.tg, param = TG.Volume },
	}
	if multi then
		tg_items[#tg_items + 1] = { name = "Pan", handler = H.tg, param = TG.Pan }
		tg_items[#tg_items + 1] = { name = "Reverb-Send", handler = H.tg, param = TG.ReverbSend }
	end
	for _, it in ipairs {
		{ name = "Detune", handler = H.tg, param = TG.MasterTune },
		{ name = "Cutoff", handler = H.tg, param = TG.Cutoff },
		{ name = "Resonance", handler = H.tg, param = TG.Resonance },
		{ name = "Pitch Bend", handler = H.menu, menu = PitchBend, param = 0 },
		{ name = "Portamento", handler = H.menu, menu = Portamento, param = 0 },
		{ name = "Poly/Mono", handler = H.tg, param = TG.MonoMode },
		{ name = "Modulation", handler = H.menu, menu = Modulation, param = 0 },
		{ name = "Channel", handler = H.tg, param = TG.MIDIChannel },
		{ name = "Edit Voice", handler = H.menu, menu = EditVoice, param = 0 },
	} do
		tg_items[#tg_items + 1] = it
	end
	for i, it in ipairs(tg_items) do TGMenu[i] = it end

	Reverb = {
		{ name = "Enable", handler = H.global, param = P.ReverbEnable },
		{ name = "Size", handler = H.global, param = P.ReverbSize },
		{ name = "High damp", handler = H.global, param = P.ReverbHighDamp },
		{ name = "Low damp", handler = H.global, param = P.ReverbLowDamp },
		{ name = "Low pass", handler = H.global, param = P.ReverbLowPass },
		{ name = "Diffusion", handler = H.global, param = P.ReverbDiffusion },
		{ name = "Level", handler = H.global, param = P.ReverbLevel },
	}
	Effects = { { name = "Compress", handler = H.global, param = P.CompressorEnable } }
	if multi then
		Effects[2] = { name = "Reverb", handler = H.menu, menu = Reverb, param = 0 }
	end

	Save = {
		{ name = "Overwrite", handler = H.save, param = 0 },
		{ name = "New", handler = H.text, param = 1 },
		{ name = "Save as default", handler = H.save, param = 1 },
	}
	Performance = {
		{ name = "Load", handler = H.performance, param = 0 },
		{ name = "Save", handler = H.menu, menu = Save, param = 0 },
		{ name = "Delete", handler = H.performance, param = 1 },
		{ name = "Bank", handler = H.perf_bank, param = 0 },
		{ name = "PCCH", handler = H.global, param = P.PerformanceSelectChannel },
	}

	for _, it in ipairs {
		{ name = "Effects", handler = H.menu, menu = Effects, param = 0 },
		{ name = "Master Volume", handler = H.master_volume, param = 0 },
		{ name = "Performance", handler = H.menu, menu = Performance, param = 0 },
	} do
		Main[#Main + 1] = it
	end

	local m = M.menus
	m.root, m.main, m.tg, m.effects, m.reverb = Root, Main, TGMenu, Effects, Reverb
	m.edit_voice, m.operator, m.save = EditVoice, Operator, Save
	m.pitch_bend, m.portamento, m.performance = PitchBend, Portamento, Performance
	m.modulation, m.modulation_parameters = Modulation, ModulationParameters

	-- Scripts add or change items here: hooks.on("menu.build", fn(menus))
	hooks.run("menu.build", m)
end

---------------------------------------------------------------------------

-- Handles a menu event (CUIMenu::EventHandler)
function handle(event)
	if event >= Select and trace.enabled("menu") then
		trace.write("menu", "event %u", event)
	end

	if event == Back then
		if s.depth > 0 then
			local d = s.depth - 1
			s.depth = d
			s.parent = s.stack_parent[d]
			s.current = s.stack_menu[d]
			s.item = s.stack_item[d]
			s.selection = s.stack_selection[d]
			s.parameter = s.stack_parameter[d]
			handle(Update)
		end
	elseif event == Home then
		home()
		handle(Update)
	elseif event == PgmUp or event == PgmDown then
		pgm_up_down(event)
	elseif event == BankUp or event == BankDown then
		bank_up_down(event)
	elseif event == TGUp or event == TGDown then
		tg_up_down(event)
	else
		at(s.parent, s.item).handler(event)
	end
end

function flush()
	local pending = N.md_menu_pending()
	if pending ~= 0 then
		if bit.band(pending, PendingParameter) ~= 0 then handle(UpdateParameter) end
		if bit.band(pending, PendingUpdate) ~= 0 then handle(Update) end
	end
end

-- Handles a menu event, then any redraws still asked for (tg_set and
-- global_set do theirs at once).
function M.event(event)
	handle(event)
	flush()
end

-- Sets up the menus at the start (CUIMenu's constructor)
function M.reset(cfg)
	M.config = cfg
	columns = cfg and cfg.LCDColumns or 16
	s.tgs = N.md_tg_count()
	build()
	s.parent, s.current = Root, Main
	s.item, s.selection, s.parameter, s.depth = 0, 0, 0, 0
	s.timer = nil
	if s.tgs == 1 then
		home()
	end
end

-- Called from the main loop: the timers and redraws C++ asked for
function M.tick()

	local t = s.timer
	if t and N.md_clock_us() >= t.time then
		s.timer = nil
		t.fn()
	end

	flush()
end

function M.start(cfg)
	M.config = cfg
	M.reset(cfg)
	require("ui").set_menus(M, RouteMenu)
	handle(Update)
	-- A script added or removed a menu.build hook: build the menus again
	-- (back at the main menu)
	hooks.watch("menu.build", function()
		M.reset(M.config)
		handle(Update)
	end)
end

return M
