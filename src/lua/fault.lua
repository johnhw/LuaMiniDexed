-- fault.lua: errors in the built-in code, reported but not fatal.
--
--   fault.call(where, fn, ...)   calls fn(...); on an error logs it and
--                                returns false, else true and fn's results
--   fault.report(where, err)     logs an error caught elsewhere
--   fault.counts                 { [where] = errors so far }
--   fault.last                   { where =, error =, time = } or nil
--   fault.signal([where, what])  lights the fault LED (fault_led) for a
--                                while, and keeps a problem if where is
--                                given: report does, and the other places
--                                that catch errors (hooks, sched, scripts)
--   fault.slow(entry, us [, ms])  after a handler ran (a hook, a timed
--                                task, a modulation source): true if it
--                                took over ms (default M.SlowMs) the last
--                                M.SlowTimes times in a row (counted in
--                                entry.slow); hooks.call decides what
--                                that does
--   fault.clock()                microseconds, for timing a handler
--   fault.warn(where, text)      logs a problem that is not an error (a
--                                setting or a performance's value not
--                                valid: its default is used)
--   fault.problems               the problems, errors and warnings, to show
--                                without a serial console (the menu's
--                                Problems, the boot's message): the
--                                first (often the cause of the rest) and
--                                the latest, M.KeepProblems in all, oldest
--                                first, each
--                                { where =, text =, time = } (text: the
--                                first line; time: s since the start); fault.problem_count: all since
--                                Lua started
--
-- A performance instrument must not stop: main.tick() runs each part of
-- the main loop through fault.call, and events.lua each event (a MIDI
-- message whose handling fails is dropped). If main.tick() itself fails,
-- the kernel resets Lua (in safe mode if it fails again within 60 s).
-- The same error from the same place is logged in full once, then counted
-- and summed up at most every M.RepeatSeconds. So are errors whose text
-- changes, once M.FullPerPlace of them were logged in full with no
-- M.RepeatSeconds between two of the place's errors.

local native = require "native"
local util = require "util"

local M = {}

M.RepeatSeconds = 5
M.FullPerPlace = 3
M.KeepProblems = 32
M.counts = {}
M.last = nil
M.problems = {}
M.problem_count = 0

local traceback = debug.traceback
local seen = {}                 -- [where] = { first = the text logged in full last, logged = time,
                                -- last = time (any error), quiet = n, full = n }

-- Microseconds, for timing a handler (64 bits: it does not wrap)
function M.clock()
  return tonumber(native.md_clock_us())
end
local clock = M.clock

-- A problem kept for fault.problems (its first line)
local function problem(where, text)
  local list = M.problems
  M.problem_count = M.problem_count + 1
  native.md_box_add("problem", 0, M.problem_count)
  while #list > 0 and #list >= M.KeepProblems do table.remove(list, math.min(2, #list)) end
  if M.KeepProblems < 1 then return end
  list[#list + 1] = { where = tostring(where), text = tostring(text):match("^[^\n]*"), time = M.clock() / 1e6 }
end

function M.signal(where, what)
  native.md_fault_led()
  if where then problem(where, what) end
end

function M.warn(where, text)
  native.md_log(2, ("%s: %s"):format(where, text))
  problem(where, text)
end

function M.report(where, err)
  M.signal()
  -- one key per place: a task's sequence number ("task owner:#12") left
  -- out, or each failing one-shot task added a key for ever
  where = tostring(where):gsub("#%d+", "#")
  err = util.error_text(err)
  M.counts[where] = (M.counts[where] or 0) + 1
  local t = clock()
  M.last = { where = where, error = err, time = t / 1e6 }
  local s = seen[where]
  if not s then
    s = { full = 0, logged = t, last = t, quiet = 0 }
    seen[where] = s
  elseif t - s.last >= M.RepeatSeconds * 1e6 then
    s.full = 0
  end
  s.last = t
  -- the first line of the message identifies it (the traceback varies)
  local first = err:match("^[^\n]*")
  if s.first ~= first and s.full < M.FullPerPlace then
    s.first, s.logged, s.quiet, s.full = first, t, 0, s.full + 1
    native.md_log(1, ("fault: %s: %s"):format(where, err))
    problem(where, first)
  elseif t - s.logged >= M.RepeatSeconds * 1e6 then
    native.md_log(1, ("fault: %s: %d more times: %s"):format(where, s.quiet + 1, first))
    s.logged, s.quiet = t, 0
  else
    s.quiet = s.quiet + 1
  end
end

-- A handler that is slow every time it runs holds up the main loop (MIDI,
-- the menus) without ever running long enough for the watchdog: at 400 ms
-- a pass no note on is in time, and the instrument goes silent. One that
-- takes over M.SlowMs, M.SlowTimes times in a row, goes, as one that fails
-- does, if it is a script's (hooks.call). Scripts may change the limits.
M.SlowMs = 100
M.SlowTimes = 3

function M.slow(entry, us, ms)
  if us <= (ms or M.SlowMs) * 1000 then
    entry.slow = nil
    return false
  end
  entry.slow = (entry.slow or 0) + 1
  if entry.slow < M.SlowTimes then return false end
  entry.slow = nil
  return true
end

local function results(where, ok, ...)
  if not ok then
    M.report(where, (...))
    return false
  end
  return true, ...
end

function M.call(where, fn, ...)
  return results(where, xpcall(fn, traceback, ...))
end

-- For the console: "where: count" lines
function M.summary()
  local t = {}
  for where, n in pairs(M.counts) do t[#t + 1] = ("%s: %d"):format(where, n) end
  table.sort(t)
  return t
end

return M
