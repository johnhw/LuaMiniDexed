-- ui.lua: user interface input, what CUIButtons and CUserInterface did:
--   * polls the GPIO buttons and steps every button (buttons.lua);
--   * MIDI buttons: CCs or notes on the MIDI button channel press them;
--   * maps button events to menu events (M.ButtonEvents, data);
--   * the controls' buttons (controls.buttons): GPIO or MIDI buttons that
--     run actions (actions.lua);
--   * the controls' encoders (controls.encoders): each detent runs the turn
--     action with its step (+1, -1); the switch is a controls button;
--   * the rotary encoder: turns, press-and-turn, and reboot after holding
--     the switch for EncoderRebootHold seconds (default 2 minutes).
-- Button timeouts are in real time (buttons.lua).
-- Menu events go to the menus (menu.lua), after the ui.event hooks.

local native = require "native"
local events = require "events"
local trace = require "trace"
local buttons = require "buttons"
local hooks = require "hooks"
local actions = require "actions"

local N = native
local M = {}

local EvUI, UIEncoder, UIControl = 3, 1, 2	-- MD_EV_UI, MD_UI_ENCODER, MD_UI_CONTROL
local MaxEncoders = 8			-- CControlEncoder::MaxEncoders
local Transitions = { full = 4, half = 2, quarter = 1 }
local Omni, Disabled = 16, 17
local NoteOff, NoteOn, ControlChange = 0x8, 0x9, 0xB
local MIDIPins = 128			-- MIDI button "pins" are CC + 128

M.StepInterval = 100			-- us between button steps at least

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
M.RebootHoldSeconds = 120		-- EncoderRebootHold; 0: never

local list = {}			-- the buttons, in step order
local by_pin = {}		-- pin -> button
local midi_levels = {}		-- MIDI pin -> level (1: released)
local turn_actions = {}		-- controls encoder slot -> its turn action
local midi_channel = Disabled
local midi_notes = false	-- MIDI buttons are notes, not CCs
local shortcut_pin = 0
local switch_pressed = false
local last_step = 0
local now_ms = 0			-- ms since the start, not wrapping

local menus = nil			-- menu.lua (M.set_menus)

-- A menu event, unless a ui.event hook uses it up (hooks.lua)
local function menu(name)
	if hooks.lists["ui.event"] and hooks.run("ui.event", name) then return end
	local e = M.Menu[name]
	if e and menus then menus.event(e) end
end
M.menu_event = menu			-- (actions.lua)

-- Builds the buttons from a configuration (config.lua) table, as
-- CUIButtons::Initialize does
function M.configure(cfg)
	cfg = cfg or {}
	list, by_pin, midi_levels = {}, {}, {}
	local double = cfg.DoubleClickTimeout or 400
	local long = cfg.LongPressTimeout or 600
	if long < double then
		print(("ui: LongPressTimeout (%d) should not be shorter than DoubleClickTimeout (%d)")
			:format(long, double))
		long = double
	end
	M.RebootHoldSeconds = cfg.EncoderRebootHold or 120

	local function add(pin)
		local b = by_pin[pin]
		if not b then
			b = buttons.new { double = double, long = long }
			b.pin = pin
			by_pin[pin] = b
			list[#list + 1] = b
			if pin >= MIDIPins then
				midi_levels[pin] = 1
			elseif N.md_gpio_read(pin) == 0 then	-- an input with pull-up from now
				-- held already (at boot, or as the settings change):
				-- nothing until it is released
				b.last, b.fired = 0, true
			end
		end
		return b
	end

	local Triggers = { click = "click", doubleclick = "double_click", longpress = "long_press" }
	-- GPIO buttons first, then MIDI buttons (a click only: the MIDIButton
	-- settings bind no other trigger)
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

	-- The controls' encoders (in slots 0..7; the rest are freed), and
	-- their switches as controls buttons
	local controls = {}
	turn_actions = {}
	for i = 1, MaxEncoders do
		local e = (cfg.ControlEncoders or {})[i]
		if e then
			local t = Transitions[(e.resolution or "full"):lower()]
			if N.md_control_encoder(i - 1, e.clock, e.data, t) == 0 then
				turn_actions[i - 1] = e.turn
				if e.switch then
					controls[#controls + 1] = { pin = e.switch, click = e.click,
						double_click = e.double_click, long_press = e.long_press }
				end
			else
				print(("ui: controls.encoders[%d] cannot be used"):format(i))
			end
		else
			N.md_control_encoder(i - 1, 0, 0, 4)
		end
	end
	for _, c in ipairs(cfg.ControlButtons or {}) do controls[#controls + 1] = c end

	-- The controls' buttons: a pin, or a CC (or note) on the MIDI button
	-- channel; each trigger runs an action
	for _, c in ipairs(controls) do
		local b = add(c.pin or c.cc + MIDIPins)
		for _, field in ipairs { "click", "double_click", "long_press" } do
			if c[field] then b[field] = { action = c[field] } end
		end
	end

	local ch = cfg.MIDIButtonCh or 0
	midi_channel = ch == 0 and Disabled or ch <= 16 and ch - 1 or Omni
	midi_notes = cfg.MIDIButtonNotes == true
	shortcut_pin = cfg.ButtonPinShortcut or 0
end

-- Steps every button, at most every M.StepInterval us
function M.tick()
	local now = tonumber(N.md_clock_us()) % 4294967296
	local elapsed = (now - last_step) % 4294967296
	if elapsed < M.StepInterval then return end
	last_step = now
	now_ms = now_ms + elapsed / 1000
	for i = 1, #list do
		local b = list[i]
		local level = b.pin >= MIDIPins and midi_levels[b.pin] or N.md_gpio_read(b.pin)
		local event = buttons.step(b, level, now_ms)
		if type(event) == "table" then
			if not actions.run(event.action) then
				print("ui: no action " .. tostring(event.action))
			end
		elseif event then
			menu(M.ButtonEvents[event])
		end
	end
end

-- A note or CC that may be a MIDI button (from midi.lua). Returns true if
-- it is one (it then plays nothing).
function M.midi_button(ch, kind, d1, d2)
	if midi_channel == Disabled or (ch ~= midi_channel and midi_channel ~= Omni) then
		return false
	end
	if trace.enabled("menu") then
		trace.write("menu", "midi_button type=%u data=%u,%u", kind, d1, d2)
	end
	local pin = d1 == 0 and 0 or d1 + MIDIPins
	if midi_levels[pin] == nil then return false end
	if midi_notes then
		if kind == NoteOff or (kind == NoteOn and d2 == 0) then
			midi_levels[pin] = 1
		elseif kind == NoteOn then
			midi_levels[pin] = 0
		else
			return false
		end
	elseif kind == ControlChange then
		midi_levels[pin] = d2 >= 64 and 0 or 1
	else
		return false
	end
	return true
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
		local limit = M.RebootHoldSeconds
		if limit > 0 and hold >= limit then N.md_reboot() end
	end
end

local function raw(event, data, n)
	if event.kind ~= EvUI then return end
	if data[0] == UIEncoder and n >= 3 then
		encoder(data[1], data[2])
	elseif data[0] == UIControl and n >= 3 then
		local action = turn_actions[data[1]]
		local steps = data[2] >= 128 and data[2] - 256 or data[2]
		if action and not actions.run(action, steps) then
			print("ui: no action " .. tostring(action))
		end
	end
end

-- The menus (menu.lua) get the menu events
function M.set_menus(module)
	menus = module
end

function M.start(cfg)
	M.configure(cfg)
	events.on("raw", raw)
end

return M
