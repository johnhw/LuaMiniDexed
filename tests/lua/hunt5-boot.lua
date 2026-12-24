-- hunt5-boot.lua: what the bug hunt of 24 December 2026 found at the boot, where it can
-- be seen in QEMU (the rest: tests/host/bootguard, safeboot, net, freplace).

local native = require "native"
local ffi = require "ffi"
local hash = require "tests.hash"

local M = {}

function M.run(log)
  local h, failed = hash.new(), 0
  local function check(name, got, want)
    h:add(name):add(tostring(got))
    if got ~= want then
      failed = failed + 1
      log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
    end
  end

  -- An ST7789 so slow that its first clear outlasts the hardware watchdog (BOOT-5)
  local spec = ffi.new("md_display_spec")
  spec.kind, spec.columns, spec.rows = ffi.C.MD_DISPLAY_ST7789, 15, 2
  spec.dc, spec.width, spec.height, spec.spi_khz = 9, 240, 240, 15
  check("an SPI clock of 15 kHz refused", native.md_display_open(spec), -3)

  -- A recording that would leave Lua no memory (BOOT-7): a reserve of 1 MB is held to 64
  check("a recording of hours", native.md_record_alloc(100000, 1) > 0, true)
  check("the memory left", native.md_heap_free() >= 60 * 1024, true)
  local t = {}
  for i = 1, 40 do t[i] = ffi.new("uint8_t[?]", 200000 + i * 1000) end
  check("Lua has some still", #t, 40)

  log("hash " .. h:hex())
  return failed == 0
end

return M
