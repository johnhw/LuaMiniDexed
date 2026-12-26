-- Fuzz of the notes in QEMU (tests/run-fuzz.sh notes puts this on the card as
-- SD:/lua/tests/fuzznotes.lua): a note that hangs, which the other fuzzes cannot see, as they
-- send a panic before they look.
--
-- Episodes. In each, MIDI from two inputs with things changed under the held keys (channels, mono, polyphony,
-- key ranges and fades, transposition, the input a TG plays from, voices, performances, delays, glides,
-- resets of the controllers). A model keeps what is held: each key down and each pedal down, by input and channel.
-- Then all of it is let go, as a player's hands would, with no panic: no key may be down, and no
-- voice held, on any TG.
--
-- One that fails is made short: parts of it are left out as long as it still fails. What is left is
-- printed, a line of Lua for each step, to make a test of.
--
--   fuzznotes.start(seconds, seed, steps)   episodes with seeds from seed on, of up to steps (60) each
--   fuzznotes.play(list)                    one, by its steps as printed (from a task: it waits)
--   fuzznotes.report()                      last "fuzznotes: verdict PASS" or "verdict FAIL (why)"
--   fuzznotes.Forget = N                    a key up in N is forgotten, to see that it is found

local native = require "native"
local synth = require "synth"
local midi = require "midi"
local sched = require "sched"
local fault = require "fault"
local events = require "events"
local performance = require "performance"

local M = {}

