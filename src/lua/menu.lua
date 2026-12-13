-- menu.lua: the menus. The UI input (ui.lua) sends its menu events here,
-- and the display is written with display.write (lua/display.lua). The
-- state is read and changed through synth.lua.
--
-- The menus are data (menus.lua): each menu is a list of items
--   { name, handler, menu = submenu, param = n or name }
-- and each editable parameter has a { min, max, step, format } entry
-- (M.GlobalParameters, M.TGParameters, M.VoiceParameters, M.OPParameters:
-- menus.lua's). This is the engine: the handlers, navigation, display.
-- Scripts add items with the menu.build hook (hooks.lua): a handler gets
-- the menu events (M.Events) and writes the display; M.value_item makes
-- an item that edits a value.
--
-- Redraws that synth.lua notes (a parameter changed, a performance
-- loaded) are done in M.tick().

local ffi = require "ffi"
local native = require "native"
local trace = require "trace"
local perfs = require "performance"
local hooks = require "hooks"
local learn = require "learn"

local N = native
local S = require "synth"
local M = {}

local PendingUpdate, PendingParameter = S.Redraw, S.RedrawParameter

-- The menu events, by name (the actions of the same names, actions.lua,
-- send them): update and update_parameter redraw
local Update, UpdateParameter = "update", "update_parameter"
local Select, Back, Home = "select", "back", "home"
local StepDown, StepUp, PressAndStepDown, PressAndStepUp = "down", "up", "press_down", "press_up"
local PgmUp, PgmDown, BankUp, BankDown = "program_up", "program_down", "bank_up", "bank_down"
local TGUp, TGDown = "tg_up", "tg_down"
M.Events = {}
for _, e in ipairs { Update, UpdateParameter, Select, Back, Home, StepDown, StepUp,
		     PressAndStepDown, PressAndStepUp, PgmUp, PgmDown, BankUp, BankDown,
		     TGUp, TGDown } do
	M.Events[e] = e
end

local channels = require "channels"
local Omni, Disabled = channels.Omni, channels.Disabled
local NoOP = 6				-- the voice, not an operator (md_voice_param_*)
M.MessageTime = 1500000			-- us a "Completed" message stays

-- The global parameters (md_global_get/set)
local P = S.G

-- The menus' data (menus.lua: a card's SD:/lua/menus.lua replaces it)
local D = require "menus"
local V, OP, F = D.V, D.OP, D.Format
local MaxVoiceBank, VoicesPerBank = D.MaxVoiceBank, D.VoicesPerBank
M.Format = D.Format
M.GlobalParameters, M.TGParameters = D.GlobalParameters, D.TGParameters
M.VoiceParameters, M.OPParameters = D.VoiceParameters, D.OPParameters
local columns = 16			-- display.columns (M.reset)


local function format_value(params, n, value)
	local p = params[n]
	return p and p.format and p.format(value) or tostring(value)
end

local function voice_name(tg) return S.md_voice_name(tg) end

local display = require("display").write

---------------------------------------------------------------------------
-- State. Stacks are indexed from 0 and are not cleared when popped: read
-- only entries below s.depth.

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
	store_bank = nil,	-- Store: the bank and slot chosen (nil: the TG's)
	store_slot = 0,
	confirm = false,	-- Randomize: Select again to do it
	unison = {},		-- [tg] = { voices, detune, spread }
}
M.state = s

local function at(menu, i) return menu and menu[i + 1] end

local handle			-- M.event, forward
local flush			-- the redraws C++ asked for, forward

-- A change that asks for a redraw (synth.lua notes it) is redrawn at once,
-- before the rest of the handler
local function tg_set(tg, name, v)
	S.set(tg, name, v)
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
local NoteLimits, Unison, AllTGs, MIDIMenu, Response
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

-- The index (0-based) in menu of the item that opens submenu with param
local function index_of(menu, submenu, param)
	for i, it in ipairs(menu or {}) do
		if it.menu == submenu and it.param == param then return i - 1 end
	end
end

-- Press and turn: the same item of the next or previous TG (the TG
-- menus are wherever menus.lua puts them in the main menu)
local function tg_shortcut(event)
	local tg = s.stack_parameter[1] + (event == PressAndStepDown and -1 or 1)
	local i = tg >= 0 and tg < s.tgs and index_of(Main, TGMenu, tg)
	if i then
		s.stack_selection[0] = i
		s.stack_item[1] = i
		s.stack_parameter[1] = tg
		handle(Update)
	end
end

-- Press and turn: the same item of the next or previous OP
local function op_shortcut(event)
	local d = s.depth - 1
	local op = s.stack_parameter[d] + (event == PressAndStepDown and -1 or 1)
	local i = op >= 0 and index_of(s.stack_parent[d], Operator, op)
	if i then
		s.stack_selection[d - 1] = i
		s.stack_item[d] = i
		s.stack_parameter[d] = op
		handle(Update)
	end
end

local function is_shortcut(event)
	return event == PressAndStepDown or event == PressAndStepUp
end

-- The name of the menu the current one is in
local function parent_name()
	local d = s.depth - 1
	return at(s.stack_parent[d], s.stack_item[d]).name
end

-- What every item that edits a value does with an event: steps the value
-- (p: { min, max, step }) on down and up and writes it with set(value),
-- and passes the shortcut events to shortcut(event). Returns the value to
-- show, or nil if there is nothing more to do.
local function edit(event, p, value, set, shortcut)
	if event == StepDown or event == StepUp then
		value = step(value, p, event)
		set(value)
		return value
	elseif event == Update or event == UpdateParameter then
		return value
	elseif shortcut and is_shortcut(event) then
		shortcut(event)
	end
	return nil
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
		local it = at(s.current, s.selection)
		-- an item may show more on line 1 while it is chosen (detail())
		display(item_name(), it.detail and it.detail() or "", it.name,
			s.selection > 0 or main,
			at(s.current, s.selection + 1) ~= nil or main)
	else
		handle(Update)		-- a parameter: show it
	end
