-- buttons.lua: the button state machine (click, double click, long press,
-- hold).
--
--   local b = buttons.new { double = 400, long = 600, hold_time = 120000,
--                           click = "select", double_click = "home",
--                           long_press = "back", hold = "reboot" }
--   local action = buttons.step(b, level, now)   -- level 0 = pressed; now in ms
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
--     press within the timeouts counts as the second;
--   * a hold fires when the button has been held for hold_time, if one is
--     bound, whatever else it fired (a long press first, say). A button
--     held when it is made (M.held) has to be released first;
--   * press and release fire at once, whatever else the press makes (a
--     pedal or a momentary switch: press = "set:sustain=127", release =
--     "set:sustain=0").
--
-- The triggers are named as the fields that bind them: "click",
-- "double_click", "long_press", "hold", "press" and "release".

local M = {}

M.Triggers = { "click", "double_click", "long_press", "hold", "press", "release" }
M.DebounceMs = 10            -- (a cheap encoder's switch bounces for some ms: at 2, a click was a double click)

local function reset(b)
  b.clicks = 0
  b.fired = false
end

-- A button. t: double, long, hold_time (timeouts in ms), and what to
-- return for each trigger: click, double_click, long_press, hold (nil:
-- none)
function M.new(t)
  local b = {
    double = t.double, long = t.long, hold_time = t.hold_time or math.huge,
    click = t.click, double_click = t.double_click, long_press = t.long_press,
    hold = t.hold, press = t.press, release = t.release,
    last = 1, changed = -math.huge, start = 0,
    down = 0, hold_done = true, -- the last press: its time, hold fired
    stale = false,                      -- held since it was made
  }
  reset(b)
  return b
end

-- The button is held already (as it is made): nothing until it is released
function M.held(b)
  b.last, b.fired, b.stale = 0, true, true
end

-- b goes on from where the button was (one it takes the place of) is
function M.carry(b, was)
  b.last, b.changed, b.start, b.clicks, b.fired = was.last, was.changed, was.start, was.clicks, was.fired
  b.down, b.hold_done, b.stale = was.down, was.hold_done, was.stale
end

-- Pressed now (not held since it was made)
function M.pressed(b)
  return b.last == 0 and not b.stale
end

-- This press fires nothing more (it was used for something else)
function M.cancel(b)
  reset(b)
  b.fired = b.last == 0
  b.hold_done = true
end

-- One step with the pin level (0: pressed, as a pull-up input) at time now
-- (ms). Returns the trigger ("click", "double_click", "long_press",
-- "hold", "press", "release") or nil; a release that clicks returns
-- "release" second.
function M.trigger(b, level, now)
  if not b.hold_done and b.last == 0 and now - b.down >= b.hold_time then
    b.hold_done = true          -- once a press
    if b.hold then return "hold" end
  end
  if b.clicks > 0 then
    local held = now - b.start
    if b.clicks == 1 and b.last == 1 and held >= b.double then
      reset(b)          -- no second click came
      return "click"
    elseif b.clicks == 1 and b.last == 0 and held >= b.long
           and b.long_press and not b.fired then
      b.fired = true            -- the release does nothing more
      return "long_press"
    elseif b.clicks == 2 and b.last == 0 and now - b.down >= b.long then
      reset(b)          -- the second press is held too long (timed
      b.fired = true            -- from it, not from the first)
    end
  end

  if now - b.changed < M.DebounceMs then return nil end

  if level == 0 then
    if b.last ~= 0 then         -- pressed
      b.last, b.changed, b.down, b.hold_done = 0, now, now, false
      if not b.fired then               -- (else this press counts for nothing more)
        if b.clicks == 0 then b.start = now end
        if b.clicks < 2 then b.clicks = b.clicks + 1 end
      end
      return "press"
    end
  elseif b.last ~= 1 then                       -- released
    local stale = b.stale
    b.last, b.changed, b.stale = 1, now, false
    if stale then               -- (held since it was made: its press never
      reset(b)                  -- fired, so neither does its release, UI-6)
      return nil
    end
    if b.fired then
      reset(b)
    elseif b.clicks == 1 and (b.double_click == nil or now - b.start >= b.double) then
      reset(b)
      return "click", "release"
    elseif b.clicks == 2 then
      reset(b)
      return "double_click", "release"
    end
    return "release"
  end
  return nil
end

-- One step; returns what is bound to the triggers, if anything (two: a
-- release that clicks)
function M.step(b, level, now)
  local t1, t2 = M.trigger(b, level, now)
  local a1, a2 = t1 and b[t1], t2 and b[t2]
  if a1 then return a1, a2 end
  return a2
end

return M
