-- jobs.lua: slow work, a step in each pass of the main loop, one job after another in the
-- order they were asked for: a performance loaded or saved (performance.lua), a file
-- written. So MIDI is handled between the steps (events.drain() comes first in main.tick()).
--
--   jobs.write_file(path, text [, done])  writes any file, beside the main loop (files.lua: a card
--                                may pause for seconds in a write). text: a string, or a
--                                function giving it (or nil and why), run when the write's turn
--                                comes, in steps (it may yield). Returns true
--   jobs.remove_file(path [, done])  deletes one, beside the main loop: a very large one takes seconds
--   jobs.write_steps(path, text) the same within a job: true, or nil and why
--   jobs.pause(name)             a step() for work in many small parts, to be called after each:
--                                it ends the job's step once that has taken jobs.StepUs
--   jobs.add(job [, first])      adds { kind = a name, fn = the work, done = , where = , load = ,
--                                failed = } to the list (first: at its head), as the owner's who
--                                asks. fn() runs as a coroutine: coroutine.yield(name) ends a step;
--                                it returns true (or what was asked for), a word on it and what
--                                more it gives; or nil, why, and true if why was said already
--   jobs.tell(job, ok, why, more)  runs its done, if it has not been
--   jobs.asked(kind)             the last one of a kind that waits, or nil
--   jobs.loading()               one with load = true runs or waits
--   jobs.busy()                  something is being done or waits to be
--   jobs.tick()                  from main.tick(): a step of the job, or of the next one
--   jobs.finish(kind)            if the job being done is of this kind, all its steps now: for who has the same work
--                                to do at once (but the job itself)
--   jobs.waiting, jobs.doing     the list, and the job being done (to read)
--   jobs.step_us                 the longest time of each kind of step, in us ("perf stats")
--
-- done(ok, why, more) is called once, when the work has ended: fn's results, or nil and why
-- not (it failed, or was dropped before it began). A failure is also a Problem (fault.warn,
-- of where), and one that is an error runs failed().

local native = require "native"
local datafile = require "datafile"
local fault = require "fault"
local files = require "files"
local hooks = require "hooks"
local sched = require "sched"

local M = {}

M.StepUs = 2000                 -- us of work in a pass, where it can be cut anywhere (jobs.pause)

-- The most a step waits (us) while another task (FTP) is in a transfer with the SD card. A step
-- that wants the card then waits for it, and every note with it: a card may pause for over 2 s in
-- a write. The most, as an upload with no gap would keep a load waiting for ever.
M.CardWaitUs = 3000000

M.waiting = {}
M.doing = nil
M.step_us = {}

-- SHARED: the job that runs, over many passes: what it relies on may be another after each yield; guard: one context: the main loop
local co = nil                  -- the coroutine of M.doing
local busy_since = nil          -- when a step first found the card in another task's hands
local yield = coroutine.yield

-- Tells whoever asked (once, as its owner's)
function M.tell(job, ok, why, more)
  local done = job.done
  if not done then return end
  job.done = nil
  hooks.call({ owner = job.owner, timed = false }, job.kind .. ": a request's done", done, ok, why, more)
end

function M.add(job, first)
  job.owner = hooks.owner_now()
  table.insert(M.waiting, first and 1 or #M.waiting + 1, job)
  return true
end

function M.asked(kind)
  for i = #M.waiting, 1, -1 do
    if M.waiting[i].kind == kind then return M.waiting[i] end
  end
end

function M.busy()
  return co ~= nil or #M.waiting > 0
end

function M.loading()
  if M.doing and M.doing.load then return true end
  for i = 1, #M.waiting do
    if M.waiting[i].load then return true end
  end
  return false
end

-- CRITICAL (stall): saves that wait for ever, or a main loop that waits for the card; held by: 3 s for a card in use, and on regardless; a step a pass
function M.tick(at_once)
  if not M.busy() then return end
  if not at_once and native.md_card_busy() ~= 0 then
    local now = tonumber(native.md_clock_us())
    busy_since = busy_since or now
    if now - busy_since < M.CardWaitUs then return end
  end
  busy_since = nil
  if not co then
    local job = table.remove(M.waiting, 1)
    if not job then return end
    -- (what a script left that took all the memory: C++ frees it now and then, and a save may come before)
    if native.md_lua_needs_collecting() ~= 0 then collectgarbage() end
    co, M.doing = coroutine.create(job.fn), job
  end
  local job = M.doing
  local t0 = native.md_clock_us()
  -- (it may have a little of what is kept for C++: after a script that took all the memory, a save must still go)
  native.md_lua_job(1)
  local ok, step, why, more = coroutine.resume(co)
  native.md_lua_job(0)
  if not ok then
    co, M.doing = nil, nil
    if job.failed then job.failed() end
    M.tell(job, nil, tostring(step))
    error(step, 0)
  end
  local ended = type(step) ~= "string"
  local us = tonumber(native.md_clock_us() - t0)
  local name = ended and "last" or step
  if us > (M.step_us[name] or 0) then M.step_us[name] = us end
  if ended then
    co, M.doing = nil, nil
    if not step and not more then fault.warn(job.where or "performance", tostring(why)) end
    M.tell(job, step, why, step and more)
  end
end

function M.finish(kind)
  while M.doing and M.doing.kind == kind and coroutine.running() ~= co do M.tick(true) end
end

function M.pause(name)
  return sched.budget(function() yield(name) end, M.StepUs)
end

-- (nobody left to tell)
hooks.on_release("jobs", function(owner)
  if M.doing and M.doing.owner == owner then M.doing.done = nil end
  for _, job in ipairs(M.waiting) do
    if job.owner == owner then job.done = nil end
  end
end)

---------------------------------------------------------------------------
-- Files

-- Written to path .. datafile.Tmp, then put in place of the old file: a
-- power cut part way through leaves the old file whole, not cut short
-- STEPS: 1 all of it to PATH.md-tmp, by the task, 2 closed, 3 replace; cut after 1: the old one is whole; retry: from 1
function M.write_steps(path, text)
  local ok, why = files.beside(datafile.write, path, text)
  if not ok then return nil, why or "cannot be written" end
  return true
end

function M.write_file(path, text, done)
  return M.add { kind = "write", where = path:match("[^/]*$"), done = done, fn = function()
    local why
    if type(text) == "function" then text, why = text() end
    if not text then return nil, why end
    local ok
    ok, why = M.write_steps(path, text)
    if not ok then return nil, "cannot be written: " .. tostring(why) end
    return true
  end }
end

function M.remove_file(path, done)
  return M.add { kind = "remove", where = path:match("[^/]*$"), done = done, fn = function()
    local ok, why = files.beside(os.remove, path)
    if not ok then return nil, "cannot be deleted: " .. tostring(why) end
    return true
  end }
end

return M
