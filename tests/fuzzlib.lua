-- fuzzlib.lua: what the fuzzes (fuzz, fuzzapi, fuzzui) share; not a test. tests/run-fuzz.sh puts it on the
-- card beside them, as SD:/lua/tests/fuzzlib.lua.
--
--   local steps = fuzzlib.steps(seed, size)   the steps of a fuzz, from its seed:
--     steps.r(m, n)            a draw, as math.random's: r() in [0, 1), r(n) 1..n, r(m, n) m..n
--     steps:next()             the next step's seed (from the seed of the fuzz), and r set to it
--     steps:set(s)             r set to the step of seed s (to play it again)
--     steps.count              the steps begun
--     steps:recent()           the seeds of the last size steps, oldest first (a new table)
--   fuzzlib.faults()           the errors fault.lua has caught, in all
--   local run = fuzzlib.runner(name, steps, one, failures)   a fuzz's steps, played and watched:
--     run:tick(n)              n steps (one() each, after steps:next()); then, if failures() (a number:
--                              the fuzz's faults and throws) has grown for the first time, the last
--                              steps are kept, and the step said
--     run.verbose              a step number: each step from it on is logged before it is played
--     run:replay(list)         those steps played again, at once
--     run:report(log)          if a failure came: its last steps made short (shrink), played again
--                              from the state at the end, and logged as a line to replay. Call it
--                              first in the report, as it adds to the faults (with the watchdog off).
--                              Returns why the run fails of what the runner watches itself, or nil
--   The runner also watches, every so often: the sound (each TG's peak: not a number, or over
--   M.MostPeak times full scale, is a failure, as no setting may give it: an LFO's resonance once gave
--   600,000) and Lua's memory after a full collection (M.MemoryEvery s; the second half's growth is
--   said, and over M.MostGrowthKB fails)
--   fuzzlib.shrink(list, fails)   the steps made short: fails(list) plays them and says whether the
--                              fault came; parts are left out as long as it does (ddmin). The list, or
--                              nil if the whole list does not fail
--   fuzzlib.text(list)         the list as Lua: "{ 1234, 5678 }"
--
-- Why each step has a seed of its own: the draws are the fuzz's own (math.random is also drawn from by
-- MiniDexed, by an LFO's random wave, so a seed did not replay), and a step is then one number. A
-- failure's last steps are kept (a ring of numbers: nothing made per step), played again, and made short.
-- A step's effect still depends on what the steps before it left: the shorter list is tried from the
-- state the fuzz ended in, and may not fail there (it says so).

local fault = require "fault"
local native = require "native"
local sched = require "sched"

local M = {}

local Modulus = 2147483647          -- Park and Miller's: every product is exact in a double
local Multiplier = 48271

-- A generator: draw() the next number of 1..Modulus-1, seed(s) to start again from s
local function generator(s)
  local state
  local function seed(v)
    state = math.floor(tonumber(v) or 1) % Modulus
    if state == 0 then state = 1 end
  end
  local function draw()
    state = state * Multiplier % Modulus
    return state
  end
  seed(s)
  return draw, seed
end

function M.steps(seed, size)
  size = size or 200
  local master = generator(seed)
  local draw, set = generator(1)
  local ring, at = {}, 0
  for i = 1, size do ring[i] = 0 end
  local t = { count = 0 }
  function t.r(m, n)
    local u = (draw() - 1) / (Modulus - 1)
    if not m then return u end
    if not n then m, n = 1, m end
    return m + math.floor(u * (n - m + 1))
  end
  function t:next()
    local s = master()
    at = at % size + 1
    ring[at] = s
    t.count = t.count + 1
    set(s)
    return s
  end
  function t:set(s) set(s) end
  function t:recent()
    local out = {}
    local n = math.min(t.count, size)
    for k = n - 1, 0, -1 do out[#out + 1] = ring[(at - 1 - k) % size + 1] end
    return out
  end
  return t
end

-- The faults made on purpose: those whose place or text has one of a fuzz's M.Expected (plain
-- text), as M.meant(Expected) gave them. fault.report is wrapped, once (each fuzz's are left
-- out of all: two may run at once)
local meant_texts, meant, others = {}, 0, 0
local real_report = nil
local function counting(where, err)
  local text = tostring(where) .. " " .. tostring(err)
  local on_purpose = false
  for t in pairs(meant_texts) do on_purpose = on_purpose or text:find(t, 1, true) ~= nil end
  if on_purpose then meant = meant + 1
  elseif others < 20 then               -- (said here: the log leaves out what a place repeats, and one in 84,000 was not to be found)
    others = others + 1
    print("fuzz: not on purpose: " .. text)
  end
  return real_report(where, err)
end
function M.meant(texts)
  for _, t in ipairs(texts or {}) do meant_texts[t] = true end
  if not real_report then real_report, fault.report = fault.report, counting end
end
function M.meant_count() return meant end