M.Forget = nil
M.Settle = 60           -- ms after all is let go (a TG's delay is up to 50), before the look

local R = math.random
local function pick(t) return t[R(#t)] end

local Inputs = { "umidi1", "ttyS1" }
local Channels = { 1, 2, 3, "omni", "off" }
local Pedals = { 64, 66, 69 }                   -- sustain, sostenuto, hold

---------------------------------------------------------------------------
-- The steps: { name, ... }. Each is drawn whole before any is played, so that one can be left out
-- and the rest be as it was

local keys, pedals = {}, {}     -- the model: [input * 65536 + channel * 256 + number] = { input, channel, number }

local function at(input, channel, n) return input * 65536 + channel * 256 + n end
local function send(input, ...) midi.input(Inputs[input], ...) end

local Do = {
  on = function(i, ch, n, v)
    keys[at(i, ch, n)] = { i, ch, n }
    send(i, 0x90 + ch, n, v)
  end,
  off = function(i, ch, n, as_on)       -- (one that is not down: a stray note off, which is harmless)
    keys[at(i, ch, n)] = nil
    if as_on then send(i, 0x90 + ch, n, 0) else send(i, 0x80 + ch, n, 64) end
  end,
  pedal = function(i, ch, cc, v)
    pedals[at(i, ch, cc)] = v >= 64 and { i, ch, cc } or nil
    send(i, 0xB0 + ch, cc, v)
  end,
  cc = function(i, ch, cc, v) send(i, 0xB0 + ch, cc, v) end,
  bend = function(i, ch, a, b) send(i, 0xE0 + ch, a, b) end,
  program = function(i, ch, n) send(i, 0xC0 + ch, n) end,
  set = function(tg, path, v) synth.set(tg, path, v) end,
  performance = function(a, b, c, voice)
    performance.apply_table { tg = { { channel = a, voice = voice }, { channel = b }, { channel = c }, { channel = 3 } } }
  end,
  pause = function() end,       -- (the next steps in another pass)
}

-- What is drawn: { how often, a function that gives the step }
local Draw = {
  { 34, function() return { "on", R(2), R(0, 2), 48 + R(6), R(127) } end },
  { 26, function() return { "off", R(2), R(0, 2), 48 + R(6), R(2) == 1 } end },
  { 8, function() return { "pedal", R(2), R(0, 2), pick(Pedals), pick { 0, 127 } } end },
  { 5, function() return { "pause" } end },
  { 4, function() return { "set", R(4), "channel", pick(Channels) } end },
  { 3, function() return { "set", R(4), "mono", R(2) == 1 } end },
  { 3, function() return { "set", R(4), "polyphony", pick { 0, 1, 2, 3, 16 } } end },
  { 3, function() return { "set", R(4), pick { "note_low", "note_high" }, R(40, 80) } end },
  { 2, function() return { "set", R(4), "note_shift", pick { 0, 12, -12, 1 } } end },
  { 2, function() return { "set", R(4), pick { "note_fade.width", "velocity_fade.width" }, pick { 0, 5, 20 } } end },
  { 2, function() return { "set", R(4), "device", pick { "", "umidi1", "ttyS1" } } end },
  { 2, function() return { "set", R(4), "delay_ms", pick { 0, 5, 50 } } end },
  { 1, function() return { "set", R(4), "portamento.time", pick { 0, 50 } } end },
  { 1, function() return { "set", R(4), "note_filter.every", R(3) } end },
  { 2, function() return { "program", R(2), R(0, 2), R(0, 31) } end },
  { 2, function() return { "bend", R(2), R(0, 2), R(0, 127), R(0, 127) } end },
  -- (all controllers off, which lets the pedals go; mono, poly. Not all sound or notes off: that is a panic)
  { 1, function() return { "cc", R(2), R(0, 2), pick { 121, 126, 127 }, 0 } end },
  { 1, function() return { "performance", pick(Channels), pick(Channels), pick(Channels), R(32) } end },
}
local Sum = 0
for _, d in ipairs(Draw) do Sum = Sum + d[1] end

local function drawn(seed, most)
  math.randomseed(seed)
  local list = {}
  for i = 1, R(5, most) do
    local x = R(Sum)
    for _, d in ipairs(Draw) do
      x = x - d[1]
      if x <= 0 then list[i] = d[2]() break end
    end
  end
  return list
end

---------------------------------------------------------------------------
-- Playing them, in a coroutine: wait() gives the main loop its turn

local function wait(ms)
  local till = sched.now() + (ms or 0) * 1000
  repeat coroutine.yield() until sched.now() >= till and not performance.busy()
end

local function held()
  local out = {}
  for tg = 1, native.md_tg_count() do
    local _, down = synth.voice_count(tg)
    local by_pedal = 0
    for i = 1, native.md_tg_voices(tg) do
      local v = synth.voice_info(tg, i)
      if v and v.sustained then by_pedal = by_pedal + 1 end
    end
    if down > 0 or by_pedal > 0 then
      out[#out + 1] = ("TG%d: %d down, %d held by a pedal"):format(tg, down, by_pedal)
    end
  end
  return #out > 0 and table.concat(out, "; ") or nil
end

-- What hangs after them, or nil
function M.play(list)
  keys, pedals = {}, {}
  midi.panic()
  performance.apply_table { tg = { { channel = 1 }, { channel = 2 }, { channel = "omni" }, { channel = 3 } } }
  wait(10)
  for i, step in ipairs(list) do
    Do[step[1]](unpack(step, 2, 5))
    if step[1] == "pause" or i % 5 == 0 then wait() end
  end
  wait()
  local n = 0
  for _, k in pairs(keys) do
    n = n + 1
    if not (M.Forget and n % M.Forget == 0) then send(k[1], 0x80 + k[2], k[3], 0) end
  end
  for _, p in pairs(pedals) do send(p[1], 0xB0 + p[2], p[3], 0) end
  wait(M.Settle)
  return held()
end

-- The shortest list found that still fails: halves left out, then quarters, ... then steps
local function shortened(list)
  local size = math.floor(#list / 2)
  while size >= 1 do
    local i = 1
    while i <= #list do
      local less = {}
      for k, step in ipairs(list) do if k < i or k >= i + size then less[#less + 1] = step end end
      if M.play(less) then list = less else i = i + size end
    end
    size = math.floor(size / 2)
  end
  return list
end

local function step_text(step)
  local out = {}
  for i = 1, 5 do
    if step[i] ~= nil then out[#out + 1] = type(step[i]) == "string" and ("%q"):format(step[i]) or tostring(step[i]) end
  end
  return "{ " .. table.concat(out, ", ") .. " },"
end

---------------------------------------------------------------------------

local stats = { episodes = 0, steps = 0, failed = 0, running = false, first = 0 }
M.MostFailures = 3              -- then it stops: they are most likely one

function M.start(seconds, seed, steps)
  local stop_at = sched.now() + (seconds or 60) * 1e6
  seed = seed or 1
  stats.running, stats.first = true, seed
  local run = coroutine.wrap(function()
    while sched.now() < stop_at and stats.failed < M.MostFailures do
      local list = drawn(seed, steps or 60)
      stats.episodes, stats.steps = stats.episodes + 1, stats.steps + #list
      if M.play(list) then
        stats.failed = stats.failed + 1
        list = shortened(list)
        print(("fuzznotes: seed %d, made short: %s"):format(seed, M.play(list) or "(it does not fail every time)"))
        for _, step in ipairs(list) do print("fuzznotes:   " .. step_text(step)) end
      end
      seed = seed + 1
    end
    midi.panic()
    stats.running = false
    return false                -- (the task ends)
  end)
  sched.every(1, run)
end

function M.report(log)
  log = log or print
  local errors = 0
  for where, n in pairs(fault.counts) do
    errors = errors + n
    log(("fuzznotes: errors at %s: %d"):format(where, n))
  end
  log(("fuzznotes: %d episodes from seed %d, %d steps; %d with a note that hangs; %d errors; %d messages lost")
      :format(stats.episodes, stats.first, stats.steps, stats.failed, errors, events.dropped()))
  local why = stats.running and "still running" or stats.episodes == 0 and "none played"
    or stats.failed > 0 and "notes hang" or errors > 0 and "errors caught"
  log("fuzznotes: verdict " .. (why and "FAIL (" .. why .. ")" or "PASS"))
end

M.drawn = drawn         -- (seed, most steps): an episode's steps (tests/hw/endurance.lua plays them too)

return M
