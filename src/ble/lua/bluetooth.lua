-- bluetooth.lua: MIDI over Bluetooth Low Energy (bluetooth.midi), in a kernel made with BLE=1 only.
--
-- C++ runs the chip and the radio (ble/bluetooth.h, notes/ble.md). Here: when it starts, which firmware it gets, and
-- what is said of it, in the log, in the menu's Problems, and by the console's stats and bluetooth. What fails stays off:
-- nothing is tried again before the next start, or "bluetooth on".
--
--   bluetooth.start(cfg)     the boot: starts it M.StartMs later, if the setting is on
--   bluetooth.begin(steps)   now; steps: 1 only asks the chip what it is, 2 gives it its firmware too, 3 (nil) all.
--                            Returns true, or nil and why not
--   bluetooth.stop()         silent
--   bluetooth.state()        its state's name (M.States) and the native's struct (md_ble_info)
--   bluetooth.lines()        the same as lines of text
--   bluetooth.goodbye()      before a restart of the Pi: a last word to the chip (card.lua)
--   bluetooth.console(c)     its command, for the table c of the console's

local ffi = require "ffi"
local config = require "config"
local fault = require "fault"
local log = require("util").logger "bluetooth"
local native = require "native"
local sched = require("sched").own

local M = {}

M.StartMs = 5000                -- after the boot's end: Wi-Fi and USB come first
M.WatchMs = 250
M.Firmware = "SD:/firmware/%s.hcd"
M.Piece = 8192                  -- bytes of it read at a time: the notes wait for each
M.ConfigTxt = "SD:/config.txt"

-- The chips by the number they give (the LMP's subversion; Linux's btbcm.c has the same), and so their files
M.Chips = {
  [0x6119] = "BCM4345C0",       -- Pi 3 A+, 3 B+, 4
  [0x6606] = "BCM4345C5",       -- Pi 400
  [0x2209] = "BCM43430A1",      -- Pi 3 B, some Zero 2 W
  [0x410c] = "BCM43430B0",      -- other Zero 2 W
}

M.States = { [0] = "off", "asking", "firmware", "loading", "advertising", "connected", "stopped" }

local info = ffi.new "md_ble_info"
local was, watch, reader = "off", nil, nil

function M.state()
  native.md_ble_state(info)
  return M.States[info.state], info
end

-- Reads the firmware a piece a pass, and hands it over
local function load(path)
  local file, pieces = io.open(path, "rb"), {}
  if not file then
    native.md_ble_stop(("no %s on the card (docs/configuring.md says where to get it)"):format(path))
    return
  end
  reader = sched.every(M.WatchMs / 10, function()
    local piece = file:read(M.Piece)
    if piece and M.state() == "firmware" then
      pieces[#pieces + 1] = piece
      return
    end
    file:close()
    sched.cancel(reader)
    reader = nil
    local all = table.concat(pieces)
    if M.state() == "firmware" and native.md_ble_firmware(all, #all) == 0 then
      native.md_ble_stop(path .. " is no firmware of this chip's kind, or not whole")
    end
  end)
end

-- What is new since the last look
function M.look()
  local now = M.state()
  if now == was then return end
  local before = was
  was = now
  if now == "firmware" then
    local chip = M.Chips[info.subversion]
    log("the chip: %s, Bluetooth HCI %d, subversion %04x", ffi.string(info.chip), info.version, info.subversion)
    if chip then
      load(M.Firmware:format(chip))
    else
      native.md_ble_stop(("a chip that is not known here (subversion %04x)"):format(info.subversion))
    end
  elseif now == "advertising" and before ~= "connected" then
    log("to be found as %s", M.name())
  elseif now == "advertising" then
    log("nobody is connected any more")
  elseif now == "connected" then
    log("connected (MIDI device ble)")
  elseif now == "stopped" then
    sched.cancel(watch)
    watch = nil
    local why = ffi.string(info.why)
    if why ~= "" then fault.warn("bluetooth", why) else log("off") end
  end
end

function M.name() return require("net").name() end

-- Whether config.txt holds the core's clock still, by which the chip's serial line goes (true if it cannot be read)
local function clock_held()
  local file = io.open(M.ConfigTxt, "rb")
  local text = file and "\n" .. (file:read("*a") or "")
  if file then file:close() end
  return not text or text:find("\n%s*enable_uart%s*=%s*1") ~= nil
end

local function follow()
  was = "off"
  watch = watch or sched.every(M.WatchMs, M.look)
end

function M.begin(steps)
  if not config.has("network") then return nil, "this boot's mode has none" end
  if not clock_held() then return nil, "enable_uart=1 is missing in config.txt (docs/configuring.md)" end
  if native.md_ble_start(M.name(), steps or 3) == 0 then
    return nil, "it runs already, or cannot before the next start of the Pi"
  end
  follow()
  return true
end

function M.stop() native.md_ble_stop("") end

function M.start(cfg)
  local now = M.state()
  if now ~= "off" and now ~= "stopped" then             -- (Lua was reset: it went on)
    follow()
  elseif cfg.bluetooth.midi and now == "off" then
    sched.after(M.StartMs, function()
      local ok, why = M.begin()
      if not ok then fault.warn("bluetooth", why) end
    end)
  end
end

function M.goodbye() native.md_ble_goodbye() end

local Gaps = { "under 5", "to 10", "to 15", "to 20", "to 30", "to 50", "to 100", "longer" }

function M.lines()
  local name = M.state()
  local why = ffi.string(info.why)
  local t = { name .. (why ~= "" and ": " .. why or name == "off" and " (bluetooth.midi)" or "") }
  if info.version ~= 0 then
    local a = info.address
    t[2] = ("chip %s, subversion %04x, HCI %d, address %02x:%02x:%02x:%02x:%02x:%02x; core clock %d kHz"):format(
      ffi.string(info.chip), info.subversion, info.version, a[5], a[4], a[3], a[2], a[1], a[0], info.clock)
    t[3] = ("%d interrupts, bytes lost %d times, longest pass %d us (its waits too)"):format(info.interrupts, info.lost, info.worst)
  end
  if info.links ~= 0 then
    local gaps = {}
    for i, text in ipairs(Gaps) do gaps[i] = ("%s %d"):format(text, info.gaps[i - 1]) end
    t[#t + 1] = ("connected %d times, interval %d us; packets: %d came (%d bytes), %d sent"):format(info.links,
      info.interval, info.received, info.bytes, info.sent)
    t[#t + 1] = "ms between packets: " .. table.concat(gaps, ", ")
  end
  return t
end

local function say()
  for _, line in ipairs(M.lines()) do log("%s", line) end
end

function M.console(commands)
  local Steps = { ask = 1, load = 2, on = 3 }
  commands.bluetooth = { function(args)
    if args[1] == "off" then M.stop()
    elseif Steps[args[1]] then return M.begin(Steps[args[1]])
    else say() end
  end, "[on|off|ask|load]",
     "BLE MIDI (bluetooth.midi): what it does, for a report; on or off now; only ask the chip what it is, or give it its firmware too" }
  local stats = commands.stats[1]
  commands.stats[1] = function(...)
    stats(...)
    if M.state() ~= "off" then say() end
  end
end

return M
