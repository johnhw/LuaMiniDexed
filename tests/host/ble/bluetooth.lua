-- See ble-test.sh. src/ble/lua/bluetooth.lua with the natives stubbed: which firmware the chip gets, what is said, and
-- that nothing is tried again. Argument: the repository.
package.path = arg[1] .. "/src/ble/lua/?.lua"
local ffi = require "ffi"
local api = io.open(arg[1] .. "/src/ble/bleapi.h"):read("*a")
ffi.cdef((api:match("#define BLE_TYPES(.-md_ble_info;)"):gsub("\\\n", "\n")))

local States = { off = 0, asking = 1, firmware = 2, loading = 3, advertising = 4, connected = 5, stopped = 6 }
local chip, said, given, tasks, files, starts, takes, network
local native = {
  md_ble_state = function(p) ffi.copy(p, chip, ffi.sizeof(chip)) end,
  md_ble_start = function(name, steps)
    starts[#starts + 1] = name .. steps
    chip.state = States.asking
    return 1
  end,
  md_ble_firmware = function(data, n) given = data:sub(1, n) if takes then chip.state = States.loading end return takes and 1 or 0 end,
  md_ble_stop = function(why) chip.why, chip.state = why, States.stopped end,
  md_ble_goodbye = function() end,
}
package.preload.native = function() return native end
package.preload.config = function() return { has = function() return network end } end
package.preload.net = function() return { name = function() return "Lama" end } end
package.preload.fault = function() return { warn = function(_, text) said[#said + 1] = "! " .. text end } end
package.preload.util = function()
  return { logger = function() return function(f, ...) said[#said + 1] = f:format(...) end end }
end
package.preload.sched = function()
  local function add(_, fn) local t = { fn = fn } tasks[#tasks + 1] = t return t end
  return { own = { every = add, after = function(ms, fn) local t t = add(ms, function() t.off = true fn() end) return t end,
                   cancel = function(t) t.off = true end } }
end
local real = io.open
io.open = function(path)  -- lualint: globals io.open (the card made up)
  local text = files[path]
  if not text then return nil end
  local at = 0
  return { close = function() end, read = function(_, n)
    if n == "*a" then return text end
    local s = text:sub(at + 1, at + n)
    at = at + n
    return s ~= "" and s or nil
  end }
end

local failed = 0
local function check(what, ok, seen)
  if not ok then failed = failed + 1 real("/dev/stdout", "w"):write("FAILED: ", what, " (", tostring(seen or table.concat(said, " | ")), ")\n") end
end
local function pass(n)
  for _ = 1, n or 1 do
    for _, t in ipairs({ unpack(tasks) }) do if not t.off then t.fn() end end
  end
end
local function fresh()
  package.loaded.bluetooth = nil
  chip, said, given, tasks, starts, takes, network = ffi.new "md_ble_info", {}, nil, {}, {}, true, true
  chip.subversion = 0x6119
  files = { ["SD:/config.txt"] = "[pi4]\nenable_uart=1\n", ["SD:/firmware/BCM4345C0.hcd"] = ("x"):rep(20000) }
  return require "bluetooth"
end
local On, Off = { bluetooth = { midi = true } }, { bluetooth = { midi = false } }
local function running() local n = 0 for _, t in ipairs(tasks) do if not t.off then n = n + 1 end end return n end

local b = fresh()
b.start(Off)
check("off is off", #starts == 0 and running() == 0 and b.lines()[1] == "off (bluetooth.midi)")

b = fresh()
b.start(On)
check("not at once", #starts == 0)
pass()
check("started, by the host's name", starts[1] == "Lama3", starts[1])
chip.state = States.firmware
pass(6)
check("its firmware, whole", given == files["SD:/firmware/BCM4345C0.hcd"], given and #given)
chip.state = States.advertising pass()
check("advertising", said[#said]:find("Lama", 1, true))
chip.state = States.connected pass()
chip.state = States.advertising pass()
check("connected and gone", said[#said - 1]:find("^connected") and said[#said]:find("^nobody"))
chip.why, chip.state = "it broke", States.stopped
pass(20)
check("a fault: said once, and nothing tried again", said[#said] == "! it broke" and #starts == 1 and running() == 0)
check("in the lines", b.lines()[1] == "stopped: it broke", b.lines()[1])

for what, case in pairs({
  ["no firmware"] = { "SD:/firmware/BCM4345C0.hcd on the card", function() files["SD:/firmware/BCM4345C0.hcd"] = nil end },
  ["a file that is none"] = { "is no firmware", function() takes = false end },
  ["a chip not known"] = { "not known here", function() chip.subversion = 0x1234 end },
}) do
  b = fresh()
  case[2]()
  b.start(On)
  pass()
  chip.state = States.firmware
  pass(12)
  check(what, #said > 0 and said[#said]:find("^! ") and said[#said]:find(case[1], 1, true) and running() == 0)
end

for what, case in pairs({
  ["enable_uart missing"] = { "enable_uart=1", function() files["SD:/config.txt"] = "#enable_uart=1\nenable_uart=0\n" end },
  ["a mode without the network"] = { "mode", function() network = false end },
}) do
  b = fresh()
  case[2]()
  b.start(On)
  pass(10)
  check(what, #starts == 0 and said[1] and said[1]:find(case[1], 1, true) and running() == 0)
end

b = fresh()
chip.state = States.connected
b.start(On)
pass(3)
check("Lua reset meanwhile: it goes on", #starts == 0 and said[1]:find("^connected") and running() == 1)

local c = { stats = { function() said[#said + 1] = "stats" end } }
b.console(c)
c.stats[1]()
check("stats", said[#said]:find("^stats") == nil and #said > 2)
check("the command", select(2, c.bluetooth[1]({ "off" })) == nil and chip.state == States.stopped)
real("/dev/stdout", "w"):write(failed == 0 and "bluetooth.lua: ok\n" or failed .. " FAILED\n")
os.exit(failed == 0 and 0 or 1)
