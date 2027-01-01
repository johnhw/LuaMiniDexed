-- inputnames.lua: the MIDI devices by names that people know, for the menus: a USB keyboard's own
-- ("Keystation 49"), "MIDI DIN" for the serial input. What the files keep is the device's name as ever
-- ("umidi1", "ttyS1": events.devices()), and a script asks by that.
--
--   inputnames.label(device)     the name shown: M.Width characters at the most. A USB device that does not say
--                                what it is, or has not been plugged in since the start, is "umidi1"; one of
--                                several alike has its number after it ("Keystation 2" is umidi2)
--   inputnames.product(device)   what a USB device calls itself, whole; nil: it does not say, or is no USB device
--   inputnames.seen(product)     whether one of that name is, or was last, at some USB MIDI input

local events = require "events"
local native = require "native"
local ffi = require "ffi"

local M = {}

M.Width = 14                    -- (an LCD's 16, without the arrows)
-- (a number after the name is the second game pad's, the third's)
M.Plain = { ttyS1 = "MIDI DIN", rtp = "Network MIDI", udp = "UDP MIDI", web = "Browser", ble = "Bluetooth", ukbd = "PC keyboard",
            upad = "Game pad" }

-- What a USB device calls itself, in letters that every display has: "" if it does not
local function product(id)
  local text = ffi.string(native.md_ev_device_product(id))
  text = text:gsub("[^\32-\126]+", " "):gsub(" +", " ")
  return text:sub(1, M.Width + 1):match("^ ?(.-) ?$"):sub(1, M.Width):match("^(.-) ?$")
end

-- (asked with each learnt CC, so without garbage: what each device says is looked at once a second)
local products, there, looked = {}, {}, -math.huge
local function look()
  local now = native.md_clock_us()
  if now - looked < 1e6 then return end
  looked = now
  for k in pairs(products) do products[k] = nil end
  for k in pairs(there) do there[k] = nil end
  for i, name in ipairs(events.devices()) do
    local text = name:find("^umidi") and ffi.string(native.md_ev_device_product(i - 1)) or ""
    if text ~= "" then products[name], there[text] = text, true end
  end
end
function M.product(device)
  look()
  return products[device]
end
function M.seen(text)
  look()
  return there[text] == true
end
function M.look_again() looked = -math.huge end         -- (tests)

-- (cut between words where it can be: "Keystation 4 1" would be a keyboard with four keys)
local function numbered(name, n)
  local number = " " .. n
  local room = M.Width - #number
  if #name > room then
    local words = name:sub(1, room + 1):match("^(.+) ")
    name = words and #words >= 4 and words or name:sub(1, room)
  end
  return name .. number
end

function M.label(device)
  if M.Plain[device] then return M.Plain[device] end
  local kind, n = device:match("^(%a+)(%d+)$")
  if M.Plain[kind] then return n == "1" and M.Plain[kind] or numbered(M.Plain[kind], n) end
  if kind ~= "umidi" then return device end
  local own, same = "", 0
  local names = events.devices()
  for i, name in ipairs(names) do
    if name == device then own = product(i - 1) end
  end
  if own == "" then return device end
  for i, name in ipairs(names) do
    if name:find("^umidi") and product(i - 1) == own then same = same + 1 end
  end
  return same > 1 and numbered(own, n) or own
end

return M
