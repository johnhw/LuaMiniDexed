-- Test of the black box (lua/blackbox.lua, support/blackbox.h) while MiniDexed runs: events in
-- order, what repeats counted, each kind's text, the log kept beside them, and late sound and lost
-- input said once, then seldom (made up: QEMU has no sound). Run with the console command
-- "test blackbox". What a reset leaves is run-readonly.sh's (its part blackbox), the ring itself
-- the host test blackbox's.

local ffi = require "ffi"
local native = require "native"
local fault = require "fault"
local sched = require "sched"
local box = require "blackbox"
local hash = require "tests.hash"

local M = {}

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(cond, what)
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end
  local function latest() local list = box.events() return list[#list] end

  -- 1. Events
  native.md_box_add("guard", 1, 2)      -- (another kind first: the next ones are not its repeats)
  box.add(7, 100)
  box.add(9, 200)
  box.add(8, 300)
  local e = latest()
  check(e.kind == "script" and e.count == 3 and e.a == 9 and e.b == 300, "repeats: counted, the greatest a, the newest b")
  check(e.text == "a script's: 9, 300", "the text")
  check(math.abs(e.time - sched.now() / 1e6) < 5, "the time")
  native.md_box_add("reset", 1, 0)
  check(latest().text == "a full reset, in safe mode", "a text by a function")
  local n = #box.events()
  native.md_box_add("no such kind", 1, 2)
  native.md_box_add(nil, 1, 2)
  check(#box.events() == n, "an unknown kind: nothing")
  check(native.md_box_events(0, nil, 5) == 0 and native.md_box_log(0, nil, 5) == 0, "no buffer: nothing")
  check(native.md_box_events(0, ffi.new("md_box_event[?]", 1), 1) == 1, "no more than there is room for")
  local all = true
  for k = 1, 100 do
    local name = native.md_box_kind(k)
    if name == nil then break end
    all = all and box.Texts[ffi.string(name)] ~= nil
  end
  check(all, "every kind has a text")

  -- 2. The log beside them
  print("BLACKBOX-MARK")
  check(box.text():find("The end of the log:.*BLACKBOX%-MARK") ~= nil, "the log's end")
  local problems = fault.problem_count
  fault.warn("blackbox test", "made up")
  check(latest().kind == "problem" and latest().b == problems + 1, "a problem: an event")
  local p = fault.problems[#fault.problems]
  check(p.time and p.time > 0, "a problem: its time")
  table.remove(fault.problems)

  -- 3. Late sound and lost input, said
  local sense, every = box.sense, box.SayEvery
  local now = { late = 5, refused = 0, lost = 0 }
  box.sense = function() return now end
  box.start(function() end)             -- (from the start: what was counted before is not new)
  local function said() local d = fault.problem_count - problems problems = fault.problem_count return d end
  said()
  box.look()
  check(said() == 0, "what was there at the start: not said")
  now.late = 8
  box.look()
  check(said() == 1 and fault.problems[#fault.problems].text:find("3 times") ~= nil, "late: a problem, how many")
  now.late = 9
  box.look()
  check(said() == 0, "late again: only a line, and not yet")
  now.lost = 4
  box.look()
  check(said() == 1, "lost: a problem")
  local lost
  for _, x in ipairs(box.events()) do if x.kind == "lost" then lost = x end end
  check(lost and lost.a == 4, "lost: an event")
  now.late = 0
  box.look()
  now.late = 1
  box.look()
  check(said() == 0, "the count from the start: no harm")
  for _ = 1, 2 do table.remove(fault.problems) end
  box.sense, box.SayEvery = sense, every

  -- 4. The chunks' times
  local t = box.chunk_times()
  local sum = 0
  for _, c in ipairs(t.bins) do sum = sum + c end
  check(#t.bins == 12 and sum == t.count, "chunk times: the bins")
  local since = box.chunk_times(t)
  check(since.count >= 0 and since.count <= t.count + 1000, "chunk times: since")

  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