end

function H.global(event)
	local param = s.parameter
	local p = M.GlobalParameters[param]
	learn.target { kind = "global", param = param, name = item_name() }
	local value = edit(event, p, S.md_global_get(param),
		function(v) global_set(param, v) end)
	if not value then return end
	display(parent_name(), item_name(),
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
		if not edit(event, p, spec.get(), spec.set) then return end
		local value = spec.get()
		display(parent_name(), item_name(), format(value), value > p.min, value < p.max)
	end }
end

-- A submenu for scripts: menu.submenu_item("Arpeggio", { item, ... })
function M.submenu_item(name, items)
	return { name = name, handler = H.menu, menu = items, param = 0 }
end

function H.voice_bank(event)
	local tg = stack_tg(1)
	local value = S.get(tg, "bank")

	if event == Update or event == UpdateParameter then
		-- nothing
	elseif event == StepDown or event == StepUp then
		value = S.md_bank_next(value, event == StepUp and 1 or 0)
		tg_set(tg, "bank", value)
		require("midi").send_program(tg)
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
			local bank = S.get(tg, "bank")
			tg_set(tg, "bank", S.md_bank_next(bank, 0))
		end
	else
		value = value + 1
		if value > VoicesPerBank - 1 then
			value = 0
			local bank = S.get(tg, "bank")
			tg_set(tg, "bank", S.md_bank_next(bank, 1))
		end
	end
	tg_set(tg, "program", value)
	return value
end

-- Program up or down, skipping empty voices. One pass round the banks at
-- most: if all are empty, it stops where it started.
local function step_program_skip(tg, up)
	local bank0, value0 = S.get(tg, "bank"), S.get(tg, "program")
	local value, tries = value0, 0
	repeat
		value = step_program(tg, value, up)
		tries = tries + 1
	until not EmptyVoices[voice_name(tg)]
	      or (value == value0 and S.get(tg, "bank") == bank0)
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

	local value = S.get(tg, "program")
	if event == StepDown or event == StepUp then
		value = step_program_skip(tg, event == StepUp)
		require("midi").send_program(tg)
	end

	if EmptyVoices[voice_name(tg)] then
		return			-- shown empty on an update: nothing written
	end

	local bank = S.get(tg, "bank")
	local left = pad3(bank + 1) .. ":" .. pad3(value + 1)
	local label = "TG" .. (tg + 1)
	local pad = 0
	if columns > #left + #label then pad = columns - (#left + #label) end
	display(left .. string.rep(" ", pad) .. label, "", voice_name(tg),
		value > 0, value < VoicesPerBank)
end

local function tg_parameter(event, tg, param)
	local p = M.TGParameters[param]
	learn.target { kind = "tg", tg = tg, param = param, name = "TG" .. (tg + 1) .. " " .. item_name() }
	local value = edit(event, p, S.get(tg, param),
		function(v) tg_set(tg, param, v) end, tg_shortcut)
	if not value then return end
	display("TG" .. (tg + 1), item_name(),
		format_value(M.TGParameters, param, S.get(tg, param)),
		value > p.min, value < p.max)
end

function H.tg(event) return tg_parameter(event, stack_tg(1), s.parameter) end

---------------------------------------------------------------------------
-- The effects (fx.lua): an item per parameter, made from C++'s tables

-- Labels that would not fit a menu line (14 characters on a 16-column
-- display): [parameter name] = label
M.FXLabels = {
	input_diffusion_1 = "In diffusion 1", input_diffusion_2 = "In diffusion 2",
	modulation_rate = "Mod rate", modulation = "Mod depth",
}

-- "high_damp" as a menu shows it: "High damp"; "eq" and "q" in capitals
local function fx_label(name)
	if M.FXLabels[name] then return M.FXLabels[name] end
	name = name:gsub("_", " "):gsub("^eq$", "EQ"):gsub(" q$", " Q")
	return name:sub(1, 1):upper() .. name:sub(2)
end
M.fx_label = fx_label

-- A value as the display shows it: a choice's name, else the number (as
-- many places as the step has; log steps: 3 figures) and the unit
function M.fx_text(param, v)
	if param.switch then return v >= 0.5 and "On" or "Off" end
	if param.choices then return fx_label(param.choices[v + 1] or tostring(v)) end
	local text
	if param.log then
		local a = math.abs(v)
		text = a >= 100 and ("%d"):format(math.floor(v + 0.5))
			or a >= 10 and ("%.1f"):format(v) or ("%.2f"):format(v)
	else
		local places = 0
		local st = param.step
		while places < 4 and math.abs(st - math.floor(st + 0.5)) > 1e-6 do
			st = st * 10
			places = places + 1
		end
		text = ("%." .. places .. "f"):format(v)
	end
	if text:match("%.") then text = text:gsub("0+$", ""):gsub("%.$", "") end
	return param.unit ~= "" and text .. " " .. param.unit or text
end

-- The next value up or down: on the step's grid (a value between steps
-- goes to the next one), or (log) times or over the step's ratio, to 3
-- figures
function M.fx_step(param, v, up)
	local n
	if param.log then
		n = up and v * param.step or v / param.step
		local r = tonumber(("%.3g"):format(n))
		if (up and r > v) or (not up and r < v) then n = r end
	else
		local q = v / param.step
		n = (up and math.floor(q + 1e-6) + 1 or math.ceil(q - 1e-6) - 1) * param.step
	end
	return math.max(param.min, math.min(param.max, n))
