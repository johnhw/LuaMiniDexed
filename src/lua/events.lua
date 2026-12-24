-- events.lua: drains the input event queue (src/lua_support/luaapi.cpp)
-- and passes each event to the modules that take it: MIDI messages to
-- midi.lua, raw input to midi.lua and ui.lua. Scripts see the input through
-- the hooks (hooks.lua: midi.in, keys, ...), not here.
--
--   events.on("midi", function(event, data, n) ... end)
--       every MIDI message: event is the md_event (device, cable, time,
--       late, ...), data a uint8_t pointer valid only during the call
--   events.on("raw", function(event, data, n) ... end)
--       the raw input that Lua parses (event.kind: 2 a USB keyboard
--       report, 3 UI input, 4 note offs lost; see luaapi.h). MIDI byte streams (serial,
--       UDP) are parsed in C++.
--   events.device_name(id), events.devices()   the devices' names
--
-- Every MIDI message comes here. C++ plays nothing itself: only the panics
-- (All Sound Off, Reset All Controllers, All Notes Off, System Reset) are
-- also taken in C++ as they arrive, so that they work while Lua is busy.
--
-- Each event is handled on its own (fault.lua): if a handler fails, the
-- error is reported, the event is dropped, and the next event is handled
-- as usual. (A failing hook is removed before that: see hooks.lua.)

local ffi = require "ffi"
local native = require "native"
local trace = require "trace"
local fault = require "fault"
local hex = require("util").hex -- ("90 3C 64", as the C++ trace has it)

local M = {}

local traceback = debug.traceback  -- (a script may set the global debug to anything)

local event = ffi.new("md_event")
-- (C++ holds no longer message than its buffer, luaapi.cpp's LongBufferSize)
local LongSize = native.constants.LongBufferSize
local long = ffi.new("uint8_t[?]", LongSize)

local handlers = { midi = {}, raw = {} }

-- Device names by device id (0-based), looked up once
local names = {}
local function device_name(id)
  local name = names[id]
  if not name then
    name = ffi.string(native.md_ev_device_name(id))
    names[id] = name
  end
  return name
end

M.device_name = device_name

-- The names of the devices registered so far (MIDI inputs, "ui", ...), by id
function M.devices()
  local list = {}
  local id = 0
  while true do                 -- (C++ answers "" past the last)
    local name = ffi.string(native.md_ev_device_name(id))
    if name == "" then break end
    list[#list + 1] = name
    id = id + 1
  end
  return list
end

M.count = 0                     -- events drained since boot
M.count_by_device = {}          -- by device name

function M.on(kind, fn)
  local list = assert(handlers[kind], "unknown event kind")
  list[#list + 1] = fn
end

function M.dropped()
  return native.md_ev_dropped()
end

M.failed = 0                    -- events whose handling failed

local function dispatch(name, data, n)
  local list
  if event.kind ~= 0 then
    if trace.enabled("event") then
      trace.write("event", "%s raw%u %s", name, event.kind, hex(data, n))
    end
    list = handlers.raw
  else
    if trace.enabled("event") then
      trace.write("event", "%s %u %s", name, event.cable, hex(data, n))
    end
    list = handlers.midi
  end
  for i = 1, #list do
    list[i](event, data, n)
  end
end

-- Handles all events waiting in the queue, also those that the handlers
-- queue meanwhile (a parsed raw event becomes a MIDI event), up to
-- M.MaxPerDrain: the rest wait for the next pass (an input faster than
-- the handlers kept the main loop here: menus, tasks and output starved)
M.MaxPerDrain = 2000
function M.drain()
  local left = M.MaxPerDrain
  while left > 0 and native.md_ev_pop(event) ~= 0 do
    left = left - 1
    local name = device_name(event.device)
    local n, data = event.length, event.data
    if n > 4 then
      n = native.md_ev_read_long(long, LongSize)
      data = long
    end

    M.count = M.count + 1
    M.count_by_device[name] = (M.count_by_device[name] or 0) + 1

    local ok, err = xpcall(dispatch, traceback, name, data, n)
    if not ok then
      M.failed = M.failed + 1
      local is_raw = event.kind ~= 0
      fault.report(is_raw and "raw input" or "midi", err)
    end
  end
end

return M
