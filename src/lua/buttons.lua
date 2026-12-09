-- buttons.lua: the button state machine (click, double click, long press).
--
--   local b = buttons.new { double = 4000, long = 6000,
--                           click = "Select", double_click = "Back", long_press = "Home" }
--   local event = buttons.step(b, level)    -- once per tick, level 0 = pressed
--
-- A port of CUIButton (phase E of notes/lua-plan.md), quirks included:
--   * time is counted in steps, not in microseconds: the UI steps every
--     button once per main-loop pass that comes at least 100 us after the
--     last step (ui.lua), so a slow main loop stretches all timeouts;
--   * the timeouts are in steps (config milliseconds * 10) and the timer is
--     16 bits wide, so a timeout above 6553 ms never ends;
--   * after a press or release, the next DebounceSteps steps ignore the pin
--     (the timeouts still count);
--   * without a double click event, a click fires on release; with one, a
--     single click fires only when the double click timeout passes;
--   * a third press within the timeouts counts as the second.
--
-- The trigger names are "click", "doubleclick" and "longpress", as in
-- minidexed.ini's ButtonAction* settings.

local M = {}

M.DebounceSteps = 20		-- DEBOUNCE_TIME

local function reset(b)
	b.timer = b.long
	b.clicks = 0
end
M.reset = reset

-- A button. t: double, long (timeouts in steps), and the event to return
-- for each trigger: click, double_click, long_press (nil: none)
function M.new(t)
	local b = {
		double = t.double, long = t.long,
		click = t.click, double_click = t.double_click, long_press = t.long_press,
		last = 1, debounce = M.DebounceSteps, clicks = 0,
	}
	reset(b)
	return b
end

-- One step with the pin level (0: pressed, as a pull-up input). Returns the
-- trigger ("click", "doubleclick", "longpress") or nil.
function M.trigger(b, level)
	if b.timer < b.long then
		b.timer = (b.timer + 1) % 65536		-- uint16_t
		if b.timer == b.double and b.last == 1 and b.clicks == 1 then
			-- clicked and released once within the timeout
			reset(b)
			return "click"
		end
		if b.timer == b.long then
			local long = b.last == 0 and b.clicks == 1
			reset(b)
			if long then return "longpress" end
		end
	end

	if b.debounce < M.DebounceSteps then
		b.debounce = b.debounce + 1
		return nil
	end

	if level == 0 then
		if b.last ~= 0 then		-- pressed
			b.last = 0
			b.debounce = 0
			if b.clicks == 0 then b.timer = 0 end
			if b.clicks < 2 then b.clicks = b.clicks + 1 end
		end
	elseif b.last ~= 1 then			-- released
		b.last = 1
		b.debounce = 0
		if b.clicks == 1 and (b.double_click == nil
		   or b.timer >= b.double and b.timer < b.long) then
			reset(b)
			return "click"
		elseif b.clicks == 2 then
			reset(b)
			return "doubleclick"
		end
	end
	return nil
end

local events = { click = "click", doubleclick = "double_click", longpress = "long_press" }

-- One step; returns the event bound to the trigger, if any
function M.step(b, level)
	local trigger = M.trigger(b, level)
	return trigger and b[events[trigger]]
end

return M
