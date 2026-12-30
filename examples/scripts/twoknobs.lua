-- twoknobs.lua: two encoders for the menus, one to move and one to change.
--
--   * "knob_move" (the first encoder's turn): moves the highlight through
--     the items of the list shown. On a value's screen it moves to the next
--     or previous item and shows its value at once, so turning it walks
--     through the values of a menu (Cutoff, Resonance, ...); items that
--     open a menu are highlighted on the way, not opened, as the Back row
--     that ends a list is.
--   * "knob_value" (the second encoder's turn): changes the value shown.
--     On a list it opens the highlighted item if that is a value, so it
--     changes as soon as it is turned; it does nothing on a submenu or
--     on Back.
--
-- The switches keep their usual actions: select, back, home.
--
--   controls.encoders = {
--     { clock = 10, data = 9, switch = 11, turn = "knob_move",
--       click = "select", double_click = "home", long_press = "back" },
--     { clock = 17, data = 27, switch = 22, turn = "knob_value",
--       click = "back" },
--   }
--
-- (an HD44780 uses pins 17 and 22: pick free pins for your display)

local actions = require "actions"
local menu = require "menu"

-- One menu event a step: up clockwise, down counterclockwise
local function step(steps)
  steps = steps or 1
  for _ = 1, math.abs(steps) do menu.event(steps > 0 and "up" or "down") end
end

-- Whether the highlighted item is a value: no menu, nor the Back row
local function on_value()
  local item = menu.current()
  return item and not item.menu and not menu.list().on_back
end

actions.register("knob_move", function(_, steps)
  local _, editing = menu.current()
  if editing then menu.event("back") end
  step(steps)
  if editing and on_value() then menu.event("select") end
end)

actions.register("knob_value", function(_, steps)
  local _, editing = menu.current()
  if not editing then
    if not on_value() then return end
    menu.event("select")
  end
  step(steps)
end)
