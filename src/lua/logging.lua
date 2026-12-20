-- logging.lua: the log level (setting debug.log; the console's "log").
--
--   logging.set_level(name)   off, error, warning, notice or debug; nil, message
--                       if it is not one of them
--   logging.level()     the level's name
--   logging.recent()    the log's recent text (the last 16 KB or so, kept
--                       across a full reset)
--   logging.save(path)  writes it to a file (default M.File, SD:/minidexed.log):
--                       the log without a serial console, over FTP
--
-- Lua's print writes a notice; fault.lua writes errors. At off nothing is
-- written, C++'s lines neither, and print does nothing (its arguments are
-- still evaluated: keep costly log lines behind a setting). A build made
-- with NOLOG=1 (src/Makefile) is always off.

local ffi = require "ffi"
local native = require "native"
local config = require "config"

local M = {}

M.File = "SD:/minidexed.log"    -- logging.save's file, unless given one

local Levels = config.LogLevels
local Names = {}
for name, n in pairs(Levels) do Names[n] = name end

local print_ = print
local function nop() end

function M.set_level(name)
  local n = type(name) == "string" and Levels[name:lower()]
  if not n then
    return nil, ("%s is not off, error, warning, notice or debug"):format(tostring(name))
  end
  native.md_log_level(n)
  -- (off: print does nothing; on again: the print there was, so a script's
  -- wrapper of it, the screen console's, stays)
  if n == 0 then
    if _G.print ~= nop then M.saved_print = _G.print end
    _G.print = nop
  elseif _G.print == nop then
    _G.print = M.saved_print or print_
  end
  return true
end

function M.level()
  return Names[native.md_log_level(-1)]
end

local LogSize = native.constants.LogSize

function M.recent()
  local buf = ffi.new("char[?]", LogSize)
  return ffi.string(buf, native.md_log_read(buf, LogSize))
end

function M.save(path)
  path = path or M.File
  local f, err = io.open(path, "wb")
  if not f then return nil, err end
  f:write(M.recent())
  f:close()
  return true
end

-- The settings this module applies at once when they change (config.set)
config.on_change("debug.log", function(cfg) M.set_level(cfg.debug.log) end)

return M
