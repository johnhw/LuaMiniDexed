-- logging.lua: the log level (setting debug.log; the console's "log"), and
-- print.
--
--   logging.set_level(name)   off, error, warning, notice or debug; nil, message
--                       if it is not one of them
--   logging.level()     the level's name
--   logging.recent()    the log's recent text (the last 16 KB or so, kept
--                       across a full reset)
--   logging.save([path] [, done])  writes it to a file (default M.File,
--                       SD:/minidexed.log), in steps from the main loop
--                       (performance.write_file): the log without a serial
--                       console, over FTP. done(ok), if given, after; a
--                       failure is a problem (fault.warn)
--
-- This module owns print (it replaces it as it loads): each line printed
-- (the arguments as text, joined by tabs) is a notice in the log, and runs
-- the hook print (text) (hooks.lua), at any level: the screen's Lua
-- console shows them there. util.logger's notices are printed too.
-- fault.lua writes errors. At off nothing is written to the log, C++'s
-- lines neither (print's arguments are still evaluated: keep costly log
-- lines behind a setting). A build made with NOLOG=1 (src/Makefile) is
-- always off.

local ffi = require "ffi"
local native = require "native"
local config = require "config"
local hooks = require "hooks"
-- Performance is required where used: it requires this module (through
-- others).

local M = {}

M.File = "SD:/minidexed.log"    -- logging.save's file, unless given one

local Levels = config.LogLevels
local Names = {}
for name, n in pairs(Levels) do Names[n] = name end

local log_print = print        -- C++'s (luaengine.cpp): a notice into the log
local quiet = false             -- the level is off
local lists, run = hooks.lists, hooks.run

-- The arguments as print shows them (only when the hook has handlers)
local function line(...)
  local n = select("#", ...)
  if n == 1 then return tostring((...)) end
  local parts = {}
  for i = 1, n do parts[i] = tostring((select(i, ...))) end
  return table.concat(parts, "\t")
end

local in_hook = false            -- (a handler's own print runs no handler)
_G.print = function(...)
  if not quiet then log_print(...) end
  if lists.print and not in_hook then
    local text = line(...)      -- (before in_hook: a __tostring may throw)
    in_hook = true
    run("print", text)          -- (it catches a handler's error)
    in_hook = false
  end
end

-- (main.interrupted: a print handler stopped by the watchdog left it set, and
-- none ran again)
function M.recover() in_hook = false end

function M.set_level(name)
  local n = type(name) == "string" and Levels[name:lower()]
  if not n then
    return nil, ("%s is not off, error, warning, notice or debug"):format(tostring(name))
  end
  native.md_log_level_set(n)
  quiet = n == 0
  return true
end

function M.level()
  return Names[native.md_log_level_get()]
end

local LogSize = native.constants.LogSize

function M.recent()
  local buf = ffi.new("char[?]", LogSize)
  return ffi.string(buf, native.md_log_read(buf, LogSize))
end

function M.save(path, done)
  require("performance").write_file(path or M.File, M.recent(), done)
end

-- The settings this module applies at once when they change (config.set)
config.on_change("debug.log", function(cfg) M.set_level(cfg.debug.log) end)

return M
