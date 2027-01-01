-- console.lua: a command console on the debug UART, for testing and
-- development.
--
-- Commands are lines of text, read from the serial console (when the log goes
-- to ttyS1, as in QEMU) or from script files. Lines starting with "#" are
-- comments. "help" lists the commands. SD:/test/boot.cmd runs at boot if it
-- exists. The commands are in commands.lua, but for those that work the console
-- itself (help, wait, run).
--
-- Commands are run in order; "wait" holds back the following commands
-- without blocking the main loop.
--
--   console.execute(line)     runs one command line now
--   console.add(name, fn, usage, description)   a command: fn(args, rest)
--                             returns nothing, or nil and an error message
--                             (console.Usage: "usage: NAME USAGE"). A
--                             script's goes with it (or when it fails), and
--                             the command it replaced is back
--   console.names()           the commands' names, sorted
--   console.eval(text, name, env, brief)   runs Lua code, interpreted (the
--                             watchdog can stop it): an expression's
--                             values, or a statement. Shaped as pcall's
--                             result: true and the values as text
--                             (inspect, tab-separated; nil if none), or
--                             false, the error and "incomplete" if the code
--                             only ended too soon (more lines may finish
--                             it). name: the chunk's (default "console");
--                             env: its globals (default the real ones);
--                             brief: an object (a task, a pane: a table with
--                             methods) as "table: 0x..." only, not all it holds
--   console.start()           queues SD:/test/boot.cmd (main.lua's boot)
--   console.poll()            reads the serial console, runs what is due
--                             (main.tick)
--   console.before_reset()    hands the commands not yet run to C++, for
--                             the next Lua state's console

local ffi = require "ffi"
local native = require "native"
local performance = require "performance"
local sched = require "sched"
local hooks = require "hooks"
local util = require "util"
-- Inspect is required where used: the boot does not load it.

local M = {}

M.ScriptDir = "SD:/test"        -- where command files and .syx files are, unless a path is given
M.DefaultMIDIDevice = "umidi1"  -- inject's device when none is named

local readbuf = ffi.new("uint8_t[256]")
local partial = ""              -- received text without a line end yet
local partial_from = 0          -- its console (md_con_source: 0 serial, 1 telnet)
local held = ""                 -- the other console's, kept while this one's read
local pending = {}              -- lines waiting to run
local depths = {}               -- [line] = how deep in run files it is (nil: typed)
local depth = 0                 -- the running command's
M.MaxDepth = 16                 -- run files in run files (one that runs itself stops)
M.MaxCount = 1000               -- menu EVENT COUNT's and encoder's largest count
M.MaxLine = 4096                -- the longest line kept
M.MaxWait = 86400000    -- wait's longest, ms (a day)
M.MaxPending = 1000             -- lines typed that may wait to run (the rest dropped)
M.MaxUnread = 4000              -- bytes handed on at a full reset (whole lines: md_con_unread keeps 4096)
local resume_at = 0             -- clock (us) before which nothing runs ("wait")
local until_fn = nil            -- "wait until": true once the commands go on

local clock_us = sched.now

local log = util.logger()

-- Queues lines to run; at the front (before the lines already waiting)
-- for scripts started with "run", so they run before what follows them
local function queue(lines, at_front)
  if at_front then
    for i = #lines, 1, -1 do
      table.insert(pending, 1, lines[i])
      table.insert(depths, 1, depth + 1)
    end
  else
    local dropped = 0
    for i = 1, #lines do
      if #pending < M.MaxPending then
        pending[#pending + 1] = lines[i]
        depths[#pending] = false
      else
        dropped = dropped + 1
      end
    end
    if dropped > 0 then
      log("console: %d lines dropped: %d wait to run already (Ctrl-C ends a wait and drops them)",
          dropped, #pending)
    end
  end
end

-- Ctrl-C (a line of it from telnet, the byte from the serial port): the
-- commands waiting are dropped and a wait ends (NET-9: a "wait" held back
-- everything after it, with nothing to stop it)
function M.cancel()
  if pending[1] or until_fn or clock_us() < resume_at then
    log("console: Ctrl-C: %d commands dropped, the wait ended", #pending)
  end
  pending, depths, until_fn, resume_at = {}, {}, nil, 0
end

-- A file's path: NAME relative to M.ScriptDir, unless it names a device
function M.script_path(name)
  return name:find(":") and name or M.ScriptDir .. "/" .. name
end

local function read_script(name)
  local path = M.script_path(name)
  local f, err = io.open(path, "r")
  if not f then return nil, err end
  local lines = {}
  for line in f:lines() do lines[#lines + 1] = line end
  f:close()
  return lines, path
end

-- Commands: name -> { function(args, line), "usage", "description" }. A
-- command returns nothing, or nil and an error; nil and Usage: its usage.
local commands = {}
local Usage = require("commands").Usage
M.Usage = Usage

local function words(s)
  local t = {}
  for w in s:gmatch("%S+") do t[#t + 1] = w end
  return t
end

function M.names()
  local names = {}
  for name in pairs(commands) do names[#names + 1] = name end
  table.sort(names)
  return names
end

commands.help = { function()
  for _, name in ipairs(M.names()) do
    log("  %-28s %s", name .. " " .. commands[name][2], commands[name][3])
  end
end, "", "list the commands" }

commands.wait = { function(args, rest)
  local cond = args[1] == "until" and rest:match("^%s*until%s+%S+%s+(.+)$")
  local ms = tonumber(args[cond and 2 or 1])
  if not ms or ms ~= ms or ms < 0 or ms > M.MaxWait or (args[1] == "until" and not cond) then
    return nil, ("usage: wait MS, or wait until MS CODE (MS: 0 to %d)"):format(M.MaxWait)
  end
  resume_at = clock_us() + ms * 1000
  if cond then
    local chunk, err = loadstring("return " .. cond, "=wait until")
    if not chunk then return nil, err end
    jit.off(chunk, true)        -- (interpreted: the watchdog can stop it)
    -- (an error counts as false: the time limit still ends the wait)
    until_fn = function()
      local ok, v = pcall(chunk)
      return ok and v
    end
  end
end, "MS | until MS CODE", "wait before running the next command; until: until the Lua expression CODE is true, MS at most" }

commands.run = { function(args)
  if not args[1] then return nil, Usage end
  if depth >= M.MaxDepth then
    return nil, ("run: %d files deep (one runs itself?): %s not run"):format(depth, args[1])
  end
  local lines, err = read_script(args[1])
  if not lines then return nil, err end
  queue(lines, true)
end, "FILE", "run a command file (relative to console.ScriptDir, SD:/test)" }

-- Lua code run (the API block above)
function M.eval(text, name, env, brief)
  name = "=" .. (name or "console")
  local chunk, err = loadstring("return " .. text, name)
  if not chunk then
    chunk, err = loadstring(text, name)
  end
  if not chunk then return false, err, err:find("<eof>", 1, true) and "incomplete" or nil end
  jit.off(chunk, true)          -- interpreted: the watchdog can stop it
  if env then setfenv(chunk, env) end
  local results = { pcall(chunk) }
  if not results[1] then return false, tostring(results[2]) end
  if table.maxn(results) < 2 then return true, nil end  -- (not #: nil and why has a hole)
  local inspect = require "inspect"
  local out = {}
  for i = 2, table.maxn(results) do
    local v = results[i]
    local meta = brief and type(v) == "table" and getmetatable(v)
    out[#out + 1] = type(meta) == "table" and meta.__index and tostring(v) or inspect(v)
  end
  return true, table.concat(out, "\t")
end

require("commands").install(commands, M)

-- (a command runs once, when asked: its time is its own)
for _, c in pairs(commands) do c.timed = false end

-- Runs one command line
function M.execute(line)
  line = line:gsub("^%s+", ""):gsub("%s+$", "")
  if line == "" or line:sub(1, 1) == "#" then return end

  log("> %s", line)

  local name, rest = line:match("^(%S+)%s*(.*)$")
  local command = commands[name]
  if not command then
    log("unknown command '%s' (try 'help')", name)
    return
  end
  -- (run as its owner's; a script's command that fails goes, as its hooks
  -- would, and the one it replaced is back)
  local ok, result, err = hooks.call(command, "console " .. name, command[1], words(rest), rest)
  native.md_trace_flush()               -- the trace lines of this command, before the next
  if not ok then
    if command.owner then commands[name] = util.unstack(commands[name], command.owner) end
  elseif result == nil and err == Usage then
    log("usage: %s %s", name, command[2])
  elseif result == nil and err then
    log("%s: %s", name, err)
  end
end

-- Adds a command: fn(args, rest) returns nothing, or nil and an error
-- message (console.Usage: "usage: NAME USAGE"). A script's goes when it
-- is unloaded, or fails (an error: hooks.call reports it); the command it
-- replaced is back.
function M.add(name, fn, usage, description)
  local owner = hooks.owner_now()
  commands[name] = { fn, usage or "", description or "", owner = owner,
         replaced = util.unstack(commands[name], owner), timed = false }
end
hooks.on_release("console", function(owner)
  for name, c in pairs(commands) do commands[name] = util.unstack(c, owner) end
end)

function M.start()
  -- at the boot only: not after a full reset (a "reset" in it reset for
  -- ever), nor in safe mode (a "reboot" in it would never be got past)
  if native.safe or native.restarted then
    local f = io.open(M.script_path("boot.cmd"), "r")
    if f then
      f:close()
      log("%s not run (%s)", M.script_path("boot.cmd"), native.safe and "safe mode" or "a reset, not a boot")
    end
    return
  end
  local lines, path = read_script("boot.cmd")
  if lines then
    log("Running %s", path)
    queue(lines)
  end
end

-- Before a full reset (kernel.cpp): the commands not yet run go back to
-- C++, for the new Lua state's console
function M.before_reset()
  -- (whole lines only, M.MaxUnread bytes at most: C++ cut the text at any
  -- byte, and a cut line was run joined to the next one typed)
  local keep, size = {}, 0
  for _, line in ipairs(pending) do
    if size + #line + 1 > M.MaxUnread then break end
    keep[#keep + 1] = line
    size = size + #line + 1
  end
  if #keep < #pending then
    log("console: %d commands not run after the reset (too many)", #pending - #keep)
  end
  local text = table.concat(keep, "\n") .. (keep[1] and "\n" or "")
  if size + #partial <= M.MaxUnread then text = text .. partial end
  pending, depths, partial, held, until_fn = {}, {}, "", "", nil
  native.md_con_unread(text, #text)
end

-- Reads the serial console and runs the commands that are due
function M.poll()
  local n = native.md_con_read(readbuf, 256)
  if n > 0 then
    -- (a line begun on one console is not finished by the other's)
    local from = native.md_con_source()
    if from ~= partial_from then partial, held, partial_from = held, partial, from end
    local text = partial .. ffi.string(readbuf, n)
    local last = nil
    for at in text:gmatch("()\3") do last = at end
    if last then
      text = text:sub(last + 1)
      M.cancel()
    end
    local lines, done = {}, 1
    for line, after in text:gmatch("([^\r\n]*)[\r\n]()") do
      lines[#lines + 1] = line  -- "\r\n" adds an empty line: ignored
      done = after
    end
    partial = text:sub(done)
    if #partial > M.MaxLine then                -- (bytes with no end of line: noise on the port)
      log("console: a line of over %d characters dropped", M.MaxLine)
      partial = ""
    end
    queue(lines)
  end

  if until_fn then
    if until_fn() then
      until_fn, resume_at = nil, 0
    elseif clock_us() >= resume_at then
      log("wait until: still false after its time: going on")
      until_fn = nil
    else
      return
    end
  end
  while pending[1] and clock_us() >= resume_at and not until_fn do
    native.md_watchdog_pass()   -- each command is timed on its own (the
                                -- hard stop too: a test's batch of them)
    depth = table.remove(depths, 1) or 0
    M.execute(table.remove(pending, 1))
    depth = 0
    -- a load or import is applied over the next passes: the rest waits
    -- for it (main.lua holds back the console while it is busy)
    if performance.busy() then break end
  end
end

require("features").console(commands)

return M
