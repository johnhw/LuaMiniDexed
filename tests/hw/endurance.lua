-- endurance.lua: the player of tests/hw/endurance.py, on the Pi (SD:/lua/tests/endurance.lua). It plays for hours,
-- the same for the same seed, and counts what goes wrong.
--
--   endurance.start{ seed = 1, minute = 60, silent = true, resets = false }
--                         from the console. minute: how many seconds a minute of a phase lasts (less, to try
--                         it); silent: the output is faded out (it is made all the same); resets: a System
--                         Reset at the end of each round
--   endurance.status()    prints JSON, what endurance.py asks for every minute: in pieces, "ENDURANCE< ...",
--                         as the console cuts a long line, then "ENDURANCE."
--   endurance.stop()      all let go, the sound back; the Pi is best reset after it
--
-- A round is the phases below, one after another. What each may cost differs: in "normal" no chunk
-- may be late, as no player would forgive it. "full" is every note of every TG: half of a Pi 4's time, too much
-- for some, where the CPU guard takes notes away, and "recover" must then be well after it. "notes" are tests/fuzznotes.lua's episodes: a note that hangs is found there. In
-- "quiet" nothing sounds, and the memory is looked at.
--
-- It writes nothing to the card, and changes no setting that a reset does not put back.

local ffi = require "ffi"
local native = require "native"
local blackbox = require "blackbox"
local cpuguard = require "cpuguard"
local events = require "events"
local fault = require "fault"
local json = require "json"
local midi = require "midi"
local performance = require "performance"
local sched = require "sched"
local fuzznotes = require "tests.fuzznotes"

local M = {}

M.Input = "umidi1"
M.Step = 20                             -- ms between the player's turns

local R = math.random
local state = { on = false }
local held = {}                         -- [channel * 128 + key] = true

local function on(ch, key, v)
  held[ch * 128 + key] = true
  midi.input(M.Input, 0x90 + ch, key, v)
end
local function off(id)
  held[id] = nil
  midi.input(M.Input, 0x80 + math.floor(id / 128), id % 128, 64)
end
local function let_go(most)
  local n = 0
  for id in pairs(held) do
    if n >= most then return end
    off(id)
    n = n + 1
  end
end
local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