-- Coverage, for a measuring run (tests/run-fuzz.sh --coverage): each function called, by its
-- file and first line. A call hook (global in LuaJIT) with the JIT off: some times as slow. The
-- watchdog takes hooks away at the end of each pass (luaengine.cpp's EndWatch), and datafile's
-- limit after a read: set again by a task first in each pass (main.tasks)
local reached = nil
local function called()
  local info = debug.getinfo(2, "S")
  if info and info.what == "Lua" then
    local key = info.source .. ":" .. info.linedefined
    reached[key] = (reached[key] or 0) + 1
  end
end
local Rehook = { "coverage", function() debug.sethook(called, "c") end }
function M.coverage_start()
  reached = {}
  jit.off()
  jit.flush()
  table.insert(require("main").tasks, 1, Rehook)
  debug.sethook(called, "c")
end
function M.coverage_report(log)
  log = log or print
  local tasks = require("main").tasks
  for i = #tasks, 1, -1 do
    if tasks[i] == Rehook then table.remove(tasks, i) end
  end
  debug.sethook()
  jit.on()
  local keys = {}
  for key in pairs(reached or {}) do keys[#keys + 1] = key end
  table.sort(keys)
  for _, key in ipairs(keys) do log(("coverage: %s %d"):format(key, reached[key])) end
  log(("coverage: %d functions reached"):format(#keys))
end

-- The faults that count: all caught, less those made on purpose
function M.faults()
  local n = 0
  for _, count in pairs(fault.counts) do n = n + count end
  return n - meant
end

-- Delta debugging (Zeller's ddmin), simplified: chunks of the list left out, halving their size
function M.shrink(list, fails)
  if not fails(list) then return nil end
  local n = 2
  while #list >= 2 do
    local size = math.ceil(#list / n)
    local shorter = nil
    for start = 1, #list, size do
      local rest = {}
      for i, s in ipairs(list) do
        if i < start or i >= start + size then rest[#rest + 1] = s end
      end
      if #rest > 0 and fails(rest) then shorter = rest break end
    end
    if shorter then
      list, n = shorter, math.max(n - 1, 2)
    elseif size == 1 then
      break
    else
      n = math.min(n * 2, #list)
    end
  end
  return list
end

-- At most so many replays in a shrink (in QEMU a replay of 200 steps takes seconds)
M.MostReplays = 300
-- A TG's peak (full scale 1, before the mixer) that no setting may give
M.MostPeak = 1000
-- Ticks between looks at the sound; seconds of the fuzz's time between looks at the memory
M.SoundEvery = 10
M.MemoryEvery = 60
-- Lua's memory, KB, that the second half of a run may grow by (a leak)
M.MostGrowthKB = 4096

function M.runner(name, steps, one, failures)
  local run = { verbose = nil, first = nil }
  local seen = nil
  local ticks, odd = 0, nil       -- odd: the first sound that no setting may give
  local memory = {}               -- KB after a full collection, every M.MemoryEvery s
  local next_memory = nil
  local function look()
    for tg = 1, native.md_tg_count() do
      local p = native.md_tg_peak(tg)
      if (p ~= p or p > M.MostPeak) and not odd then
        odd = ("TG %d's peak %s at step %d"):format(tg, tostring(p), steps.count)
        print(name .. ": the sound: " .. odd)
        run.first = run.first or { step = steps.count, recent = steps:recent() }
      end
    end
    local now = sched.now()
    if not next_memory or now >= next_memory then
      next_memory = now + M.MemoryEvery * 1e6
      collectgarbage()
      memory[#memory + 1] = collectgarbage("count")
    end
  end
  function run:tick(n)
    if seen == nil then seen = failures() end
    for _ = 1, n do
      local s = steps:next()
      if run.verbose and steps.count >= run.verbose then
        print(("%s: step %d, seed %d"):format(name, steps.count, s))
      end
      one()
    end
    local now = failures()
    if now > seen and not run.first then
      run.first = { step = steps.count, recent = steps:recent() }
      print(("%s: the first failure, in steps %d to %d (seeds kept: the report makes them short)")
        :format(name, steps.count - n + 1, steps.count))
    end
    seen = now
    ticks = ticks + 1
    if ticks % M.SoundEvery == 0 then look() end
  end
  function run:replay(list)
    for _, s in ipairs(list) do
      steps:set(s)
      one()
    end
  end
  function run:report(log)
    local why = nil
    if odd then why = "the sound: " .. odd end
    if #memory >= 4 then        -- (the first half fills caches: the second is the leak's)
      local half = memory[math.floor(#memory / 2)]
      local grown = memory[#memory] - half
      log(("%s: Lua's memory: %d KB at the half, %d KB at the end (%d looks)"):format(name, half, memory[#memory], #memory))
      if grown > M.MostGrowthKB then why = (why and why .. "; " or "") .. ("memory grew by %d KB in the second half"):format(grown) end
    end
    if not run.first then return why end
    local replays = 0
    local function fails(list)
      replays = replays + 1
      if replays > M.MostReplays then return false end
      local before = failures()
      run:replay(list)
      return failures() > before
    end
    local short = M.shrink(run.first.recent, fails)
    if short then
      log(("%s: made short (%d of the last %d steps, %d replays): %s.replay(%s)")
        :format(name, #short, #run.first.recent, replays, name, M.text(short)))
    else
      log(("%s: the last %d steps do not fail again from the state at the end: replay the seed, with verbose from step %d")
        :format(name, #run.first.recent, math.max(1, run.first.step - #run.first.recent)))
    end
    return why
  end
  return run
end

function M.text(list)
  local t = {}
  for i, s in ipairs(list) do t[i] = tostring(s) end
  return "{ " .. table.concat(t, ", ") .. " }"
end

return M
