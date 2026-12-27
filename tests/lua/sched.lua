-- Test of sched.lua. Run with the console command "test sched".
--
-- A scheduler on a fake clock: one-shot and periodic tasks, equal due
-- times in the order made, cancelling (also a periodic task from inside
-- itself, and by returning false), a periodic task that falls behind (the
-- missed ticks dropped), a failing task (cancelled, the others go on),
-- tasks made while tasks run (next pass), owners (a script's tasks
-- cancelled with it), cancel_all; then 2,000 random tasks against a
-- sorted list. Each step is checked, and the hash covers what ran when.
-- lualint: globals print (what the modules print is kept; or left out)

local sched = require "sched"
local hooks = require "hooks"
local hash = require "tests.hash"

local M = {}

local function rng(seed)
  local s = seed
  return function()
    s = (s * 1103515245 + 12345) % 2147483648
    return s / 2147483648
  end
end

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(cond, what)
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end

  local now = 0
  local s = sched.new(function() return now end)
  local ran = {}
  local function note(name) return function() ran[#ran + 1] = name .. "@" .. now end end
  local function step(to)
    now = to
    s:run()
  end
  local function take()
    local r = table.concat(ran, " ")
    ran = {}
    h:add(r)
    return r
  end

  -- one-shot, at, equal times in order
  s:after(10, note("a"))
  s:after(5, note("b"))
  s:after(10, note("c"))
  s:at(7000, note("d"))
  step(4999); check(take() == "", "nothing before its time")
  step(7000); check(take() == "b@7000 d@7000", "b and d: " .. table.concat(ran, " "))
  step(10000); check(take() == "a@10000 c@10000", "a then c (made in that order)")

  -- periodic, on its grid, lateness, stop by false, cancel from inside
  now = 0
  local count = 0
  local p = s:every(2, function() count = count + 1; ran[#ran + 1] = "p" .. count .. "@" .. now end)
  local q
  q = s:every(3, function() ran[#ran + 1] = "q@" .. now; if now >= 6000 then q:cancel() end end)
  local r = 0
  s:every(1, function() r = r + 1; return r < 3 end)
  for t = 0, 9000, 500 do step(t) end
  local got = take()
  check(got == "p1@2000 q@3000 p2@4000 p3@6000 q@6000 p4@8000", "periodic: " .. got)
  check(r == 3, "a task returning false stops: " .. r)
  check(p.late == 0, "on time: late 0")
  -- fell behind by more than a period: one run, then on along the grid
  step(15300)
  got = take()
  check(got == "p5@15300", "behind: one run, not a burst: " .. got)
  check(p.due == 16000, "next due on the grid: " .. p.due)
  check(p.late == 15300 - 10000, "late by: " .. p.late)
  check(p:cancel() and not p:cancel(), "cancel once")
  step(30000); check(take() == "", "cancelled tasks do not run")

  -- a failing task is cancelled, the others run
  local print_ = print
  print = function() end                -- its log line
  s:after(1, function() error("boom") end)
  s:after(1, note("after-error"))
  step(31000)
  print = print_
  check(take() == "after-error@31000", "the task after a failing one runs")
  check(s.errors == 1 and #s.heap == 0, "the failing task is gone")

  -- a task made while tasks run waits for the next pass
  s:after(0, function()
    ran[#ran + 1] = "outer@" .. now
    s:after(0, note("inner"))
  end)
  step(31000); check(take() == "outer@31000", "inner waits")
  step(31000); check(take() == "inner@31000", "inner on the next pass")

  -- owners: from hooks.current (the script loading, or whose hook or
  -- task is running), inherited by tasks a task makes
  hooks.current = "x"
  local tx = s:after(1, function() s:after(1, note("x2")) end)
  hooks.current = nil
  hooks.current = "y"
  s:after(1, note("y"))
  hooks.current = nil
  check(tx.owner == "x", "owner from hooks.current")
  step(32000)
  check(take() == "y@32000", "y ran")
  check(#s.heap == 1 and s.heap[1].owner == "x", "x's task made by its task is x's")
  check(s:release("x") == 1 and #s.heap == 0, "release")

  s:after(1, note("z")); s:every(1, note("w"))
  s:cancel_all()
  step(40000); check(take() == "" and #s.heap == 0, "cancel_all")

  -- a task that adds itself again in the past: the others due run too
  local again = 0
  local function rearm()
    again = again + 1
    s:at(0, rearm)
  end
  s:at(0, rearm)
  s:after(1, note("due"))
  step(41000)
  check(take() == "due@41000" and again == 1, "a task that adds itself in the past holds up no other")
  s:cancel_all()

  -- random tasks against a sorted list
  local rnd = rng(3)
  now = 0
  local expect, tasks = {}, {}
  for i = 1, 2000 do
    local ms = math.floor(rnd() * 1000) / 10
    local name = "r" .. i
    tasks[i] = s:after(ms, note(name))
    expect[i] = { due = ms * 1000, i = i, name = name }
  end
  for i = 1, 2000, 7 do s:cancel(tasks[i]) end
  local want = {}
  for i, e in ipairs(expect) do
    if (i - 1) % 7 ~= 0 then want[#want + 1] = e end
  end
  table.sort(want, function(a, b) return a.due < b.due or (a.due == b.due and a.i < b.i) end)
  for t = 0, 100000, 250 do step(t) end
  local order = {}
  for i, w in ipairs(want) do
    local due = w.due
    order[i] = w.name .. "@" .. (math.ceil(due / 250) * 250)
  end
  check(table.concat(order, " ") == take(), "random tasks in order of time")

  -- long work, a part at a time (0 us each: every step ends one)
  local parts, said = 0, nil
  local function work(n, fail)
    return sched.work(function(pause)
      for _ = 1, n do parts = parts + 1 pause() end
      if fail then error("no good") end
      return "made", n
    end, function(...) said = { ... } end, 0)
  end
  local w = work(3)
  check(not w:go() and parts == 1 and not said, "work: a part")
  check(not w:go() and not w:go() and w:go() and said[1] == true and said[2] == "made" and said[3] == 3, "work: its end")
  check(w:go() and parts == 3, "work: ended")
  said, parts = nil, 0
  work(50):finish()
  check(parts == 50 and said[3] == 50, "work: the rest at once")
  said, w = nil, work(3)
  w:go()
  w:cancel()
  check(w:go() and not said, "work: cancelled, nothing said")
  work(1, true):finish()
  check(said[1] == false and said[2]:find("no good", 1, true), "work: an error")

  log(("%d tasks ran, %d failed checks"):format(s.ran, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
