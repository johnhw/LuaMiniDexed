-- tests/host/i2c.lua (i2c.sh runs it): lua/i2c.lua and spi.lua with the
-- natives stubbed: what they send, from strings and tables, and that a
-- string's buffer has room for the 0 that LuaJIT copies after it.
package.path = arg[1] .. "/src/lua/?.lua"
local ffi = require "ffi"

local sent, room
local function take(buf, n)
  local t = {}
  for i = 1, n do t[i] = buf[i - 1] end
  sent, room = table.concat(t, " "), ffi.sizeof(buf)
end
local native = {}
function native.md_i2c_write(_, buf, n) take(buf, n) return n end
function native.md_i2c_write_read(_, buf, n, back, nback) take(buf, n) ffi.fill(back, nback, 7) return nback end
function native.md_spi_transfer(_, clock, mode, buf, back, n)
  take(buf, n)
  ffi.copy(back, buf, n)
  sent = ("%d %d: %s"):format(clock, mode, sent)
  return n
end
package.preload.native = function() return native end
package.preload.config = function()
  local settings = { ["spi.clock_khz"] = 15000, ["spi.mode"] = 0 }
  return { I2CAddresses = { 0x03, 0x77 }, get = function(path) return settings[path] end }
end
local i2c, spi = require "i2c", require "spi"

local failed = 0
local function check(what, got, want)
  if got ~= want then
    failed = failed + 1
    print(("FAILED %s: %s (expected %s)"):format(what, tostring(got), tostring(want)))
  end
end

for _, n in ipairs { 0, 1, 8, 15, 16, 17, 32 } do
  local s, t = ("\5"):rep(n), {}
  for i = 1, n do t[i] = 5 end
  check("string write " .. n, i2c.write(0x20, s), true)
  check("string bytes " .. n, sent, table.concat(t, " "))
  check("string room " .. n, room > n, true)
  check("table write " .. n, i2c.write(0x20, t), true)
  check("table bytes " .. n, sent, table.concat(t, " "))
end
check("write_read", table.concat(i2c.write_read(0x20, "\1\2", 3), " "), "7 7 7")
check("write_read sent", sent, "1 2")
-- (over 4096 bytes: the main loop would wait a second and more)
sent = nil
check("write too long", select(2, i2c.write(0x20, ("x"):rep(4097))), "bad parameter")
check("read too long", select(2, i2c.read(0x20, 65535)), "bad parameter")
check("write_read too long", select(2, i2c.write_read(0x20, "\1", 4097)), "bad parameter")
check("nothing sent", sent, nil)
check("spi string", table.concat(spi.transfer("\1\0\2"), " "), "1 0 2")
check("spi settings", sent, "15000000 0: 1 0 2")
check("spi table", table.concat(spi.transfer({ 9, 8 }, { clock = 5000, mode = 3 }), " "), "9 8")
check("spi options", sent, "5000 3: 9 8")

print(failed == 0 and "i2c: all passed" or ("i2c: %d failed"):format(failed))
os.exit(failed == 0 and 0 or 1)
