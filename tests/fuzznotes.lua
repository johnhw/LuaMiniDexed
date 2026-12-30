-- Fuzz of the notes in QEMU (tests/run-fuzz.sh notes puts this on the card as
-- SD:/lua/tests/fuzznotes.lua): a note that hangs, which the other fuzzes cannot see, as they
-- send a panic before they look.
--
-- Episodes. In each, MIDI from two inputs with things changed under the held keys (channels, mono, polyphony,
-- key ranges and fades, transposition, the input a TG plays from, voices, performances, delays, glides,
-- resets of the controllers), and in half of them the example scripts that play notes, loaded and unloaded (transpose, autochord,
-- chords, arpeggio, chiptune, with their settings drawn), or one of the fuzz's own that plays a sequence. A model keeps what is held: each key down and each pedal down, by input and channel.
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
local scripts = require "scripts"
local scriptdata = require "scriptdata"

local M = {}

M.Forget = nil
M.Settle = 60           -- ms after all is let go (a TG's delay is up to 50), before the look
M.ScriptSettle = 600    -- ms, with an example script loaded: an arpeggio's last note sounds its gate (a step at 120 bpm: 500)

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
  script = function(name, settings) end,        -- (below: Examples)
  unload = function(name) if scripts.is_loaded(name) then scripts.unload(name) end end,
}

-- The example scripts that play notes, loaded in an episode with settings drawn (the most of each:
-- a number; or a list to pick from: a choice goes by its name, and a number would be its default) from SD:/examples (none there, as on a Pi: not loaded).
-- Their Hold stays off: it keeps notes on by design. (Not the looper: its loop plays on)
M.ExamplesDir = "SD:/examples"
local Examples = {
  { "transpose", {} },
  { "autochord", { { "chord", { "Off", "Major", "Min7", "Sus4", "Octave" } } } },
  { "chords", { { "mode", { "Off", "Fixed", "Diatonic", "Diatonic" } }, { "chord", { "Major", "13", "Quartal", "Octave" } },
                { "key", { "C", "G" } }, { "scale", { "Major", "Harm Minor", "Dorian" } }, { "size", { "Triad", "7th", "9th" } },
                { "inversion", { "Root", "1st", "3rd", "Smooth" } }, { "voicing", { "Close", "Drop 2", "Drop 3", "Open" } },
                { "bass", { "Off", "-1 Oct", "-2 Oct" } }, { "strum", 120 }, { "strum_dir", { "Up", "Down", "Alternate" } } } },
  { "arpeggio", { { "mode", { "Off", "Up", "Down", "Up/Down", "Random", "Played" } }, { "steps", 4 }, { "octaves", 4 }, { "gate", 100 } } },
  { "chiptune", { { "chord", { "Held", "Held", "Off", "Major" } }, { "shape", { "Off", "Trill" } }, { "each_note", { "Off", "Up" } },
               { "chord_channel", 2 }, { "frames", 200 }, { "octaves", 3 }, { "vibrato", 200 }, { "stutter", { "Off", "Half" } },
               { "echo", 2 }, { "echo_time", 250 }, { "echo_channel", 2 } } },
  { "fuzzsequence", { { "length", { 1, 4, 8, 32 } }, { "notes", 24 }, { "every", { 1, 2, 4, 8 } }, { "gate", { 0, 1, 4, 40 } }, { "pedal", 8 },
                      { "at", { "now", "beat", "bar" } }, { "loop", { true, false } }, { "to", { "hooks", false } }, { "ms", { 3, 11, 40 } },
                      { "first", 9 }, { "stride", { 1, 2, 4, 5, 7 } } } },
}
local function value_text(v)
  if type(v) == "string" then return ("%q"):format(v) end
  if type(v) ~= "table" then return tostring(v) end
  local keys, out = {}, {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do out[#out + 1] = k .. " = " .. value_text(v[k]) end
  return "{ " .. table.concat(out, ", ") .. " }"
end

-- A script of the fuzz's own: a sequence (sequence.lua) on the players' channels and keys, S its settings; every S.ms
-- one thing is done to it. It is unloaded before the look, and must have let go
local Own = { fuzzsequence = [[
  local sequence, sched, tempo = require "sequence", require "sched", require "tempo"
  local seq = sequence.new { bar = 1, length = S.length / 8 }
  for i = 0, S.notes do
    seq:add(i * S.every / 32, "note", i % 3 + 1, 49 + i * 5 % 6, 100, S.gate / 32)
    if i % 4 == S.pedal then seq:add(i * S.every / 32, "cc", i % 3 + 1, 64, i % 8 < 4 and 127 or 0) end
  end
  local how = { at = S.at, loop = S.loop, to = S.to or nil }
  seq:play(how)
  local acts = {
    function(i) seq:transpose(i % 5 - 2) end,
    function(i) seq:mute(i % 3 + 1, i % 2 == 0) end,
    function() for e in seq:between(0, 1) do if e.note then e.note = e.note + 1 end end end,
    function() seq:clear(0, 0.25) end,
    function(i) seq:add(i % 8 / 8, "note", 1, 50, 100, 1) end,
    function() tempo.start() end,
    function() local other = seq:twin() other:play { at = "beat", replace = seq, loop = S.loop } seq = other end,
    function() seq:stop() end,
    function() seq:play(how) end,
  }
  local n = S.first
  sched.every(S.ms, function()
    n = n + 1
    acts[n * S.stride % #acts + 1](n)
  end)
]] }

local sources = {}              -- [name] = its text, or false (read once)
local function source(name)
  if sources[name] == nil then
    local f = io.open(M.ExamplesDir .. "/" .. name .. ".lua", "rb")
    sources[name] = f and f:read("*a") or false
    if f then f:close() end
  end
  return sources[name]
end
function Do.script(name, settings)
  local text = Own[name] and "local S = " .. value_text(settings) .. "\n" .. Own[name] or source(name)
  if not text then return end
  local data = scriptdata.get()
  data[name] = settings
  settings.hold = false
  scripts.load(name, text)      -- (one loaded already is replaced)
end
local function unload_examples()
  for _, e in ipairs(Examples) do Do.unload(e[1]) end
end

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
  -- (the example scripts drawn after the rest, so that a seed's other steps are as they were)
  if R(2) == 1 then
    for _ = 1, R(3) do
      local e = Examples[R(#Examples)]
      local step = { "script", e[1], {} }
      for _, s in ipairs(e[2]) do
        if type(s[2]) == "table" then step[3][s[1]] = pick(s[2]) else step[3][s[1]] = R(0, s[2]) end
      end
      if R(4) == 1 then step = { "unload", e[1] } end
      table.insert(list, R(#list + 1), step)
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
  unload_examples()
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
  Do.unload "fuzzsequence"
  local scripted = false
  for _, e in ipairs(Examples) do scripted = scripted or scripts.is_loaded(e[1]) end
  wait(scripted and M.ScriptSettle or M.Settle)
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
    if step[i] ~= nil then out[#out + 1] = value_text(step[i]) end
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
    unload_examples()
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