end

local function fx_item(effect, param)
	local fx = require "fx"
	local e, pn = effect.name, param.name
	return { name = fx_label(pn), handler = function(event)
		learn.target { kind = "fx", effect = e, param = pn,
			       name = fx_label(e) .. " " .. fx_label(pn) }
		local v = fx.get(e, pn)
		if event == StepDown or event == StepUp then
			fx.set(e, pn, M.fx_step(param, v, event == StepUp))
			flush()
		elseif event ~= Update and event ~= UpdateParameter then
			return
		end
		v = fx.get(e, pn)
		display(parent_name(), item_name(), M.fx_text(param, v), v > param.min, v < param.max)
	end }
end

-- An effect's menu: its parameters, then the effects whose settings are
-- in its section (reverb: Dattorro's)
local function fx_menu(effect)
	local fx = require "fx"
	local menu = {}
	for _, param in ipairs(effect.params) do menu[#menu + 1] = fx_item(effect, param) end
	for _, other in ipairs(fx.effects) do
		if other.section:match("^(.*)%.[%w_]+$") == effect.section then
			menu[#menu + 1] = { name = fx_label(other.name), handler = H.menu,
					    menu = fx_menu(other), param = 0 }
		end
	end
	return menu
end
function H.tg2(event) return tg_parameter(event, stack_tg(2), s.parameter) end

function H.modulation(event)	-- the controller ("mod_wheel") and the parameter ("range")
	return tg_parameter(event, stack_tg(3), s.stack_parameter[s.depth - 1] .. "." .. s.parameter)
end

function H.voice(event)
	local tg = stack_tg(2)
	local param = s.parameter
	local p = M.VoiceParameters[param]
	learn.target { kind = "voice", tg = tg, op = NoOP, param = param,
		       name = "TG" .. (tg + 1) .. " " .. item_name() }
	local value = edit(event, p, S.md_voice_param_get(tg, NoOP, param),
		function(v) S.md_voice_param_set(tg, NoOP, param, v) end, tg_shortcut)
	if not value then return end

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
	learn.target { kind = "voice", tg = tg, op = op, param = param,
		       name = ("TG%d OP%d %s"):format(tg + 1, op + 1, item_name()) }
	local value = edit(event, p, S.md_voice_param_get(tg, op, param),
		function(v) S.md_voice_param_set(tg, op, param, v) end, op_shortcut)
	if not value then return end

	local text
	local fixed = S.md_voice_param_get(tg, op, OP.OscMode) ~= 0
	if param == OP.FreqCoarse then
		if not fixed then
			text = value == 0 and "0.50" or value .. ".00"
		else
			text = tostring(FixedMultiplier[value % 4])
		end
	elseif param == OP.FreqFine then
		local coarse = S.md_voice_param_get(tg, op, OP.FreqCoarse)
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

-- Overwrite ("overwrite") or save as the default ("default"): at once, showing the
-- performance's name (the Save menu shows it on Overwrite too)
function H.save(event)
	if event ~= Update then return end

	local default = s.parameter == "default"
	local name = default and perfs.name(0) or perfs.name(perfs.current())
	local ok = perfs.save_as(default)
	display(item_name(), ok and "Saved" or "Error", name, false, false)
	start_timer(function() handle(Back) end)
end

local function select_to_load()
	return M.config ~= nil and M.config.performance.select_to_load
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

-- The performance menu (H.performance) in three parts: browsing (and
-- loading, or asking to delete), confirming a delete, and drawing the
-- performance value. The first two return false when the event is not
-- theirs or the screen is already drawn; browsing returns the value too.
local function perf_browse(event, value)
	local to_load = select_to_load()
	if event == Update then
		-- nothing
	elseif event == StepDown or event == StepUp then
		value = next_valid(value, value, perfs.last(), event == StepUp, perf_valid)
		s.selected_perf = value
		if not to_load and s.parameter == "load" then
			perfs.select(value)
		end
	elseif is_shortcut(event) then
		local bank = perf_bank()
		change_perf_bank(next_valid(bank, bank, perfs.last_bank(),
					    event == PressAndStepUp, bank_valid))
	elseif event == Select then
		if s.parameter == "load" then
			if to_load then perfs.select(value) end
		elseif s.parameter == "delete" and perf_valid(value) then
			s.delete_mode = true
			s.confirm_delete = false
		end
	else
		return false
	end
	return true, value
end

local function perf_confirm_delete(event, value)
	if event == Update then
		-- nothing
	elseif event == StepDown or event == StepUp then
		s.confirm_delete = event == StepUp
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
			return false
		end
	else
		return false
	end
	return true
end

local function perf_show(value)
	if s.delete_mode then
		display("", "Delete?", s.confirm_delete and "Yes" or "No", false, false)
		return
	end
	local label = pad3(perfs.bank() + 1) .. ":" .. pad3(value + 1)
	if select_to_load() and value == perfs.current() then
		label = label .. " [L]"
	end
	display(item_name(), label, perfs.name(value), true, true)
end

function H.performance(event)
	if not perf_valid(s.selected_perf) then
		-- a bank change left the selection out of step
		s.selected_perf = perfs.current()
	end
	-- the selection as it was: a redraw shows it, then starts again from
	-- the performance loaded
	local value = s.selected_perf
	if event == Update or event == UpdateParameter then
		s.delete_mode = false
		s.selected_perf = perfs.current()
	end
	if s.splash then return end

	local handled
	if s.delete_mode then
		handled = perf_confirm_delete(event, value)
	else
		handled, value = perf_browse(event, value)
	end
	if handled then perf_show(value) end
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

-- Text entry: a new performance's name or the voice name
local PerfNameInvalid = { [92] = true, [47] = true, [58] = true, [42] = true,
			  [63] = true, [34] = true, [60] = true, [62] = true, [124] = true }
local VoiceNameInvalid = { [127] = true }

-- The two texts: for each, the characters it may not have, its length,
-- its title (left, right), and the text to start from
local TextKinds = {
	performance_name = {	-- a new performance's name
		invalid = PerfNameInvalid, size = 14,
		title = function() return "Performance Name", "" end,
		initial = function() return perfs.new_name() end,
	},
	voice_name = {		-- the voice name of the TG two menus up
		invalid = VoiceNameInvalid, size = require("voices").NameSize,
		title = function(tg) return "Name", "TG" .. (tg + 1) end,
		initial = function(tg) return voice_name(tg) end,
	},
}

-- The next printable character up or down that the text may have; one
-- outside them (a voice name may have any byte) goes to the nearest end
local function step_char(char, up, invalid)
	if char < 32 then return 32 end
	if char > 126 then return 126 end
	if not up then
		if char > 32 then
			repeat char = char - 1 until not invalid[char] or char == 32
		end
	elseif char < 126 then
		repeat char = char + 1 until not invalid[char] or char == 126
	end
	return char
end

function H.text(event)
	local kind = TextKinds[s.parameter]
	if not kind then return end
	local tg = s.parameter == "voice_name" and stack_tg(2) or 0

	local position = s.input_position
	local function char_at(i) return s.input_text:byte(i + 1) or 0 end
	local char = char_at(position)

	if event == Update then
		s.input_text = (kind.initial(tg) .. (" "):rep(kind.size)):sub(1, kind.size)
		s.input_position, position = 0, 0
		char = char_at(0)
	elseif event == StepDown or event == StepUp then
		char = step_char(char, event == StepUp, kind.invalid)
	elseif event == Select then
		if s.parameter == "performance_name" then
			local ok = perfs.save_new(s.input_text)
			display("", "New Performance", ok and "Completed" or "Error", false, false)
			start_timer(function() handle(Back) end)
			return
		end
		-- the voice name: shown again
	elseif event == PressAndStepDown or event == PressAndStepUp then
		if event == PressAndStepDown then
			position = math.max(position - 1, 0)
		else
			position = math.min(position + 1, kind.size - 1)
		end
		s.input_position = position
		char = char_at(position)
	else
		return
	end

	local text = s.input_text
	text = text:sub(1, position) .. string.char(char) .. text:sub(position + 2)
	s.input_text = text

	-- the voice name is written when a character changes, not when viewed
	if s.parameter == "voice_name" and (event == StepDown or event == StepUp) then
		S.md_voice_name_set(tg, text)
	end

	-- cursor on and moved to the character: ESC [?25h ESC [2;<column>H
	local cursor = "\27[?25h\27[2;" .. (position + 2) .. "H"
	local left, right = kind.title(tg)
	display(right, left, text .. " " .. cursor, false, false)
end

function H.master_volume(event)
	local step_size = 8
	local value = S.master_volume_step(0)
	if event == Update or event == UpdateParameter then
		-- nothing
	elseif event == StepDown then
		value = S.master_volume_step(-step_size)
	elseif event == StepUp then
		value = S.master_volume_step(step_size)
	else
		return
	end

	display("Master Volume", "", F.volume(value), true, true)
end

-- A short message, then the screen as it was (MessageTime)
function M.message(menu, param, value)
	display(menu, param, value, false, false)
	start_timer(function() handle(Update) end)
end

-- A voice parameter that SysEx (an editor) changed, shown for a moment
-- (display.show_midi_edits) unless that parameter is on the screen
local op_names, voice_names = {}, {}	-- [param] = the menus' name (build)
local function show_voice_edit(tg, offset, value)
	local op, param, names, params
	local v = require "voices"
	if offset < v.Common then
		op, param = 5 - math.floor(offset / v.OpSize), offset % v.OpSize	-- OP6 first
		names, params = op_names, M.OPParameters
	elseif offset < v.NameOffset then
		op, param = NoOP, offset - v.Common
		names, params = voice_names, M.VoiceParameters
	else
		return			-- the name, the operators on
	end
	if not names[param] then return end
	local it = at(s.parent, s.item)
	if not s.current and it and s.parameter == param
	   and ((op == NoOP and it.handler == H.voice)
		or (op ~= NoOP and it.handler == H.op and s.stack_parameter[s.depth - 1] == op)) then
		return			-- on the screen: redrawn
	end
	M.message("TG" .. (tg + 1) .. (op ~= NoOP and " OP" .. (op + 1) or ""), names[param],
		  format_value(params, param, value))
end

-- Note limits and the note filter: [param] = { state key, min, max, format }
-- [param] = { the TG state's key, the performance file's path (the
-- range: lua/perf.lua), the format }
local TGRows = require("perf").by_path
local NoteItems = {
	low = { "note_low", "note_low", F.note }, high = { "note_high", "note_high", F.note },
	shift = { "note_shift", "note_shift", F.signed },
	filter = { "note_every", "note_filter.every", F.every },
	filter_pos = { "note_offset", "note_filter.offset" },
}

-- Note limits from a key: Select on Low, High or Split waits for the next
-- note on (from any device or channel, and not played), while the menu
-- stays on that item. Split: the TG plays from that key up, and the other
-- TGs on its channel that played it stop just below.
local learning		-- { tg, param, parent, item }, while waiting
local function set_limits(tg, low, high)
	local st = S.tg_state(tg)
	S.md_note_limits(tg, low or st.note_low, high or st.note_high, st.note_shift)
end

local function learn_key(_, key, velocity)
	local l = learning
	if not l or velocity == 0 then return end
	learning = nil
	hooks.off("midi.note_on", learn_key)
	if s.parent ~= l.parent or s.item ~= l.item or stack_tg(2) ~= l.tg then
		return			-- the menu moved on: the note plays
	end
	local tg = l.tg
	local st = S.tg_state(tg)
	if l.param == "low" then
		set_limits(tg, key, math.max(key, st.note_high))
	elseif l.param == "high" then
		set_limits(tg, math.min(key, st.note_low), key)
	else
		set_limits(tg, key, math.max(key, st.note_high))
		local ch = S.channel(tg)
		for t = 0, s.tgs - 1 do
			local o = S.tg_state(t)
			local och = S.channel(t)
			if t ~= tg and (och == ch or och == Omni or ch == Omni) and och ~= Disabled
			   and o.note_low < key and o.note_high >= key then
				set_limits(t, o.note_low, key - 1)
			end
		end
	end
	handle(Update)
	flush()
	return true		-- used: not played
end

function H.notes(event)
	local tg = stack_tg(2)
	if s.parameter == "split" then
		if event == Select then
			if learning then
				learning = nil
				hooks.off("midi.note_on", learn_key)
			else
				learning = { tg = tg, param = "split", parent = s.parent, item = s.item }
				hooks.on("midi.note_on", learn_key, { order = -1000 })
			end
		elseif event == PressAndStepDown or event == PressAndStepUp then
			tg_shortcut(event)
			return
		elseif event ~= Update and event ~= UpdateParameter then
			return
		end
		local st = S.tg_state(tg)
		display("TG" .. (tg + 1), item_name(),
			learning and "Play a key" or F.note(st.note_low) .. ".." .. F.note(st.note_high),
			false, false)
		return
	end
	if event == Select and (s.parameter == "low" or s.parameter == "high") then
		if learning then
			learning = nil
			hooks.off("midi.note_on", learn_key)
		else
			learning = { tg = tg, param = s.parameter, parent = s.parent, item = s.item }
			hooks.on("midi.note_on", learn_key, { order = -1000 })
		end
		event = Update
	elseif learning and learning.param == s.parameter and (event == StepDown or event == StepUp) then
		learning = nil
		hooks.off("midi.note_on", learn_key)
	end
	local n = NoteItems[s.parameter]
	local st = S.tg_state(tg)
	local row = TGRows[n[2]]
	local p = { min = row.min, max = row.max, step = 1 }
	if n[1] == "note_offset" then p.max = st.note_every - 1 end
	local value = edit(event, p, st[n[1]], function(v)
		local t = { note_low = st.note_low, note_high = st.note_high,
			    note_shift = st.note_shift, note_every = st.note_every,
			    note_offset = st.note_offset }
		t[n[1]] = v
		if n[1]:match("^note_[lhs]") then
			S.md_note_limits(tg, t.note_low, t.note_high, t.note_shift)
		else
			S.note_filter(tg, t.note_every, t.note_offset)
		end
	end, tg_shortcut)
	if not value then return end
	value = st[n[1]]
	if learning and learning.param == s.parameter and learning.tg == tg then
		display("TG" .. (tg + 1), item_name(), "Play a key", false, false)
		return
	end
	display("TG" .. (tg + 1), item_name(), n[3] and n[3](value) or tostring(value),
		value > p.min, value < p.max)
end

-- The MIDI inputs the TG plays from (midi.tg_device): Any, or one device;
-- a list set otherwise (a file, a script) shows as it is until stepped off
local events = require "events"
function H.device(event)
	local tg = stack_tg(1)
	local midi = require "midi"
	local names = { "" }
	for _, name in ipairs(events.devices()) do
		if name ~= "ui" then names[#names + 1] = name end
	end
	local text = midi.tg_device_text(tg)
	local index = 0				-- 0: a list
	for i, name in ipairs(names) do
		if name == text then index = i end
	end
	local p = { min = index == 0 and 0 or 1, max = #names, step = 1 }
	local value = edit(event, p, index, function(v)
		if v >= 1 then midi.tg_device(tg, names[v]) end
	end, tg_shortcut)
	if not value then return end
	text = midi.tg_device_text(tg)
	index = 0
	for i, name in ipairs(names) do
		if name == text then index = i end
	end
	display("TG" .. (tg + 1), item_name(), text == "" and "Any" or text,
		index > 1, index < #names)
end

-- A response (lua/response.lua): param is its source (response.Sources). Steps through response.Shapes; a table (from a file,
-- a script) shows as "Custom" until stepped off.
local response = require "response"
local ShapeNames = { linear = "Linear", soft = "Soft", hard = "Hard", ["s-curve"] = "S-Curve" }

function H.response(event)
	local tg = stack_tg(2)
	local source = s.parameter
	local text = response.get(tg, source)
	local index = 0				-- 0: custom
	for i, name in ipairs(response.Shapes) do
		if name == text then index = i end
	end
	local p = { min = index == 0 and 0 or 1, max = #response.Shapes, step = 1 }
	local value = edit(event, p, index, function(v)
		if v >= 1 then response.set(tg, source, response.Shapes[v]) end
	end, tg_shortcut)
	if not value then return end
	text = response.get(tg, source)
	index = 0
	for i, name in ipairs(response.Shapes) do
		if name == text then index = i end
	end
	display("TG" .. (tg + 1), item_name(), index > 0 and (ShapeNames[text] or text) or "Custom",
		index > 1, index < #response.Shapes)
end

-- The TG's output delay, ms (a layered TG a little behind another). Steps
-- of 0.1 ms below 1 ms, 1 ms up to 20, then 5 ms; a value between steps
-- (from a file or a script) goes to the next step. In hundredths of a ms
-- here, so that the steps are exact.
local function delay_next(h, up)
	local step
	if up then
		step = h < 100 and 10 or h < 2000 and 100 or 500
		return (math.floor(h / step) + 1) * step
	end
	step = h <= 100 and 10 or h <= 2000 and 100 or 500
	return (math.ceil(h / step) - 1) * step
end

local function delay_text(h)
	if h % 100 == 0 then return ("%d ms"):format(h / 100) end
	return (("%.2f"):format(h / 100):gsub("0$", "")) .. " ms"
end

function H.tg_delay(event)
	local tg = stack_tg(1)
	local st = S.tg_state(tg)
	local max = S.DelayMax * 100
	local h = math.floor(st.delay * 100 + 0.5)
	if event == StepDown or event == StepUp then
		h = math.max(0, math.min(max, delay_next(h, event == StepUp)))
		S.md_delay(tg, h / 100)
	elseif event ~= Update and event ~= UpdateParameter then
		if is_shortcut(event) then tg_shortcut(event) end
		return
	end
	h = math.floor(st.delay * 100 + 0.5)
	display("TG" .. (tg + 1), item_name(), delay_text(h), h > 0, h < max)
end

-- Unison: the TG and the next ones (voices in all) play its voice, each
-- detuned and panned a step further apart. [param] = { key, min, max }:
-- the detune and spread go to the TG settings' most (lua/perf.lua)
M.UnisonVoices = 8		-- the most TGs one unison takes
local UnisonItems = {
	voices = { "voices", 1 }, detune = { "detune", 0, TGRows.detune.max },
	spread = { "spread", 0, TGRows.pan.max },
}
local unison_voice = ffi.new("uint8_t[156]")
-- What the other TGs copy of the first
local UnisonCopy = { "volume", "cutoff", "resonance", "channel", "reverb_send",
		     "pitch_bend.range", "pitch_bend.step", "portamento.mode",
		     "portamento.glissando", "portamento.time", "mono" }

local function apply_unison(tg)
	local u = s.unison[tg]
	local n = math.min(u.voices, s.tgs - tg)
	N.md_tg_voice(tg, unison_voice)
	local st = S.tg_state(tg)
	for i = 0, n - 1 do
		local t = tg + i
		if i > 0 then
			S.set(t, "bank", st.bank)
			S.set(t, "program", st.program)
			S.md_voice_load(t, unison_voice)
			for _, param in ipairs(UnisonCopy) do
				S.set(t, param, S.get(tg, param))
			end
		end
		-- -1 .. 1 across the voices
		local x = n > 1 and 2 * i / (n - 1) - 1 or 0
		S.set(t, "detune", math.floor(u.detune * x + 0.5))
		local pan = 64 + math.floor(u.spread * x / 2 + 0.5)
		S.set(t, "pan", math.max(0, math.min(127, pan)))
	end
	flush()			-- one redraw, not one a parameter
end

function H.unison(event)
	local tg = stack_tg(2)
	local u = s.unison[tg] or { voices = 1, detune = 0, spread = 0 }
	s.unison[tg] = u
	local n = UnisonItems[s.parameter]
	local p = { min = n[2], max = n[3] or math.min(M.UnisonVoices, s.tgs - tg), step = 1 }
	local value = edit(event, p, u[n[1]], function(v)
		u[n[1]] = v
		apply_unison(tg)
	end, tg_shortcut)
	if not value then return end
	display("TG" .. (tg + 1), item_name(), tostring(u[n[1]]), value > p.min, value < p.max)
end

-- All TGs at once: the value shown is TG1's
function H.all(event)
	local param = s.parameter
	local p = M.TGParameters[param]
	local value = edit(event, p, S.get(0, param), function(v)
		for t = 0, s.tgs - 1 do S.set(t, param, v) end
	end)
	flush()
	if not value then return end
	display("All TGs", item_name(),
		format_value(M.TGParameters, param, S.get(0, param)),
		value > p.min, value < p.max)
end

-- The voice ("voice") or bank ("bank") of all TGs: TG1's, stepped, copied
function H.all_voice(event)
	if event ~= Update and event ~= UpdateParameter and event ~= StepDown
	   and event ~= StepUp then
		return
	end
	if event == StepDown or event == StepUp then
		if s.parameter == "voice" then
			step_program_skip(0, event == StepUp)
		else
			tg_set(0, "bank", S.md_bank_next(S.get(0, "bank"),
							       event == StepUp and 1 or 0))
			tg_set(0, "program", S.get(0, "program"))
		end
		for t = 1, s.tgs - 1 do
			S.set(t, "bank", S.get(0, "bank"))
			S.set(t, "program", S.get(0, "program"))
		end
		flush()
		require("midi").send_program(0)
	end
	local bank, program = S.get(0, "bank"), S.get(0, "program")
	local text = s.parameter == "voice" and voice_name(0) or S.bank_name(bank)
	display("All TGs", pad3(bank + 1) .. ":" .. pad3(program + 1), text, true, true)
end

-- Store the TG's voice: Down/Up choose the slot, the shortcuts the bank,
-- Select stores it there (overwriting the voice shown)
function H.store(event)
	local tg = stack_tg(2)
	if event == Update then
		s.store_bank = S.get(tg, "bank")
		s.store_slot = S.get(tg, "program")
	elseif event == StepDown or event == StepUp then
		s.store_slot = step(s.store_slot, { min = 0, max = VoicesPerBank - 1, step = 1 }, event)
	elseif is_shortcut(event) then
		s.store_bank = S.md_bank_next(s.store_bank, event == PressAndStepUp and 1 or 0)
	elseif event == Select then
		local ok, err = S.store_voice(tg, s.store_bank, s.store_slot)
		if not ok then print("menu: store: " .. tostring(err)) end
		flush()			-- the redraw it asks for, before the message
		display("TG" .. (tg + 1), ok and "Stored" or "Error",
			pad3(s.store_bank + 1) .. ":" .. pad3(s.store_slot + 1) .. " " .. voice_name(tg),
			false, false)
		start_timer(function() handle(Back) end)
		return
	elseif event ~= UpdateParameter then
		return
	end
	display("TG" .. (tg + 1), item_name(),
		pad3(s.store_bank + 1) .. ":" .. pad3(s.store_slot + 1) .. " "
			.. S.bank_voice_name(s.store_bank, s.store_slot),
		s.store_slot > 0, s.store_slot < VoicesPerBank - 1)
end

-- Randomize: Select makes it (a random voice for the TG, parameter 0; a
-- random voice for every TG, 1)
local random_voice = ffi.new("uint8_t[156]")
local function randomize_voice(tg)
	local voices = require "voices"
	local r = math.random
	for op = 0, 5 do
		local o = op * voices.OpSize
		for i = 0, 3 do
			random_voice[o + i] = r(20, 99)			-- EG rates
			random_voice[o + 4 + i] = i == 3 and 0 or r(40, 99)	-- levels (L4 0)
		end
		random_voice[o + 8] = r(0, 99)				-- break point
		random_voice[o + 9], random_voice[o + 10] = r(0, 40), r(0, 40)
		random_voice[o + 11], random_voice[o + 12] = r(0, 3), r(0, 3)
		random_voice[o + 13] = r(0, 4)				-- rate scaling
		random_voice[o + 14], random_voice[o + 15] = r(0, 1), r(0, 5)
		random_voice[o + 16] = r(60, 99)			-- output level
		random_voice[o + 17] = r(1, 10) == 1 and 1 or 0	-- mostly ratio
		random_voice[o + 18] = r(0, 8)				-- coarse
		random_voice[o + 19] = r(1, 4) == 1 and r(0, 99) or 0
		random_voice[o + 20] = r(4, 10)				-- detune
	end
	local c = voices.Common
	for i = 0, 3 do random_voice[c + i], random_voice[c + 4 + i] = 99, 50 end	-- pitch EG flat
	random_voice[voices.Algorithm] = r(0, voices.Max[voices.Algorithm])
	random_voice[voices.Feedback], random_voice[136] = r(0, voices.Max[voices.Feedback]), 1
	random_voice[137], random_voice[138] = r(10, 50), r(0, 40)	-- LFO speed, delay
	random_voice[139], random_voice[140] = r(0, 10), r(0, 10)	-- PMD, AMD
	random_voice[141], random_voice[142], random_voice[143] = 0, r(0, 5), r(0, 3)
	random_voice[144] = 24
	local name = "RANDOM " .. ("%03d"):format(r(0, 999))
	for i = 0, voices.NameSize - 1 do random_voice[voices.NameOffset + i] = name:byte(i + 1) end
	random_voice[voices.OpsOn] = 63
	for k = 0, voices.OpsOn - 1 do
		if random_voice[k] > voices.Max[k] then random_voice[k] = voices.Max[k] end
	end
	S.md_voice_load(tg, random_voice)
end

function H.randomize(event)
	local all = s.parameter == "every_tg"
	local label = all and "Every TG" or "TG" .. (stack_tg(2) + 1)
	if event == Update or event == UpdateParameter then
		s.confirm = false
	elseif event == Select then
		if all then
			for t = 0, s.tgs - 1 do randomize_voice(t) end
		else
			randomize_voice(stack_tg(2))
		end
		flush()			-- the redraw it asks for, before the message
		display(label, item_name(), all and "Done" or voice_name(stack_tg(2)), false, false)
		start_timer(function() handle(Back) end)
		return
	else
		return
	end
	display(label, item_name(), "Select: random", false, false)
end

-- MIDI thru route 1: its input ("from") or output ("to"): off, a MIDI
-- device registered so far (events.devices: those plugged in since boot),
-- or the one the route has; a PC keyboard (ukbd) is not an output
function H.thru(event)
	local midi = require "midi"
	local which = s.parameter == "from" and 1 or 2
	local list = { "" }
	local function add(d)
		if d == "" or d == "ui" or (which == 2 and d:match("^ukbd")) then return end
		for _, x in ipairs(list) do if x == d then return end end
		list[#list + 1] = d
	end
	for _, d in ipairs(events.devices()) do add(d) end
	add(midi.thru[1][which])
	if s.thru_half and s.thru_half[which] then add(s.thru_half[which]) end
	local now = midi.thru[1][which]
	local i = 1
	for k, d in ipairs(list) do if d == now then i = k end end
	if event == StepDown or event == StepUp then
		i = step(i, { min = 1, max = #list, step = 1 }, event)
		local route = { midi.thru[1][1], midi.thru[1][2] }
		route[which] = list[i]
		-- a route is set once both ends are: keep the half chosen
		s.thru_half = s.thru_half or {}
		s.thru_half[which] = list[i]
		local other = s.thru_half[3 - which] or route[3 - which]
		if which == 1 then midi.set_thru(1, list[i], other)
		else midi.set_thru(1, other, list[i]) end
	elseif event ~= Update and event ~= UpdateParameter then
		return
	end
	local shown = (s.thru_half and s.thru_half[which]) or midi.thru[1][which]
	display(parent_name(), item_name(), shown == "" and "Off" or shown, true, true)
end

-- MIDI learn: Select waits for a CC ("learn": for the parameter last shown
-- in the menus); "forget": Select forgets every CC learnt
function H.learn(event)
	if event == Update or event == UpdateParameter then
		learn.disarm()
	elseif event == Select then
		if s.parameter == "forget" then
			learn.forget()
			display(parent_name(), item_name(), "Done", false, false)
			start_timer(function() handle(Back) end)
			return
		end
		if learn.current() then learn.arm() end
	else
		return
	end
	if s.parameter == "forget" then
		display(parent_name(), item_name(), learn.count() .. " learnt", false, false)
		return
	end
	local t = learn.current()
	if not t then
		display(parent_name(), item_name(), "Edit one first", false, false)
	elseif learn.armed() then
		display(t.name, "Move a control", "", false, false)
	else
		display(item_name(), "Select:", t.name, false, false)
	end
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
			require("midi").send_program(tg)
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
			local bank = S.get(tg, "bank")
			tg_set(tg, "bank", S.md_bank_next(bank, event == BankUp and 1 or 0))
			require("midi").send_program(tg)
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

	local i = index_of(Main, TGMenu, tg)
	if not i then return end
	s.parent, s.current = Main, TGMenu
	s.item, s.selection, s.parameter, s.depth = i, 0, tg, 1
	s.stack_parent[0], s.stack_menu[0] = Root, Main
	s.stack_item[0], s.stack_selection[0], s.stack_parameter[0] = 0, i, 0
	handle(Update)
end

local function home()
	if s.tgs == 1 then
		-- Home is the TG1 menu if there is only one TG
		local i = index_of(Main, TGMenu, 0) or 0
		s.parent, s.current = Main, TGMenu
		s.item, s.selection, s.parameter, s.depth = i, 0, 0, 1
		s.stack_parent[0], s.stack_menu[0] = Root, Main
		s.stack_item[0], s.stack_selection[0], s.stack_parameter[0] = 0, i, 0
	else
		s.parent, s.current = Root, Main
		s.item, s.selection, s.parameter, s.depth = 0, 0, 0, 0
	end
end

---------------------------------------------------------------------------

local function build()
	local m = D.build { H = H, fx_label = fx_label, fx_menu = fx_menu }
	for k in pairs(M.menus) do M.menus[k] = nil end
	for k, v in pairs(m) do M.menus[k] = v end
	m = M.menus
	Root, Main, TGMenu, Effects, Reverb = m.root, m.main, m.tg, m.effects, m.reverb
	EditVoice, Operator, Save = m.edit_voice, m.operator, m.save
	PitchBend, Portamento, Performance = m.pitch_bend, m.portamento, m.performance
	Modulation, ModulationParameters = m.modulation, m.modulation_parameters
	NoteLimits, Unison, AllTGs, MIDIMenu, Response = m.note_limits, m.unison, m.all_tgs, m.midi, m.response
	for k in pairs(op_names) do op_names[k] = nil end
	for k in pairs(voice_names) do voice_names[k] = nil end
	for _, it in ipairs(Operator or {}) do op_names[it.param] = it.name end
	for _, it in ipairs(EditVoice or {}) do
		if it.handler == H.voice then voice_names[it.param] = it.name end
	end

	-- Scripts add or change items here: hooks.on("menu.build", fn(menus))
	hooks.run("menu.build", m)
end

-- Handles a menu event
function handle(event)
	if event ~= Update and event ~= UpdateParameter and trace.enabled("menu") then
		trace.write("menu", "event %s", event)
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
	local pending = S.take_pending()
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

-- Goes to an item by name, with the events a user would send: for each
-- name of path, Up or Down to it in the menu shown, then Select. A path
-- starting with "/" starts at Home ("/TG1/Note Limits/Low"; with one TG,
-- Home is TG1's menu, and "TG1" is passed over). A name may hold a "/"
-- ("Poly/Mono"): the longest item name that the path goes on with is
-- taken. Returns true, or nil and a message (no more events are sent).
function M.go(path)
	local rest = path
	if rest:sub(1, 1) == "/" then
		M.event(Home)
		rest = rest:sub(2)
		if s.tgs == 1 and (rest == "TG1" or rest:sub(1, 4) == "TG1/") then rest = rest:sub(5) end
	end
	while rest ~= "" do
		local menu = s.current
		if not menu then return nil, rest .. ": not in a menu" end
		local target, length = nil, 0
		for i, it in ipairs(menu) do
			local name = it.name
			if #name > length and (rest == name or rest:sub(1, #name + 1) == name .. "/") then
				target, length = i - 1, #name
			end
		end
		if not target then return nil, ("no %s in %s"):format(rest:match("^[^/]*"), item_name()) end
		rest = rest:sub(length + 2)
		for _ = 1, #menu do
			if s.selection == target then break end
			M.event(s.selection < target and StepUp or StepDown)
		end
		if s.selection ~= target then return nil, menu[target + 1].name .. ": not reached" end
		M.event(Select)
	end
	return true
end

-- Sets up the menus at the start
function M.reset(cfg)
	M.config = cfg
	columns = cfg.display.columns
	D.columns = columns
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

-- The display settings the menus read (again when they change: config.set)
function M.configure(cfg)
	require("display").Activity = cfg.display.midi_activity
	S.on_voice_edit = cfg.display.show_midi_edits and show_voice_edit or nil
end

function M.start(cfg)
	M.config = cfg
	M.configure(cfg)
	learn.on_learnt = function(ch, cc, t)
		M.message(("CC%d ch%d"):format(cc, ch + 1), "Learnt", t.name)
	end
	M.reset(cfg)
	require("ui").set_menus(M)
	handle(Update)
	-- A script added or removed a menu.build hook: build the menus again
	-- (back at the main menu)
	hooks.watch("menu.build", function()
		M.reset(M.config)
		handle(Update)
	end)
end

-- The settings this module applies at once when they change (config.set)
require("config").on_change({ "display.midi_activity", "display.show_midi_edits" }, M.configure)

return M