-- A performance of n TGs, each with a voice of its own, on the channels given by turns
local function tgs(n, channels)
  local tg = {}
  for i = 1, math.min(n, native.md_tg_count()) do
    tg[i] = { channel = channels[(i - 1) % #channels + 1], voice = R(32), pan = R(0, 127), reverb_send = R(0, 99),
              delay_send = R(0, 60) }
  end
  performance.apply_table { tg = tg }
end

-- chance(s): true about once in s seconds, asked every M.Step ms
local function chance(s) return R() * s * 1000 < M.Step end

local function chord(ch, notes)
  local root = R(40, 72)
  for _, step in ipairs { 0, 4, 7, 11, 14, 17, 21, 24 } do
    if notes < 1 then return end
    notes = notes - 1
    on(ch, root + step, R(40, 120))
  end
end

-- { name, minutes, start(), turn() }
M.Phases = {
  { "normal", 10, function() tgs(8, { 1, 2, 3, 4 }) end, function()
    if chance(0.8) and count(held) < 24 then chord(R(0, 3), R(1, 5)) end
    if chance(0.25) then let_go(R(1, 4)) end
    if chance(2) then midi.input(M.Input, 0xB0 + R(0, 3), ({ 1, 11, 74, 71 })[R(4)], R(0, 127)) end
    if chance(3) then midi.input(M.Input, 0xE0 + R(0, 3), R(0, 127), R(40, 88)) end
    if chance(15) then midi.input(M.Input, 0xC0 + R(0, 3), R(0, 31)) end
    if chance(60) then let_go(1000) tgs(R(2, 8), { 1, 2, 3, 4 }) end
  end },
  { "busy", 5, function() tgs(16, { 1, 2 }) end, function()
    if count(held) < 16 then chord(R(0, 1), R(3, 8)) end
    if chance(0.1) then let_go(R(1, 6)) end
    if chance(0.05) then midi.input(M.Input, 0xB0 + R(0, 1), ({ 1, 2, 4, 11, 74, 71 })[R(6)], R(0, 127)) end
    if chance(3) then midi.input(M.Input, 0xC0 + R(0, 1), R(0, 31)) end
    if chance(10) then let_go(1000) tgs(16, { 1, 2 }) end
  end },
  { "full", 1, function() tgs(64, { "omni" }) end, function()
    if count(held) < 64 then on(0, R(24, 108), R(60, 127)) end
    if chance(0.2) then let_go(R(1, 8)) end
  end },
  { "recover", 1, function() let_go(1000) tgs(8, { 1, 2, 3, 4 }) end, function()
    if chance(1) and count(held) < 12 then chord(R(0, 3), R(1, 3)) end
    if chance(0.5) then let_go(R(1, 3)) end
  end },
  { "notes", 2 },                       -- (notes, below)
  { "quiet", 1, function() let_go(1000) tgs(8, { 1, 2, 3, 4 }) end, function() end },
}

---------------------------------------------------------------------------
-- What is counted: a phase's part of each count is what it grew by

local loop = ffi.new("md_loop_info")

local function counts()
  local faults = 0
  for _, n in pairs(fault.counts) do faults = faults + n end
  return { times = blackbox.chunk_times(state.now and state.now.times), late = native.md_audio_underruns(),
           refused = native.md_audio_dropped(), lost = events.dropped(), bad = native.md_fx_not_finite(),
           faults = faults, problems = fault.problem_count }
end

local results = {}                      -- [phase] = what it came to so far

local function phase_done(name)
  local before = state.now
  native.md_loop_stats(loop, 1)
  local now = counts()
  local r = results[name] or { times = 0, seconds = 0, chunks = 0, over = 0, late = 0, refused = 0, lost = 0, bad = 0,
                               faults = 0, problems = 0, worst_p999 = 0, longest_pass = 0 }
  results[name] = r
  r.times = r.times + 1
  r.seconds = r.seconds + math.floor((sched.now() - state.since) / 1e6)
  r.chunks, r.over = r.chunks + now.times.count, r.over + now.times.late
  for _, k in ipairs { "late", "refused", "lost", "bad", "faults", "problems" } do r[k] = r[k] + now[k] - before[k] end
  r.worst_p999 = math.max(r.worst_p999, now.times.p999 or 0)
  r.longest_pass = math.max(r.longest_pass, loop.pass_worst)
  state.now = now
end

-- The memory with nothing sounding and the garbage gone: a leak is what goes on growing
local function memory()
  collectgarbage()
  collectgarbage()
  state.memory = { lua = math.floor(collectgarbage("count")), heap = tonumber(native.md_heap_free()), round = state.round }
end

local function wait(s)
  local till = sched.now() + s * 1e6
  while sched.now() < till do coroutine.yield() end
end

local function notes(seconds)
  local till = sched.now() + seconds * 1e6
  while sched.now() < till do
    state.episodes = state.episodes + 1
    local seed = state.seed * 100000 + state.episodes
    local why = fuzznotes.play(fuzznotes.drawn(seed, 60))
    if why then
      state.hung = state.hung + 1
      fault.warn("endurance", ("a note hangs: %s (fuzznotes.drawn(%d, 60))"):format(why, seed))
    end
  end
end

local function run()
  while true do
    state.round = state.round + 1
    for _, phase in ipairs(M.Phases) do
      local name, minutes, begin, turn = unpack(phase)
      math.randomseed(state.seed * 1000 + state.round)          -- (a phase is the same whatever came before it)
      state.phase, state.since = name, sched.now()
      if begin then
        begin()
        local till = sched.now() + minutes * state.minute * 1e6
        while sched.now() < till do
          turn()
          wait(M.Step / 1000)
        end
        if name == "quiet" then memory() end
        if name == "recover" then state.capped = cpuguard.state().busy or false end
      else
        notes(minutes * state.minute)
      end
      phase_done(name)
    end
    if state.resets then
      midi.input(M.Input, 0xFF)
      wait(3)
      if state.silent then native.md_fade_set(0, 100) end
    end
  end
end

function M.start(opts)
  opts = opts or {}
  if state.on then return nil, "it plays already" end
  state = { on = true, seed = opts.seed or 1, minute = opts.minute or 60, silent = opts.silent ~= false,
            resets = opts.resets or false, round = 0, episodes = 0, hung = 0, began = sched.now() }
  results = {}
  state.now = counts()
  native.md_loop_stats(loop, 1)
  if state.silent then native.md_fade_set(0, 500) end
  local step = coroutine.wrap(run)
  -- (kept through a System Reset; one that fails is said by the scheduler, and the status shows it)
  state.task = sched.every(M.Step / 4, function()
    if not state.on then return false end
    state.turned = sched.now()
    step()
  end)
  state.task.keep = true
  return true
end

function M.stop()
  state.on = false
  let_go(1000)
  midi.panic()
  native.md_fade_set(1, 500)
end

-- The phase that is not over yet, as far as it came
local function so_far()
  if not state.since then return nil end
  local now, r = counts(), { seconds = math.floor((sched.now() - state.since) / 1e6) }
  for _, k in ipairs { "late", "refused", "lost", "bad", "faults" } do r[k] = now[k] - state.now[k] end
  return r
end

function M.status()
  local cpu = cpuguard.state()
  local text = json.encode({
    up = math.floor(sched.now() / 1e6), on = state.on, seed = state.seed, round = state.round, phase = state.phase,
    stuck = state.on and sched.now() - (state.turned or 0) > 5e6 or nil,
    episodes = state.episodes, hung = state.hung, capped = state.capped, memory = state.memory,
    temperature = cpu.temperature, clock = cpu.clock, voices = cpu.voices, results = results, partial = so_far(),
    problem = fault.problems[#fault.problems] and fault.problems[#fault.problems].text })
  for i = 1, #text, 400 do print("ENDURANCE< " .. text:sub(i, i + 399) .. "|") end
  print("ENDURANCE.")
end

return M
