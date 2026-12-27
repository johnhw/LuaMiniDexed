-- i2c.lua: I2C devices for scripts (an ADC for knobs and faders, a port
-- expander for buttons and LEDs, an LED driver, a sensor).
--
--   i2c.write(address, bytes)          true, or nil and an error
--   i2c.read(address, n)               n bytes (a table), or nil and an error
--   i2c.write_read(address, bytes, n)  writes (a register number, say),
--                                      then reads n bytes after a repeated
--                                      start: a table, or nil and an error.
--                                      (On a Pi 5 a stop, not a repeated
--                                      start, comes between: most devices
--                                      take either)
--   i2c.scan()                         the addresses that answer (a table)
--   i2c.buffer(bytes), i2c.bytes_of(buf, n)   bytes as a C buffer and its
--                                      length, and back (spi.lua's too)
--
-- bytes: a table of numbers 0-255 or a string. Addresses are 7-bit
-- (config.I2CAddresses: 0x03-0x77). The bus is the Pi's I2C bus (GPIO 2 SDA, 3 SCL) at 400 kHz,
-- shared with an I2C display and the DAC: choose other addresses. Each call
-- waits for its transfer, in the main loop (about 25 us a byte): keep them
-- short, a few bytes every few ms (sched.every), not hundreds at once. Over 4096
-- bytes is a "bad parameter".
-- Errors: "no answer" (no device there, or it refused), "bad parameter",
-- "timeout": the transfer took too long (a device holding the clock low, a
-- short: the bus is stuck). A transfer gives up after 20 ms or so, and for
-- a second after that every one to the same address fails at once, so the
-- main loop (the menus, MIDI) slows down but goes on; the sound is made on
-- other cores and does not wait.

local ffi = require "ffi"
local native = require "native"
local config = require "config"

local M = {}

local Stuck, NoBus = -5, -7     -- (the errors that end a scan)
M.Errors = { [-1] = "bad parameter", [-2] = "no answer", [-3] = "clock stretch timeout",
       [-4] = "data left", [Stuck] = "timeout (bus stuck)", [-6] = "bus busy", [NoBus] = "no I2C bus" }

local Most = 4096       -- bytes a transfer, as C++ has it: the main loop waits for each (0.1 s of them)

local function err(code)
  return nil, M.Errors[code] or ("error %d"):format(code)
end

-- bytes (a table or a string) as a C buffer, and its length
function M.buffer(bytes)
  local n = #bytes
  local buf = ffi.new("uint8_t[?]", n + 1)      -- (+ 1: ffi.copy ends a string with a 0)
  if type(bytes) == "string" then
    ffi.copy(buf, bytes)
  else
    for i = 1, n do buf[i - 1] = bytes[i] end
  end
  return buf, n
end

-- n bytes of a C buffer as a table
function M.bytes_of(buf, n)
  local t = {}
  for i = 1, n do t[i] = buf[i - 1] end
  return t
end

local function valid(address)
  local range = config.I2CAddresses
  return type(address) == "number" and address % 1 == 0
         and address >= range[1] and address <= range[2]
end

function M.write(address, bytes)
  if not valid(address) or #bytes > Most then return err(-1) end
  local buf, n = M.buffer(bytes)
  local r = native.md_i2c_write(address, buf, n)
  if r < 0 then return err(r) end
  if r ~= n then return err(-4) end
  return true
end

function M.read(address, n)
  if not valid(address) or type(n) ~= "number" or n < 1 or n > Most then return err(-1) end
  local buf = ffi.new("uint8_t[?]", n)
  local r = native.md_i2c_read(address, buf, n)
  if r < 0 then return err(r) end
  if r ~= n then return err(-4) end
  return M.bytes_of(buf, n)
end

function M.write_read(address, bytes, n)
  if not valid(address) or type(n) ~= "number" or n < 1 or n > Most or #bytes > Most then
    return err(-1)
  end
  local out, nout = M.buffer(bytes)
  local buf = ffi.new("uint8_t[?]", n)
  local r = native.md_i2c_write_read(address, out, nout, buf, n)
  if r < 0 then return err(r) end
  if r ~= n then return err(-4) end
  return M.bytes_of(buf, n)
end

-- A one-byte read of each address: what answers, and an error if the scan
-- stopped (a stuck bus). (Reading may start a conversion in a device, or
-- the like; as i2cdetect -r does.)
function M.scan()
  local found = {}
  local buf = ffi.new("uint8_t[1]")
  for address = config.I2CAddresses[1], config.I2CAddresses[2] do
    local r = native.md_i2c_read(address, buf, 1)
    if r == NoBus or r == Stuck then return found, M.Errors[r] end
    if r == 1 then found[#found + 1] = address end
    native.md_watchdog_kick()
  end
  return found
end

return M
