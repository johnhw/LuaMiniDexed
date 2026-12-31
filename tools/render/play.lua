-- play.lua: plays a score on the simulated Pi and records it (render.sh puts it on the card and runs it there).
--
-- A score is a MIDI file, which smfplay.lua plays; or a Lua file that returns a table:
--   { length = 12,                   seconds recorded (default: to the last event, and render.sh's tail)
--     tail = 4,                      seconds after the last event
--     { at = 0, note = 60, vel = 100, len = 2, ch = 1 },      a note
--     { at = 0, notes = { 48, 55, 64 }, vel = 90, len = 4 },  a chord
--     { at = 1, cc = 1, value = 64, ch = 1 },                 a CC
--     { at = 1, cc = 1, value = 0, to = 127, over = 3 },      a CC swept (without value: from where it is)
--     { at = 2, aftertouch = 80 }, { at = 2, bend = -4096 }, { at = 2, program = 5 },
--     { at = 3, call = function() ... end },                  anything a script can do
--   }
-- ch: 1 unless said. Times in seconds. Or it returns a function, which is given { wait = fn(seconds), input =
-- midi.input, say = fn(format, ...), time = fn() -> the seconds recorded }, and plays as it likes until it returns.
--
-- All comes in as from a keyboard called "render", so every hook, script and route has it.

local config = require "config"
local midi = require "midi"
local native = require "native"
local performance = require "performance"
local record = require "record"
local sched = require("sched").own
local synth = require "synth"

local function say(...) print("render: " .. (...):format(select(2, ...))) end

-- The rest in one coroutine: wait() lets the main loop go on
local task
local function resume()
  local ok, err = coroutine.resume(task)
  if not ok then
    say("%s", tostring(err))
    native.md_exit(1)
  end
end
local function wait(seconds)
  sched.after(seconds * 1000, resume)
  coroutine.yield()
end
local function wait_for(what, seconds, fn)
  for _ = 1, seconds * 100 do
    if fn() then return end
    wait(0.01)
  end
  error(what .. ": not within " .. seconds .. " s", 0)
end

local Device = "render"
local at_cc = {}                        -- [channel * 128 + cc] = its value
local function control(ch, cc, value)
  at_cc[ch * 128 + cc] = value
  midi.input(Device, 0xB0 + ch - 1, cc, value)
end

-- The events of a score: { at (s), fn } each, in order, and the seconds that the last one is at
local function events_of(score)
  local list, last = {}, 0
  local function add(at, fn)
    list[#list + 1] = { at = at, fn = fn, seq = #list }
    last = math.max(last, at)
  end
  for _, e in ipairs(score) do
    local ch, at = e.ch or 1, e.at or 0
    if e.note or e.notes then
      for _, note in ipairs(e.notes or { e.note }) do
        add(at, function() midi.input(Device, 0x90 + ch - 1, note, e.vel or 100) end)
        if e.len then add(at + e.len, function() midi.input(Device, 0x80 + ch - 1, note, 0) end) end
      end
    elseif e.cc and e.over then
      local steps, from = math.max(1, math.floor(e.over * 100)), e.value
      for i = 0, steps do
        add(at + e.over * i / steps, function()
          from = from or at_cc[ch * 128 + e.cc] or 0
          control(ch, e.cc, math.floor(from + (e.to - from) * i / steps + 0.5))
        end)
      end
    elseif e.cc then add(at, function() control(ch, e.cc, e.value) end)
    elseif e.aftertouch then add(at, function() midi.input(Device, 0xD0 + ch - 1, e.aftertouch) end)
    elseif e.program then add(at, function() midi.input(Device, 0xC0 + ch - 1, e.program) end)
    elseif e.bend then
      add(at, function() midi.input(Device, 0xE0 + ch - 1, (e.bend + 8192) % 128, math.floor((e.bend + 8192) / 128)) end)
    elseif e.call then add(at, e.call) end
  end
  table.sort(list, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.seq < b.seq end)
  return list, last
end

local function play_events(score, tail)
  local list, last = events_of(score)
  local began = sched.now()
  local function till(at)
    local left = at - (sched.now() - began) / 1e6
    if left > 0 then wait(left) end
  end
  for _, e in ipairs(list) do
    till(e.at)
    e.fn()
  end
  till(score.length or last + (score.tail or tail))
end

local function play_file(path, tail)
  local smfplay = require "smfplay"
  local ok, why = smfplay.play(path)
  if not ok then error(tostring(why), 0) end
  repeat wait(0.05) until smfplay.status().state == "stopped"
  wait(tail)
end

local function run(opts)
  -- the performance, its scripts and what its synths prepare (a second more, as nobody says when all is there)
  wait_for("the performance", 60, function() return not performance.busy() end)
  wait(1)
  if opts.solo ~= "" then
    local keep = {}
    for n in opts.solo:gmatch "%d+" do keep[tonumber(n)] = true end
    for tg = 1, synth.tg_count() do if not keep[tg] then synth.set(tg, "channel", "off") end end
  end

  local peaks = {}
  local meter = sched.every(2, function()
    for tg = 1, synth.tg_count() do peaks[tg] = math.max(peaks[tg] or 0, native.md_tg_peak(tg)) end
  end)
  assert(record.start())
  if opts.score:find "%.mid$" then play_file(opts.score, opts.tail)
  else
    local score = assert(loadfile(opts.score))()
    if type(score) == "function" then
      score { wait = wait, input = midi.input, say = say, time = function() return record.status().recorded end }
    else play_events(score, opts.tail) end
  end
  local seconds = record.status().recorded
  assert(record.stop())
  meter:cancel()
  wait_for("the recording", 600, function() return record.status().state == "saved" end)
  local s = record.status()

  -- (what is wrong, quiet or not: a voice that is not there, a setting that is none)
  for _, problem in ipairs(require("fault").problems) do say("%s: %s", problem.where, problem.text) end
  if not opts.quiet then
    say("%.1f s at %d Hz, %d TGs", seconds, config.current.sound.sample_rate, synth.tg_count())
    local function db(x) return 20 * math.log10(x) end
    for tg, peak in ipairs(peaks) do
      if peak > 1e-5 then say("  TG %-2d  peak %6.1f dB, before the mixer", tg, db(peak)) end
    end
    say("  mix    peak %6.1f dB%s", s.peak > 0 and db(s.peak) or -200, s.clips > 0 and (", %d samples clipped"):format(s.clips) or "")
  end
  say("done")
  native.md_exit(0)
end

return function(opts)
  task = coroutine.create(function() run(opts) end)
  resume()
end
