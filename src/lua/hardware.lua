-- hardware.lua: whether the controls, the display and the DAC are there.
-- Each gives true (there), false (set up, but not found or not yet heard
-- from) or nil (none set up, or one that cannot be asked), and a few words
-- on why:
--
--   hardware.encoder(slot)   controls.encoders[slot] (1: the menu's): true
--                            once a detent or its switch has come from it.
--                            An encoder sends nothing until it is used, so
--                            false is "not yet", not "absent"
--   hardware.display()       display.type's device on I2C (an HD44780's
--                            backpack, hd44780.i2c_address; an SSD1306)
--                            answers: asked at most every M.DisplayMs. An
--                            HD44780 on GPIO pins, or an ST7789 on SPI, is
--                            only written to: nil, "not readable"
--   hardware.dac()           sound.device "i2s": a DAC answered on I2C as
--                            the sound started (a PCM512x or WM8960, set up
--                            by Circle). I2S itself only sends, so a DAC
--                            with no I2C (a PCM5102A) is not seen: false,
--                            "no answer on I2C"
--   hardware.usb(kind)       a USB device of that kind plugged in and
--                            found: "midi" (umidi1, ...), "keyboard"
--                            (ukbd1, ...), "gamepad" (upad1, ...) or "storage" (a drive: umsd1, ...): true,
--                            and how many; false, 0 if none
--
-- (The screen's dashboard shows them: examples/scripts/hdmilayout.lua.)
--
-- And the board itself, read once:
--
--   hardware.serial          its serial number, 16 hex digits (the
--                            firmware's, set at the factory:
--                            "10000000a1b2c3d4"); nil if unknown (QEMU)
--   hardware.serial8         its last 8 digits (what differs between
--                            boards), or nil
--   hardware.animal          its animal (animals.lua: "Llama"), or nil:
--                            its name on the network if another unit has
--                            the hostname (net.lua)
--   hardware.name()          this Pi's name: unit.name if set, else its
--                            animal in lower case ("llama"), else
--                            "minidexed" (QEMU): recordings' folders
--   hardware.clean(name)     a name as a file or DNS name takes it: letters,
--                            digits and "-"
--   hardware.session         this boot's session: 16 hex digits drawn from
--                            the hardware's random numbers (kept across a
--                            Lua reset, new at each boot)
--   hardware.session_name    the session's two words (words.lua: 22 of its
--                            bits): "acre-ruby"

local ffi = require "ffi"
local native = require "native"
local animals = require "animals"
local words = require "words"
local config = require "config"
local i2c = require "i2c"
local ui = require "ui"
local sched = require "sched"

local M = {}

do
  local buf = ffi.new("char[17]")
  if native.md_board_serial(buf, 17) == 16 then
    M.serial = ffi.string(buf, 16)
    M.serial8 = M.serial:sub(9)
    M.animal = animals.of(M.serial8)
  end
  if native.md_session_id(buf, 17) == 16 then
    M.session = ffi.string(buf, 16)
    M.session_name = words.of(tonumber(M.session:sub(-6), 16) % 4194304, 2)
  end
end

function M.clean(name)
  return (tostring(name):gsub("[^%w%-]", "-"):gsub("^%-+", ""):gsub("%-+$", ""))
end

function M.name()
  local given = config.get("unit.name")
  if given and given ~= "" and M.clean(given) ~= "" then return M.clean(given) end
  if M.animal then return M.animal:lower() end
  return "minidexed"
end

M.DisplayMs = 3000              -- the display asked again after this

function M.encoder(slot)
  local seen = ui.encoder_seen(slot)
  if seen == nil then return nil, "none set up" end
  return seen, seen and "used" or "nothing from it yet"
end

-- The display's I2C address and how to ask it, or nil and why not
local function display_probe()
  local kind = config.get("display.type")
  if kind == "ssd1306" then
    -- a NOP command (0xE3, after its control byte): changes nothing
    return config.get("ssd1306.i2c_address"), function(a) return i2c.write(a, { 0x80, 0xE3 }) end
  elseif kind == "hd44780" then
    local address = config.get("hd44780.i2c_address")
    if not address then return nil, "on GPIO pins: not readable" end
    -- the backpack's port read (a write would change its pins: the LCD's)
    return address, function(a) return i2c.read(a, 1) end
  elseif kind == "st7789" then
    return nil, "on SPI: not readable"
  end
  return nil, "none set up"
end

local asked, answer, why = nil, nil, nil       -- (the last asking: sched.now)
function M.display()
  local now = sched.now()
  if asked and now - asked < M.DisplayMs * 1000 then return answer, why end
  asked = now
  local address, probe = display_probe()
  if not address then
    answer, why = nil, probe
  else
    local ok, err = probe(address)
    answer = ok ~= nil
    why = answer and ("I2C 0x%02X"):format(address) or ("I2C 0x%02X: %s"):format(address, err)
  end
  return answer, why
end

function M.dac()
  local d = native.md_audio_dac()
  if d < 0 then return nil, "not I2S" end
  if d == 0 then return false, "no answer on I2C" end
  return true, "on I2C"
end

M.USBPrefixes = { midi = "umidi", keyboard = "ukbd", gamepad = "upad", storage = "umsd" }
M.USBMost = 8                   -- (numbers asked for, from 1)

function M.usb(kind)
  local prefix = M.USBPrefixes[kind]
  if not prefix then return nil, "not a kind of USB device: " .. tostring(kind) end
  local n = 0
  for i = 1, M.USBMost do
    if native.md_device_present(prefix .. i) ~= 0 then n = n + 1 end
  end
  return n > 0, n
end

return M
