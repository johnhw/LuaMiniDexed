-- How long notes wait on the Pi while something else is done, whatever the synth core: from the
-- interrupt that brings a note's MIDI to Lua taking it (midi.lua's latency), a note on or off every
-- 10 ms from a timer; and whether a chunk of audio came late. Each row is one thing done all the
-- time, or again and again, while the notes play.
--
-- Usage: tools/deploy.py put tests/hw/notelag.lua lua/notelag.lua, a reset (the card's files
-- are listed as Lua starts), then on the console:
--   lua require("notelag").run()           every row: three minutes and a half, and "notelag done" at the end
--   lua require("notelag").run("menu|FTP") the rows with one of these in their names
-- A row's "wait" is the longest time between two looks at the queue: what a note that came at the
-- worst moment would have waited (the notes, 10 ms apart, may miss it); then how many such times
-- were over 2, 5 and 10 ms. "In" is what took most of the worst: a part of the main loop
-- (main.tasks; a job's step by the name it ends with, a timed task or a hook by its file and line), "C++" what is outside Lua. "jit": the traces
-- LuaJIT compiled, the longest in us, and how often it threw all away. The last column: the longest
-- run of each part over 2 ms.
-- A line below it: how long the jobs took, all told (a save, a load), so that notes are not served by a save that
-- takes for ever.
-- A row whose name begins with "FTP" only waits: copy files both ways meanwhile, from a computer.
-- The core sampler: soundfonts on the card whose names begin with notelag (large ones) are read
-- as the notes play.
-- It changes voices and plays: reset afterwards. The files it writes (SD:/notelag*, a performance
-- "notelag" by the path that it was given, checkpoint "notelag") are removed at the end, and what MIDI
-- learn had learnt is put back. All of them are in SD:/notelag.left meanwhile: after a run that was cut
-- short the next one, or lua require("notelag").clean(), does it.
local ffi, bit, config, json = require "ffi", require "bit", require "config", require "json"
local hooks = require "hooks"
local events, jobs = require "events", require "jobs"
local main, midi, native = require "main", require "midi", require "native"
local performance, remote, sched = require "performance", require "remote", require("sched").own
local menu, console, osc = require "menu", require "console", require "osc"
local checkpoint, learn = require "checkpoint", require "learn"
local screen, datafile = require "screen", require "datafile"
local lfs, perffile = require "lfs", require "perffile"
local scripts = require "scripts"
local upload = require "upload"
local core, synth = require("cores").first, require "synth"

local M = {}

local Every = 10                        -- ms between the notes (a timer's tick)
local Scratch = "SD:/notelag.json"
local tgs = native.md_tg_count()

---------------------------------------------------------------------------
-- What took the time

local now = function() return tonumber(native.md_clock_us()) end

local S = {}                            -- this row's
local function clear()
  S = { looked = nil, part = "", part_us = 0, worst = 0, worst_in = "", over2 = 0, over5 = 0, over10 = 0,
        parts = {}, jobs = 0, jobs_us = 0, traces = 0, trace_us = 0, flushes = 0 }
end
clear()

local function took(name, us)
  if us > S.part_us then S.part, S.part_us = name, us end
  if us > 2000 and us > (S.parts[name] or 0) then S.parts[name] = us end
end

local drain, hooks_call, undo_watch = events.drain, hooks.call, {}
local last_end
local inner, inner_us                   -- what took longest within this part: a timed task, a hook
local function look()
  local t = now()
  if S.looked then
    local us = t - S.looked
    if us > S.worst then S.worst, S.worst_in = us, S.part end
    if us > 2000 then S.over2 = S.over2 + 1 end
    if us > 5000 then S.over5 = S.over5 + 1 end
    if us > 10000 then S.over10 = S.over10 + 1 end
  end
  drain()
  S.looked = now()
  S.part, S.part_us = "", 0
  if jobs.busy() then S.job_from = S.job_from or S.looked
  elseif S.job_from then
    S.jobs, S.jobs_us, S.job_from = S.jobs + 1, S.jobs_us + S.looked - S.job_from, nil
  end
end

local trace_from
local function on_trace(what)
  if what == "start" then trace_from = now()
  elseif what == "flush" then S.flushes = S.flushes + 1
  elseif trace_from then
    S.traces = S.traces + (what == "stop" and 1 or 0)
    S.trace_us = math.max(S.trace_us, now() - trace_from)
    trace_from = nil
  end
end

local names = setmetatable({}, { __mode = "k" })      -- [fn] = "remote:512"
local function name_of(fn)
  if not names[fn] then
    local info = debug.getinfo(fn, "S")
    names[fn] = ("%s:%d"):format(info.short_src:match("([^/]*)%.lua$") or info.short_src, info.linedefined)
  end
  return names[fn]
end

local function timed(fn, t0, ...)
  local us = now() - t0
  if us > inner_us then inner, inner_us = fn, us end
  return ...
end

local function watch()
  events.drain = look
  hooks.call = function(entry, where, fn, ...)
    if not inner_us then return hooks_call(entry, where, fn, ...) end
    return timed(fn, now(), hooks_call(entry, where, fn, ...))
  end
  for i, task in ipairs(main.tasks) do
    local name, fn = task[1], task[2]
    undo_watch[#undo_watch + 1] = function() task[2] = fn end
    task[2] = function()
      local t0 = now()
      if last_end then took("C++", t0 - last_end) last_end = nil end
      local doing = name == "performance" and jobs.busy()
      if doing then jobs.step_us = {} end
      inner, inner_us = nil, 0
      fn()
      local us = now() - t0
      local part = name
      if doing then part = "job: " .. (next(jobs.step_us) or "waits")
      elseif us > 1000 and inner_us > us / 2 then part = name .. " " .. name_of(inner) end
      inner_us = nil
      if name ~= "events" then took(part, us) end
      if i == #main.tasks then last_end = now() end
    end
  end
  local step_us = jobs.step_us
  undo_watch[#undo_watch + 1] = function() jobs.step_us = step_us end
  jit.attach(on_trace, "trace")
end

local function unwatch()
  jit.attach(on_trace)
  events.drain, hooks.call = drain, hooks_call
  for _, fn in ipairs(undo_watch) do fn() end
  undo_watch, last_end = {}, nil
end

---------------------------------------------------------------------------
-- What is done

local fonts = {}                        -- the banks of the soundfonts for this
for b = 1, core.MaxBank do
  if synth.bank_valid(b) and synth.bank_name(b):match("^notelag%d$") then fonts[#fonts + 1] = b end
end

-- As a patch editor asks (upload.lua's GET)
local function get(what)
  upload.sysex("ttyS1", ffi.new("uint8_t[7]", { 0xF0, 0x7D, 0x4D, 0x44, upload.Commands.get, what, 0xF7 }), 7, 0)
end

-- Where every list and value of the menus is, to be gone through in turn (but for what acts as it is opened: Save)
local function places()
  local list = {}
  local function walk(path, depth)
    if not menu.go(path) then return end
    local names = {}
    for _, it in ipairs(menu.list().items or {}) do
      if not menu.acts(it) then names[#names + 1] = { tostring(it.name), it.menu ~= nil } end
    end
    for _, n in ipairs(names) do
      local where = (path == "/" and "" or path) .. "/" .. n[1]
      if not where:match("^/TG%d+") or where:match("^/TG1$") or where:match("^/TG1/") then
        list[#list + 1] = where
        if n[2] and depth < 4 then walk(where, depth + 1) end
      end
    end
  end
  walk("/", 1)
  return list
end

local function event(name, n) for _ = 1, n or 1 do menu.event(name) end end

local function key(name, ...) return console.execute(name:format(...)) end

local list, garbage
local Dir = "SD:/notelag"

-- What is to be removed, and MIDI learn's file as it was: on the card before any of it is written
local Left = Dir .. ".left"
local left = { remove = {} }
local function leaves(path)
  left.remove[#left.remove + 1] = path
  assert(datafile.write(Left, "return " .. datafile.serialize(left) .. "\n"))
end

function M.clean()
  local text = datafile.read(Left)
  local was = text and datafile.run(text, Left, {}) or { remove = {} }
  local bad = 0
  for _, path in ipairs(was.remove) do
    os.remove(path)
    if lfs.attributes(path) then bad = bad + 1 print("notelag: LEFT ON THE CARD: " .. path)
    elseif path:find(perffile.Dir, 1, true) == 1 then hooks.run("file.changed", path, "delete") end  -- (listed again)
  end
  if was.learnt then datafile.write(learn.File, was.learnt) end
  if bad == 0 then os.remove(Left) end
  left = { remove = {} }
  return bad == 0
end

-- { what, seconds, how often (ms), fn(count), before, after }
local count = 0
local bent                              -- the bends' times
local chosen                            -- the performance select channel, as it was
M.Tests = {
  { "nothing else", 5 },
  { "a voice loaded, each TG in turn", 5, 20, function(n)
    synth.load_bank_voice(n % tgs + 1, 1, math.floor(n / tgs) % math.min(core.PerBank, 16) + 1)
  end },
  { "a voice loaded on every TG at once", 5, 250, function(n)
    for tg = 1, tgs do synth.load_bank_voice(tg, 1, (n + tg) % math.min(core.PerBank, 16) + 1) end
  end },
  { "the voice banks gone through", 5, 50, function(n)
    local banks = synth.bank_numbers(1)
    if banks[1] then synth.load_bank_voice(1, banks[n % #banks + 1], n % core.PerBank + 1) end
  end },
  { "the performance loaded", 6, 1500, function() performance.reload() end },
  { "performances turned through in the menu", 8, 400, function() event "up" end,
    function() menu.go "/Performance/Load" event "select" end },
  { "a performance load undone, and redone", 8, 1600, function(n)
    if n % 2 == 0 then menu.undo() else menu.redo() end
  end },
  { "the performance written to the card", 6, 1500, function() performance.export(Scratch) end },
  { "the performance saved", 6, 1500, function() performance.save_as(false) end,
    function()
      performance.save_new("notelag", function(ok, why)
        if ok then leaves(performance.where().path) else print("notelag: not saved: " .. tostring(why)) end
      end)
    end },
  { "a checkpoint saved", 5, 1200, function() checkpoint.save "notelag" end },
  { "a checkpoint restored", 6, 1500, function() checkpoint.load "notelag" end },
  { "every menu opened", 8, 20, function(n) menu.go(list[n % #list + 1]) end,
    function() list = places() end },
  { "a value turned in the menu", 5, 10, function(n) event(n % 100 < 50 and "up" or "down") end,
    function() menu.go "/TG1/Volume" event "select" end },
  { "the voice turned in the menu", 6, 60, function() event "program_up" end, function() menu.go "/TG1/Voice" end },
  { "the voices of all TGs changed, undone", 5, 500, function(n)
    if n % 2 == 0 then menu.go "/TG1/Voice" event "bank_up" else menu.undo() end
  end },
  { "a program change on 16 channels at once", 6, 300, function(n)
    for ch = 0, 15 do midi.play(0xC0 + ch, (n + ch) % 16) end
  end, function() for tg = 1, tgs do synth.set(tg, "channel", (tg - 1) % 16 + 1) end end },
  -- (compared with its file to the last TG, the one that was changed)
  { "a program change for the performance that plays", 6, 1500, function()
    performance.program(performance.current() - 1)
  end, function()
    synth.set(tgs, "volume", synth.get(tgs, "volume") == 50 and 60 or 50)
    chosen = performance.state.select_channel
    performance.state.select_channel = 16
  end, function() performance.state.select_channel = chosen end },
  { "MIDI learn", 6, 1000, function(n)
    menu.go "/TG1/Volume"
    learn.arm()
    for i = 0, 3 do midi.play(0xB0, 14 + n % 18, 10 + n % 90 + 5 * i) end       -- (a knob that moves: learnt 0.4 s later)
  end },
  { "a control moved, 1 kHz", 5, 5, function(n) for i = 1, 5 do midi.play(0xB0, 1, (n * 5 + i) % 128) end end },
  { "chords held, the pitch bent on 16 channels", 6, 10, function(n)     -- (each waits for a TG that is being played)
    for ch = 0, 15 do
      local t0 = now()
      midi.play(0xE0 + ch, 0, (n * 3 + ch) % 128)
      local us = now() - t0
      bent.n, bent.us, bent.most = bent.n + 1, bent.us + us, math.max(bent.most, us)
      if us > 20 then bent.over = bent.over + 1 end
    end
  end, function()
    bent = { n = 0, us = 0, most = 0, over = 0 }
    for ch = 0, 15 do for key = 40, 70, 2 do midi.play(0x90 + ch, key, 90) end end
  end, function()
    print(("  a bend: %.2f us on average, %d at most, %d of %d over 20"):format(bent.us / math.max(1, bent.n), bent.most, bent.over, bent.n))
    for ch = 0, 15 do midi.play(0xE0 + ch, 0, 64) for key = 40, 70, 2 do midi.play(0x80 + ch, key, 0) end end
  end },
  { "OSC, 32 messages at once", 5, 50, function(n)
    for i = 1, 32 do osc.run(("/tg%d/volume"):format(i % tgs + 1), (n + i) % 128) end
  end },
  { "a setting changed", 5, 200, function(n) config.set("midi.learn_pickup", n % 2 == 0) end },
  { "500 timed tasks at once", 5, 100, function() for _ = 1, 500 do sched.after(20, function() end) end end },
  { "a script loaded", 6, 400, function(n)
    local name = "notelag" .. n % 2 + 1
    assert(scripts.load(name, assert(datafile.read("SD:/" .. name .. ".lua"))))
  end,
    function()
      local text = {}
      for i = 1, 400 do text[i] = ("do local function f(a, b) return { a, b, a + b, name = 'f%d' } end f(1, 2) end"):format(i) end
      for i = 1, 2 do datafile.write(Dir .. i .. ".lua", table.concat(text, "\n")) end
    end,
    function() for i = 1, 2 do scripts.unload("notelag" .. i) end end },
  { "much garbage made", 5, 2, function()
    garbage = {}
    for i = 1, 300 do garbage[i] = { i, "x" .. i } end
  end },
  { "the garbage collector, a cycle after another", 5, 1, function() collectgarbage("step", 1) end },
  { "the console: stats, state, perf", 5, 300, function(n) key(({ "stats", "state", "perf", "lua 1" })[n % 4 + 1]) end },
  { "its description asked for over MIDI", 5, 1000, function() get(1) end },
  { "the performance asked for over MIDI", 5, 1500, function() get(0) end },
  { "every value watched over MIDI", 5, 2000, function()
    local all = {}
    for tg = 1, tgs do all[tg] = "tg" .. tg .. "." end
    remote.ask("ttyS1", 0, 1, json.encode { watch = all, text = true, seconds = 3 })
  end },
  { "FTP", 12 },
}
local Tests = M.Tests
if screen.size() > 0 then
  Tests[#Tests + 1] = { "HDMI: the help page opened and closed", 5, 400, function(n)
    local help = require "help"
    if n % 2 == 0 then help.open() else help.close() end
  end, nil, function() require("help").close() end }
  Tests[#Tests + 1] = { "HDMI: the menus gone through", 6, 30, function(n) menu.go(list[n % #list + 1]) end,
    function() list = list or places() end }
end
if synth.library then                   -- (what is in SD:/sysex/library: again each time)
  Tests[#Tests + 1] = { "the library of voices read", 8, 500, function()
    local L = synth.library()
    if L.ready() then hooks.run("file.changed", "SD:/sysex/library/x.syx", "write") end
    L.open()
  end }
  Tests[#Tests + 1] = { "voices of the library played in turn", 5, 100, function(n)
    local L = synth.library()
    if L.count() > 0 then L.play(1, (n * 1999) % L.count() + 1) end
  end }
  Tests[#Tests + 1] = { "the collector, with the library in memory", 5, 1, function() collectgarbage("step", 1) end }
end
for i = 1, math.min(2, #fonts) do       -- (in turn, with others between: read again each time)
  Tests[#Tests + 1] = { "a large soundfont read: " .. synth.bank_name(fonts[i]), 9, 20000, function()
    synth.load_bank_voice(tgs, fonts[i], 1)
  end }
end

Tests[#Tests + 1] = { "all that was compiled thrown away", 5, 500, function() jit.flush() end }

local function say(...) print(string.format(...)) end

-- How much LuaJIT has compiled: at maxtrace (or a full maxmcode) it throws all away
local function compiled()
  local ju, n, bytes = require "jit.util", 0, 0
  for tr = 1, 65535 do
    local mc = ju.tracemc(tr)
    if mc then n, bytes = n + 1, bytes + #mc elseif tr > 8000 then break end
  end
  say("compiled: %d traces, %d KB of code", n, bytes / 1024)
end

local over
function over()
  if jobs.busy() then sched.after(100, over) return end        -- (what is being written)
  unwatch()
  M.clean()
  say("Lua's memory: %d KB", collectgarbage "count")
  for _, e in ipairs(require("blackbox").events()) do say("%.1f s: %s", e.time, e.text) end
  print "notelag done"
end

local function run(tests, i)
  local t = tests[i]
  if not t then return over() end
  if t[5] then
    local ok, err = pcall(t[5])
    if not ok then say("%s, first: %s", t[1], tostring(err)) end
  end
  sched.after(t[5] and 1500 or 100, function()        -- (what that began is over)
    count = 0
    local slow = {}                     -- its own that took over 8 ms: which, and what else there was
    local function go()
      local t0, traces, flushes, kb = now(), S.traces, S.flushes, collectgarbage "count"
      local ok, err = pcall(t[4], count)
      if not ok and count == 0 then say("%s: %s", t[1], tostring(err)) end
      local us = now() - t0
      if us > 8000 and #slow < 8 then
        slow[#slow + 1] = ("the %dth %.1f ms (%d traces, %d flushes, %d to %d KB, menu at %s)"):format(count, us / 1000,
          S.traces - traces, S.flushes - flushes, kb, collectgarbage "count", menu.path())
      end
      count = count + 1
    end
    print("notelag: " .. t[1])                  -- (for who copies files meanwhile)
    midi.reset_latency()
    native.md_audio_chunk_max(1)
    local late = native.md_audio_underruns()
    clear()
    native.test.md_test_midi_gen("ttyS1", Every, t[2] * 1000 / Every)
    local again = t[4] and sched.every(t[3], go)
    if t[4] then go() end
    sched.after(t[2] * 1000 + 100, function()
      if again then again:cancel() end
      local l, parts = midi.latency, {}
      for name, us in pairs(S.parts) do parts[#parts + 1] = ("%s %.1f"):format(name, us / 1000) end
      table.sort(parts)
      say("| %-44s %5d %6d %7s %6d | %6d %4d %4d %4d %-16s | %4d %5d %2d | %5d %d | %s", t[1], l.count,
          l.sum / math.max(1, l.count), "<" .. midi.percentile(0.99), l.max, S.worst, S.over2, S.over5, S.over10,
          S.worst_in, S.traces, S.trace_us, S.flushes, native.md_audio_chunk_max(0),
          native.md_audio_underruns() - late, table.concat(parts, ", "))
      if S.jobs > 0 then say("  %d times at work with jobs, %.0f ms each", S.jobs, S.jobs_us / S.jobs / 1000) end
      for _, text in ipairs(slow) do say("  %s", text) end
      if t[6] then t[6]() end
      if i == #tests - 1 then compiled() end
      sched.after(1500, function() run(tests, i + 1) end)
    end)
  end)
end

function M.run(only)
  local tests = {}
  M.clean()                             -- (a run that was cut short)
  left.learnt = datafile.read(learn.File) or nil
  for _, path in ipairs { Scratch, checkpoint.Dir .. "/notelag.lua", Dir .. "1.lua", Dir .. "2.lua" } do leaves(path) end
  jit.flush()                           -- (each run from the same: none compiled)
  for _, t in ipairs(Tests) do
    local wanted = not only
    for part in (only or ""):gmatch("[^|]+") do wanted = wanted or t[1]:find(part, 1, true) end
    if wanted then tests[#tests + 1] = t end
  end
  local _, us = config.audio_chunk(config.current)
  say("%s, %d TGs; a chunk is %d us", core.Name, tgs, us)
  say("| %-44s %5s %6s %7s %6s | %6s %4s %4s %4s %-16s | %4s %5s %2s | %5s %s | %s", "us", "notes", "mean", "99%",
      "most", "wait", ">2", ">5", ">10", "in", "jit", "most", "fl", "chunk", "late", "ms, the longest of each")
  watch()
  run(tests, 1)
end

return M
