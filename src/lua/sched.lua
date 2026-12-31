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
--                              (System Reset does this)
--   sched.own                  the same functions, but what after, every and at make goes
--                              on through a System Reset, and is nobody's, whichever script happened to
--                              call: for MiniDexed's own work (the CPU guard, the network's start, a
--                              save that waits): local sched = require("sched").own
--   sched.work(fn, done [, us])   long work in the background, a part in each pass: fn(step) runs
--                              as a coroutine and calls step() every so often, which ends the
--                              part once it has taken us (sched.StepUs). At its end done(true, its
--                              results ...), or done(false, error); no done: an error is a fault's.
--                              Returns the work: work:go() does a part now (true: ended),
--                              work:finish() all the rest, work:cancel() drops it. It is the caller's
--                              (a script's goes with it); sched.own.work's is nobody's
--   sched.budget(pause [, us]) a step() of that kind: pause() once us have gone since the last
--   sched.list()               the pending tasks, soonest first
--   sched.run()                runs the tasks due (main.tick)
--   sched.run_task(runner, t, where, ...)  runs task t (sched's or
--                              tempo.lua's) with hooks.call, counting
--                              runner.ran and runner.errors
--   sched.recover()            after a task the watchdog stopped where run
--                              could not go on (main.interrupted): a
--                              periodic one of MiniDexed's runs again
--   sched.describe(t)          "owner:#seq", for messages
--
-- Each returns a task: { due = us, period = us or nil, owner, name }.
-- Setting task.keep = true keeps it through a System Reset, which a script's does not
-- come through all the same: the script goes, and its tasks with it.
-- Times are fractional milliseconds; the tasks run from the main loop
-- (main.tick, after the input events), so a task runs up to one main-loop
-- pass late (task.late: by how much, in us). A periodic task keeps to its
-- grid (no drift); if it fell more than a period behind, the ticks it
-- missed are dropped, not played in a burst. A task added while tasks run
-- runs on the next pass at the earliest.
--
-- A task that raises an error is logged and cancelled; the others go on.
-- So is a script's periodic task that is too slow time after time
-- (fault.slow: over fault.SlowMs, fault.SlowTimes times in a row).
-- A task belongs to the script that was loading, or whose hook or task was
-- running, when it was made (hooks.owner_now): unloading the
-- script cancels it.
--
-- For tests, sched.new(clock) makes a scheduler of its own, with a clock
-- function returning microseconds.

local hooks = require "hooks"
local native = require "native"

local M = {}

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
  -- (added while tasks run, it is due then at the earliest: one of an
  -- earlier time was first in the heap at every pass, and the others due
  -- never ran)
  if self.pass then due = math.max(due, self.pass) end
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
  assert(type(ms) == "number" and ms > 0 and ms < math.huge, "sched.every: the period must be above 0")
  -- (at least 1 us: a smaller one, under the clock's last bit after an
  -- hour, never moved the task on, and run looped on it for ever)
  local period = math.max(ms * 1000, 1)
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

-- Runs task t (sched's or tempo.lua's: { fn, owner, period }) through
-- hooks.call, reported as where: true and fn's result, or false (it
-- failed, or is too slow time after time: the caller cancels it)
function M.run_task(runner, t, where, ...)
  runner.ran = runner.ran + 1
  local ok, result = hooks.call(t, where, t.fn, ...)
  if not ok then runner.errors = runner.errors + 1 end
  return ok, result
end
local run_task = M.run_task

local function task_where(t) return "task " .. describe(t) end

-- Runs the tasks that are due (from main.tick)
function Sched:run()
  local heap = self.heap
  if #heap == 0 then return end
  local now = self:now()
  local last = self.seq         -- tasks added from here on wait
  self.pass = now
  while true do
    local t = heap[1]
    if not t or t.due > now or t.seq > last then break end
    self.running = t
    remove(heap, 1)
    t.late = now - t.due
    local ok, result = run_task(self, t, task_where, unpack(t.args, 1, t.args.n))
    if ok and t.period and result ~= false and not t.cancelled then
      local due = t.due + t.period
      if due <= now then                -- fell behind: on the grid's next after now
        due = t.due + (math.floor((now - t.due) / t.period) + 1) * t.period
        if due <= now then due = now + t.period end   -- (rounding)
      end
      t.due = due
      heap[#heap + 1] = t
      up(heap, #heap)
    end
    self.running = nil          -- (last: recover)
    heap = self.heap            -- cancel_all may have replaced it
  end
  self.pass = nil
end

function Sched:recover()
  local t = self.running
  self.running, self.pass = nil, nil
  if not t or not t.period or t.owner or t.cancelled then return end
  local heap = { t }            -- (made again: it may have been stopped half way in)
  t.index, t.due = 1, math.max(t.due, self:now() + t.period)
  for _, other in pairs(self.heap) do
    if other ~= t then
      heap[#heap + 1] = other
      up(heap, #heap)
    end
  end
  self.heap = heap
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
      "cancel_all", "reset", "list", "run", "recover" } do
  M[name] = function(...) return default[name](default, ...) end
end
M.describe = describe

M.own = setmetatable({}, { __index = M })
for _, name in ipairs { "after", "every", "at" } do
  M.own[name] = function(...)
    local t = default[name](default, ...)
    t.keep, t.owner = true, nil         -- (a script's went with it, and what waited for it waited for ever)
    return t
  end
end

M.StepUs = 2000                 -- us of a pass that long work takes, about

function M.budget(pause, us)
  local from = M.now()
  return function()
    if M.now() - from < (us or M.StepUs) then return end
    pause()
    from = M.now()
  end
end

local Work = {}
Work.__index = Work

local function work_ended(work, ok, ...)
  if coroutine.status(work.co) ~= "dead" then return false end
  work.ended = true
  work.task:cancel()
  if work.done then
    if ok then work.done(true, ...) else work.done(false, debug.traceback(work.co, (...))) end
  elseif not ok then
    error(debug.traceback(work.co, (...)), 0)
  end
  return true
end

function Work:go()
  if self.ended then return true end
  return work_ended(self, coroutine.resume(self.co))
end

function Work:finish()
  while not self:go() do native.md_watchdog_kick() end
end

function Work:cancel()
  self.ended = true
  self.task:cancel()
end

function M.own.work(fn, done, us)
  local work = setmetatable({ done = done }, Work)
  work.co = coroutine.create(function() return fn(M.budget(coroutine.yield, us)) end)
  work.task = M.own.every(1, function() return not work:go() end)
  return work
end

function M.work(fn, done, us)
  local work = M.own.work(fn, done, us)
  work.task.owner = hooks.owner_now()
  return work
end

hooks.on_release("sched", M.release, M.reset)   -- (no script's delayed note plays after a reset)

return M
