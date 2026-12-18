-- spi.lua: SPI devices for scripts (an ADC such as an MCP3008 for knobs,
-- shift registers for LEDs or buttons, a DAC for control voltages).
--
--   spi.transfer(bytes [, opts])   sends bytes and returns what came back
--                                  at the same time (a table of as many),
--                                  or nil and an error
--   opts.cs       chip select: 0 (CE0, GPIO 8; the default), 1 (CE1, GPIO
--                 7) or "none" (drive a GPIO pin yourself: gpio.write)
--   opts.clock    Hz, 4000 to 125000000 (default the spi.clock_khz
--                 setting's); a transfer may take at most a second
--   opts.mode     0-3 (default the spi.mode setting's)
--
-- bytes: a table of numbers 0-255 or a string. The bus is the spi.bus
-- setting's (0: GPIO 10 MOSI, 9 MISO, 11 SCLK); without it there is no SPI
-- bus ("no SPI bus": set spi.bus = 0 in minidexed.lua). An ST7789 display
-- shares it on its own chip select. Each call waits for its transfer, in
-- the main loop: keep them short.

local ffi = require "ffi"
local native = require "native"
local config = require "config"

local M = {}

local ChipSelects = { [0] = 0, [1] = 1, none = 2 }

function M.transfer(bytes, opts)
  opts = opts or {}
  local cs = ChipSelects[opts.cs == nil and 0 or opts.cs]
  if not cs then return nil, "cs: 0, 1 or \"none\"" end
  local spi = config.current and config.current.spi or {}
  local clock = opts.clock or (spi.clock_khz or 15000) * 1000
  local mode = opts.mode or spi.mode or 0
  local n = #bytes
  if n < 1 then return nil, "nothing to send" end
  local out = ffi.new("uint8_t[?]", n)
  for i = 1, n do
    out[i - 1] = type(bytes) == "string" and bytes:byte(i) or bytes[i]
  end
  local back = ffi.new("uint8_t[?]", n)
  local r = native.md_spi_transfer(cs, clock, mode, out, back, n)
  if r == -7 then return nil, "no SPI bus" end
  if r == -1 then return nil, "bad parameter (clock, mode, or too long a transfer)" end
  if r ~= n then return nil, ("error %d"):format(r) end
  local t = {}
  for i = 1, n do t[i] = back[i - 1] end
  return t
end

return M
