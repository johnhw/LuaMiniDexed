-- ui.lua: user interface input in Lua (phase E of notes/lua-plan.md).
--
-- When on (the LuaUI setting, or ui.enable(true)), Lua handles what
-- CUIButtons and CUserInterface did:
--   * polls the GPIO buttons and steps every button (buttons.lua);
--   * MIDI buttons: CCs or notes on the MIDI button channel press them;
--   * maps button events to menu events (M.ButtonEvents, data);
--   * the rotary encoder: turns, press-and-turn, and reboot after holding
--     the switch for 2 minutes.
-- Menu events go to Lua's menus (menu.lua) when they are on, else to the
-- C++ menus (md_menu_event).
-- When off, or if Lua stops, C++ does it all as before.

local native = require "native"
local events = require "events"
local trace = require "trace"
local buttons = require "buttons"

local N = native
local M = {}

local RouteRaw = 0x10000		-- MD_ROUTE_RAW
local EvUI, UIEncoder, UIMIDI = 3, 1, 2	-- MD_EV_UI, MD_UI_ENCODER, MD_UI_MIDI
local Omni, Disabled = 16, 17
local NoteOff, NoteOn, ControlChange = 0x8, 0x9, 0xB
local MIDIPins = 128			-- MIDI button "pins" are CC + 128

M.StepInterval = 100			-- us between button steps (BUTTONS_UPDATE_NUM_TICKS)

-- Menu events (CUIMenu::TMenuEvent)
M.Menu = {
	Select = 2, Back = 3, Home = 4, StepDown = 5, StepUp = 6,
	PressAndStepDown = 7, PressAndStepUp = 8, PgmUp = 9, PgmDown = 10,
	BankUp = 11, BankDown = 12, TGUp = 13, TGDown = 14,
}

-- What each button does: [button event] = menu event name
M.ButtonEvents = {
	Prev = "StepDown", Next = "StepUp", Back = "Back", Select = "Select",
	Home = "Home", PgmUp = "PgmUp", PgmDown = "PgmDown", BankUp = "BankUp",
	BankDown = "BankDown", TGUp = "TGUp", TGDown = "TGDown",
}

-- The buttons, in CUIButtons' order: the settings ButtonPin<name>,
-- ButtonAction<name> and MIDIButton<name>
M.ButtonNames = { "Prev", "Next", "Back", "Select", "Home", "PgmUp", "PgmDown",
		  "BankUp", "BankDown", "TGUp", "TGDown" }

-- Encoder events (CKY040::TEvent)
local Clockwise, CounterClockwise, SwitchDown, SwitchUp, SwitchHold = 0, 1, 2, 3, 7
M.RebootHoldSeconds = 120

local enabled = false
local list = {}			-- the buttons, in step order
local by_pin = {}		-- pin -> button
local midi_levels = {}		-- MIDI pin -> level (1: released)
local midi_channel = Disabled
local midi_notes = false	-- MIDI buttons are notes, not CCs
local shortcut_pin = 0
local switch_pressed = false
local last_step = 0

local menus = nil			-- menu.lua, when the menus are Lua's

local function menu(name)
	local e = M.Menu[name]
	if not e then return end
	if menus then menus.event(e) else N.md_menu_event(e) end
end

