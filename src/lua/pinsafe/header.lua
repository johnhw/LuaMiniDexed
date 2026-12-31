-- header.lua: the Pi's 40-pin header: which pin of it each GPIO is on, and
-- a picture of it in text, for pinsafe's report.
--
--   header.pin_of[gpio]     its pin on the header (1..40)
--   header.gpio_at[pin]     the GPIO at a pin, nil for a supply or ground
--   header.supply[pin]      "3.3V", "5V" or "ground" at a pin, else nil
--   header.Ground           where a ground wire may go, in words
--   header.DAC              the GPIOs of an I2S DAC's wires: { bck, lck, din }, the
--                           bit clock, the word clock and the data
--   header.name(gpio)       "GPIO 5 (pin 29)": what a pin is called to a user,
--                           who counts one way or the other
--   header.names(gpios)     several: "GPIO 5 (pin 29) and GPIO 6 (pin 31)"
--   header.neighbours(gpio) the GPIOs at the pins that touch its own (beside
--                           and across: where a wire one off ends up)
--   header.picture(what)    the header drawn, a line for each row of two pins:
--                           a table of lines. what(gpio): a few words on it
--
-- (All of it is data: no natives, so that the host tests load it.)

local M = {}

-- The header's pins, 1 to 40: a GPIO's number, or what else is there
local Layout = {
  "3.3V", "5V", 2, "5V", 3, "ground", 4, 14, "ground", 15,
  17, 18, 27, "ground", 22, 23, "3.3V", 24, 10, "ground",
  9, 25, 11, 8, "ground", 7, 0, 1, 5, "ground",
  6, 12, 13, "ground", 19, 16, 26, 20, "ground", 21,
}

M.DAC = { bck = 18, lck = 19, din = 21 }
M.Ground = "ground (pin 6, 9 or 14, say)"

M.pin_of, M.gpio_at, M.supply = {}, {}, {}
for pin, what in ipairs(Layout) do
  if type(what) == "number" then
    M.pin_of[what], M.gpio_at[pin] = pin, what
  else
    M.supply[pin] = what
  end
end

function M.name(gpio)
  return ("GPIO %d (pin %s)"):format(gpio, tostring(M.pin_of[gpio] or "?"))
end

function M.names(gpios)
  local out = {}
  for i, g in ipairs(gpios) do out[i] = M.name(g) end
  if #out < 2 then return out[1] or "" end
  return table.concat(out, ", ", 1, #out - 1) .. " and " .. out[#out]
end

function M.neighbours(gpio)
  local pin, out = M.pin_of[gpio], {}
  if not pin then return out end
  for _, p in ipairs { pin - 2, pin + 2, pin % 2 == 1 and pin + 1 or pin - 1 } do
    if M.gpio_at[p] then out[#out + 1] = M.gpio_at[p] end
  end
  return out
end

function M.picture(what)
  local function at(pin)
    local gpio = M.gpio_at[pin]
    if not gpio then return M.supply[pin], "" end
    return ("GPIO %d"):format(gpio), what(gpio) or ""
  end
  local lines = {}
  for pin = 1, 39, 2 do
    local left, left_what = at(pin)
    local right, right_what = at(pin + 1)
    lines[#lines + 1] = (("%32s  %7s %2d | %-2d %-7s  %s"):format(left_what:sub(1, 32), left, pin,
      pin + 1, right, right_what:sub(1, 32)):gsub("%s+$", ""))
  end
  return lines
end

return M
