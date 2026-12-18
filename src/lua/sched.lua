-- sched.lua: timed tasks for scripts: arpeggios, note delays, coarse LFOs.
--
--   sched.after(ms, fn, ...)   run fn(...) once, ms milliseconds from now
--   sched.every(ms, fn, ...)   run fn(...) every ms milliseconds (the first
--                              time ms from now); fn returning false stops it
--   sched.at(us, fn, ...)      run fn(...) once at time us (sched.now())
--   sched.cancel(task)         or task:cancel(); true if it was pending
--   sched.now()                microseconds since Lua started (does not wrap)
--   sched.release(name)        every task of a script (scripts.unload)
--   sched.cancel_all()         every task
--   sched.reset()              every task but those marked task.keep
--                              (System Reset does this: MiniDexed's own,
--                              the CPU guard's or the network's start, go on)
--   sched.list()               the pending tasks, soonest first
--
-- Each returns a task: { due = us, period = us or nil, owner, name }.
-- Setting task.keep = true keeps it through a System Reset.
-- Times are fractional milliseconds; the tasks run from the main loop
-- (main.tick, after the input events), so a task runs up to one main-loop
-- pass late (task.late: by how much, in us). A periodic task keeps to its
-- grid (no drift); if it fell more than a period behind, the ticks it
-- missed are dropped, not played in a burst. A task added while tasks run
-- runs on the next pass at the earliest.
--
-- A task that raises an error is logged and cancelled; the others go on.
-- So is a script's periodic task that is too slow time after time
-- (fault.slow: over 100 ms, 3 times in a row).
-- A task belongs to the script that was loading, or whose hook or task was
-- running, when it was made (hooks.owner, hooks.current): unloading the
-- script cancels it.
--
-- For tests, sched.new(clock) makes a scheduler of its own, with a clock
-- function returning microseconds.

local hooks = require "hooks"
local fault = require "fault"

local M = {}

local log = require("util").logger("sched")
local native = require "native"
local traceback = debug.traceback  -- (a script may set the global debug to anything)

local Sched = {}
Sched.__index = Sched

local Task = {}
Task.__index = Task

function Task:cancel()
  return self.sched:cancel(self)
end

-- The heap: an array ordered by (due, seq)
local function before(a, b)
  return a.due < b.due or (a.due == b.due and a.seq < b.seq)
end

local function up(heap, i)
  local t = heap[i]
  while i > 1 do
    local p = math.floor(i / 2)
    local parent = heap[p]
    if not before(t, parent) then break end
    heap[i], parent.index = parent, i
    i = p
  end
  heap[i] = t
  t.index = i
end

local function down(heap, i)
  local n, t = #heap, heap[i]
  while true do
    local c = 2 * i
    if c > n then break end
    if c < n and before(heap[c + 1], heap[c]) then c = c + 1 end
    local child = heap[c]
    if not before(child, t) then break end
    heap[i], child.index = child, i
    i = c
  end
  heap[i] = t
  t.index = i
end

local function remove(heap, i)
  local n = #heap
  local t = heap[i]
  if i == n then
    heap[n] = nil
  else
    local last = heap[n]
    heap[n] = nil
    heap[i] = last
    last.index = i
    down(heap, i)
    up(heap, last.index)
  end
  t.index = nil
  return t
end

function M.new(clock)
  local s = setmetatable({ heap = {}, seq = 0, errors = 0, ran = 0 }, Sched)
  s.clock = clock
  return s
end

function Sched:now()
  return self.clock()
end