-- Builds the buttons from a configuration (config.lua) table, as
-- CUIButtons::Initialize does
function M.configure(cfg)
	cfg = cfg or {}
	list, by_pin, midi_levels = {}, {}, {}
	local double = (cfg.DoubleClickTimeout or 400) * 10
	local long = (cfg.LongPressTimeout or 600) * 10
	if long < double then
		print(("ui: LongPressTimeout (%d) should not be shorter than DoubleClickTimeout (%d)")
			:format(long / 10, double / 10))
		long = double
	end

	local function add(pin)
		local b = by_pin[pin]
		if not b then
			b = buttons.new { double = double, long = long }
			b.pin = pin
			by_pin[pin] = b
			list[#list + 1] = b
			if pin >= MIDIPins then midi_levels[pin] = 1 end
		end
		return b
	end

	local Triggers = { click = "click", doubleclick = "double_click", longpress = "long_press" }
	-- GPIO buttons first, then MIDI buttons (a click only)
	for _, name in ipairs(M.ButtonNames) do
		local pin = cfg["ButtonPin" .. name] or 0
		if pin ~= 0 then
			local field = Triggers[cfg["ButtonAction" .. name] or ""]
			local b = add(pin)
			if field then b[field] = name end
		end
	end
	for _, name in ipairs(M.ButtonNames) do
		local cc = cfg["MIDIButton" .. name] or 0
		if cc ~= 0 then
			add(cc + MIDIPins).click = name
		end
	end

	local ch = cfg.MIDIButtonCh or 0
	midi_channel = ch == 0 and Disabled or ch <= 16 and ch - 1 or Omni
	midi_notes = (cfg.MIDIButtonNotes or 0) ~= 0
	shortcut_pin = cfg.ButtonPinShortcut or 0
end

-- Steps every button, at most every M.StepInterval us (as CUIButtons::Update)
function M.tick()
	if not enabled then return end
	local now = tonumber(N.md_clock_us()) % 4294967296
	if (now - last_step) % 4294967296 < M.StepInterval then return end
	last_step = now
	for i = 1, #list do
		local b = list[i]
		local level = b.pin >= MIDIPins and midi_levels[b.pin] or N.md_gpio_read(b.pin)
		local event = buttons.step(b, level)
		if event then menu(M.ButtonEvents[event]) end
	end
end

local function midi_button(ch, kind, d1, d2)
	if midi_channel == Disabled or (ch ~= midi_channel and midi_channel ~= Omni) then
		return
	end
	if trace.enabled("menu") then
		trace.write("menu", "midi_button type=%u data=%u,%u", kind, d1, d2)
	end
	local pin = d1 == 0 and 0 or d1 + MIDIPins
	if midi_levels[pin] == nil then return end
	if midi_notes then
		if kind == NoteOff or (kind == NoteOn and d2 == 0) then
			midi_levels[pin] = 1
		elseif kind == NoteOn then
			midi_levels[pin] = 0
		end
	elseif kind == ControlChange then
		midi_levels[pin] = d2 >= 64 and 0 or 1
	end
end

local function encoder(event, hold)
	if event == SwitchDown then
		switch_pressed = true
	elseif event == SwitchUp then
		switch_pressed = false
	elseif event == Clockwise or event == CounterClockwise then
		local up = event == Clockwise
		if switch_pressed then
			-- the switch must not also fire its own events
			local b = by_pin[shortcut_pin]
			if b then buttons.reset(b) end
			menu(up and "PressAndStepUp" or "PressAndStepDown")
		else
			menu(up and "StepUp" or "StepDown")
		end
	elseif event == SwitchHold then
		if hold >= M.RebootHoldSeconds then N.md_reboot() end
	end
end

local function raw(event, data, n)
	if event.kind ~= EvUI then return end
	if data[0] == UIEncoder and n >= 3 then
		encoder(data[1], data[2])
	elseif data[0] == UIMIDI and n >= 5 then
		midi_button(data[1], data[2], data[3], data[4])
	end
end

-- Lua handles the UI input (on true), or C++. with_menus: menu.lua's
-- module, when the menus are Lua's too (menu.enable); false when they stop
-- being; nil leaves them as they are. Input off stops Lua's menus.
local menu_route = 0
function M.enable(on, with_menus, route_menu)
	enabled = on and true or false
	if not enabled and menus then
		local m = menus
		menus = nil
		m.enable(false)		-- calls back here with on = true
		enabled = false
	end
	if with_menus ~= nil then
		menus = with_menus or nil
		menu_route = with_menus and route_menu or 0
	end
	if not enabled then menus, menu_route = nil, 0 end
	N.md_midi_route("ui", enabled and bit.bor(RouteRaw, menu_route) or 0)
end

function M.enabled()
	return enabled
end

function M.start(cfg)
	M.configure(cfg)
	events.on("raw", raw)
	if cfg and cfg.LuaUI then M.enable(true) end
end

return M
