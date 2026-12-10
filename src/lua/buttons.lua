-- buttons.lua: the button state machine (click, double click, long press).
--
--   local b = buttons.new { double = 400, long = 600,
--                           click = "Select", double_click = "Back", long_press = "Home" }
--   local event = buttons.step(b, level, now)   -- level 0 = pressed; now in ms
--
-- Time is real time (milliseconds, any start), however often a button is
-- stepped, and the timeouts have no upper limit:
--   * a press or release within DebounceMs of the last one is ignored (it
--     is taken when the level is still there after that time);
--   * without a double click event, a click fires on release. With one, a
--     single click fires on release once the double click timeout has
--     passed since the press, or else when it passes: it has to wait to
--     know that no second click follows;
--   * a long press fires when the button has been held for the long press
--     timeout, if one is bound. If none is, a long hold is just a click;
--   * a second press within the double click timeout makes a double click
--     on its release (unless held past the long press timeout); a third
--     press within the timeouts counts as the second.
--
-- The trigger names are "click", "doubleclick" and "longpress", as in
-- the buttons.*.action settings (minidexed.lua).

local M = {}

M.DebounceMs = 2

local function reset(b)
	b.clicks = 0
	b.fired = false
end
M.reset = reset

-- A button. t: double, long (timeouts in ms), and the event to return for
-- each trigger: click, double_click, long_press (nil: none)
function M.new(t)
	local b = {
		double = t.double, long = t.long,
		click = t.click, double_click = t.double_click, long_press = t.long_press,
		last = 1, changed = -math.huge, start = 0,
	}
	reset(b)
	return b
end

-- One step with the pin level (0: pressed, as a pull-up input) at time now
-- (ms). Returns the trigger ("click", "doubleclick", "longpress") or nil.
function M.trigger(b, level, now)
	if b.clicks > 0 then
		local held = now - b.start
		if b.clicks == 1 and b.last == 1 and held >= b.double then
			reset(b)		-- no second click came
			return "click"
		elseif b.clicks == 1 and b.last == 0 and held >= b.long
		       and b.long_press and not b.fired then
			b.fired = true		-- the release does nothing more
			return "longpress"
		elseif b.clicks == 2 and held >= b.long then
			reset(b)		-- the second press is held too long
			b.fired = b.last == 0
		end
	end

	if now - b.changed < M.DebounceMs then return nil end

	if level == 0 then
		if b.last ~= 0 then		-- pressed
			b.last, b.changed = 0, now
			if b.fired then return nil end
			if b.clicks == 0 then b.start = now end
			if b.clicks < 2 then b.clicks = b.clicks + 1 end
		end
	elseif b.last ~= 1 then			-- released
		b.last, b.changed = 1, now
		if b.fired then
			reset(b)
		elseif b.clicks == 1 and (b.double_click == nil or now - b.start >= b.double) then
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
function M.step(b, level, now)
	local trigger = M.trigger(b, level, now)
	return trigger and b[events[trigger]]
end

return M