function Sched:add(due, period, fn, ...)
  assert(type(fn) == "function", "sched: not a function")
  -- (a NaN time is before nothing and after nothing: in the heap it held
  -- back every task added below it, another script's note offs too)
  assert(type(due) == "number" and due == due, "sched: the time is not a number")
  self.seq = self.seq + 1
  local t = setmetatable({
    sched = self, due = due, period = period, fn = fn,
    args = { n = select("#", ...), ... }, seq = self.seq,
    owner = hooks.owner_now(), late = 0,
  }, Task)
  local heap = self.heap
  heap[#heap + 1] = t
  up(heap, #heap)
  return t
end

function Sched:after(ms, fn, ...)
  return self:add(self:now() + (ms or 0) * 1000, nil, fn, ...)
end

function Sched:every(ms, fn, ...)
  assert(ms and ms > 0, "sched.every: the period must be above 0")
  local period = ms * 1000
  return self:add(self:now() + period, period, fn, ...)
end

function Sched:at(us, fn, ...)
  return self:add(us, nil, fn, ...)
end

function Sched:cancel(t)
  if not t then return false end
  t.cancelled = true            -- also while it runs (a periodic task)
  if t.index and self.heap[t.index] == t then
    remove(self.heap, t.index)
    return true
  end
  return false
end

-- (self.running: the task running now, out of the heap: a task that
-- unloads its own script, or a reset from a task, cancels it too)
function Sched:release(owner)
  local mine = {}
  local r = self.running
  if r and r.owner == owner then r.cancelled = true end
  for _, t in ipairs(self.heap) do
    if t.owner == owner then mine[#mine + 1] = t end
  end
  for _, t in ipairs(mine) do self:cancel(t) end
  return #mine
end

function Sched:cancel_all()
  if self.running then self.running.cancelled = true end
  for _, t in ipairs(self.heap) do t.index, t.cancelled = nil, true end
  self.heap = {}
end

function Sched:reset()
  local mine = {}
  local r = self.running
  if r and not r.keep then r.cancelled = true end
  for _, t in ipairs(self.heap) do
    if not t.keep then mine[#mine + 1] = t end
  end
  for _, t in ipairs(mine) do self:cancel(t) end
  return #mine
end

function Sched:list()
  local copy = {}
  for i, t in ipairs(self.heap) do copy[i] = t end
  table.sort(copy, before)
  return copy
end

local function describe(t)
  return ("%s#%d"):format(t.owner and (t.owner .. ":") or "", t.seq)
end

-- Runs task t (sched's or tempo.lua's: { fn, owner, period }) as its
-- owner's (hooks.current): fn(...), timed. An error, or a periodic task
-- too slow time after time (fault.slow), is counted in runner.errors,
-- signalled and logged with log as task name(t): then false. Else true
-- and fn's result.
function M.run_task(runner, t, log, name, ...)
  local previous = hooks.current
  hooks.current = t.owner or false
  local t0 = fault.clock()
  local ok, result = xpcall(t.fn, traceback, ...)
  local us = fault.clock() - t0
  hooks.current = previous
  runner.ran = runner.ran + 1
  local why
  if not ok then
    why = "failed and is cancelled: " .. tostring(result)
  elseif t.period and fault.slow(t, us, t.owner) then
    why = ("is cancelled: too slow (%d ms, %d times in a row)"):format(us / 1000, fault.SlowTimes)
  else
    return true, result
  end
  runner.errors = runner.errors + 1
  fault.signal("task " .. name(t), why)
  log.error("task %s %s", name(t), why)
  if t.owner then hooks.failed(t.owner, why) end
  return false
end
local run_task = M.run_task

-- Runs the tasks that are due (from main.tick)
function Sched:run()
  local heap = self.heap
  if #heap == 0 then return end
  local now = self:now()
  local last = self.seq         -- tasks added from here on wait
  while true do
    local t = heap[1]
    if not t or t.due > now or t.seq > last then break end
    remove(heap, 1)
    t.late = now - t.due
    self.running = t
    local ok, result = run_task(self, t, log, describe, unpack(t.args, 1, t.args.n))
    self.running = nil
    if ok and t.period and result ~= false and not t.cancelled then
      local due = t.due + t.period
      if due <= now then due = now + t.period end       -- fell behind: skip
      t.due = due
      heap[#heap + 1] = t
      up(heap, #heap)
    end
    heap = self.heap            -- cancel_all may have replaced it
  end
end

-- The scheduler of the system, on the microsecond clock (md_clock_us: 64
-- bits, exact in a double), from its first reading
local first
local function clock()
  local raw = tonumber(native.md_clock_us())
  first = first or raw
  return raw - first
end

local default = M.new(clock)
M.default = default

for _, name in ipairs { "now", "after", "every", "at", "cancel", "release",
      "cancel_all", "reset", "list", "run" } do
  M[name] = function(...) return default[name](default, ...) end
end
M.describe = describe

hooks.on_release("sched", M.release, M.reset)   -- (no script's delayed note plays after a reset)

return M
