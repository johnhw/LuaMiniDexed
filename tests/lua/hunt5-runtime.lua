-- Test of the faults the fifth bug hunt found in the Lua runtime (December
-- 2026), each as it would have shown: run with the console command
-- "test hunt5-runtime".
--
--   transpose      a script's note off handler that fails takes its note on
--                  handler with it: later notes do not hang; its midi.panic
--                  handler is told; its other hooks stay
--   half changed   a handler that changes a note on and then fails: the note
--                  plays as it came, and ends
--   notes          a script unloaded, replaced or failing between its note
--                  on and its note off leaves no note held
--   globals        a script's forgotten local is its own global, kept over a
--                  reload; the real ones are put back by scripts.restore_globals,
--                  what is in Lua's libraries too
--   unload         one cut short after the script's own unload() can be asked for
--                  again (it was "being unloaded" until Lua was reset)
--   module         one of the user's own that a script requires goes with the
--                  script, its hooks and tasks too, and is read again
--   input, exit    io.read, io.lines and io.stdin give nothing, os.exit is an
--                  error (they stopped the Pi)
--   files          a file a script left open can be renamed, and 30 of them
--                  do not keep the next from opening
--   stopped        a script stopped by the watchdog where nothing could put
--                  things back (main.interrupted) goes; MiniDexed's own
--                  periodic task runs on
--   refused        an order that is not a number, a SysEx entry without
--                  bytes; an error object that cannot be shown
--
-- Leaves TG 1 as the performance had it, silent.

local N = require "native"
local S = require "synth"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

function M.run(log)
  local h = hash.new()
  local failed, count = 0, 0
  local function check(cond, what)
    count = count + 1
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end
  local function section(name, fn)
    local ok, err = pcall(fn)
    if not ok then check(false, name .. ": " .. tostring(err):gsub("^.-:%d+: ", "")) end
  end
  local hooks, midi, scripts = require "hooks", require "midi", require "scripts"
  local sched = require "sched"

  local channel = S.get(1, "channel")
  S.set(1, "channel", 16)
  local function input(status, d1, d2) midi.input("umidi1", status + 15, d1, d2) end
  -- TG 1's keys down
  local function down()
    wait_ms(20)
    return select(2, S.voice_count(1))
  end
  local function strike(note)
    input(0x90, note, 100)
    local d = down()
    input(0x80, note, 0)
    return d, down()
  end
  local function load(source) assert(scripts.load("t_h5", source)) end

  section("transpose", function()
    load([[
      local hooks = require "hooks"
      local held = {}
      hooks.on("midi.note_on", function(ch, n, v, m) held[n] = { to = n + 12 } m.data[1] = n + 12 end)
      hooks.on("midi.note_off", function(ch, n, v, m) m.data[1] = held[n].to held[n] = nil end)
      hooks.on("midi.panic", function(ch, cc, device) _G.t_h5_panic = device end)
      hooks.on("tick", function() end)
    ]])
    local d, after = strike(60)
    check(d == 1 and after == 0, "transpose: a note plays and ends")
    input(0x80, 61, 0)                  -- (its key was down as the script loaded)
    check(not hooks.lists["midi.note_on"], "transpose: its note on handler goes with its note off's")
    check(_G.t_h5_panic == "script", "transpose: its midi.panic handler is told")
    local left = 0
    for note = 60, 63 do
      d, after = strike(note)
      left = left + after
    end
    check(d == 1 and left == 0, "transpose: the notes after end (" .. left .. " held)")
    check(hooks.lists.tick ~= nil, "transpose: its other hooks stay")
    scripts.unload("t_h5")
    _G.t_h5_panic = nil
  end)

  section("half changed", function()
    load([[require("hooks").on("midi.note_on", function(ch, n, v, m) m.data[1] = n + 12 error("late") end)]])
    local d, after = strike(60)
    check(d == 1 and after == 0, "half changed: the note plays and ends (" .. d .. ", " .. after .. ")")
    scripts.unload("t_h5")
  end)

  section("notes", function()
    local play = [[
      local midi = require "midi"
      midi.note_on(16, 60, 100) midi.note_on(16, 60, 100) midi.note_on(16, 64, 100)
      midi.note_off(16, 64)
    ]]
    load(play)
    check(down() > 0, "notes: held while it is loaded")
    scripts.unload("t_h5")
    check(down() == 0, "notes: unloaded, none held")
    load(play .. "midi.note_on(16, 67, 100, 15)")
    scripts.unload("t_h5")
    check(down() == 0, "notes: one still to start neither")
    load(play)
    load("return 1")
    check(down() == 0, "notes: replaced, none held")
    scripts.unload("t_h5")
    load([[
      local midi = require "midi"
      require("sched").after(0, function() midi.note_on(16, 60, 100) error("between") end)
    ]])
    wait_ms(2)
    sched.run()
    check(down() == 0, "notes: a task that fails after its note on, none held")
    scripts.unload("t_h5")
    -- the same for one TG's notes, and those put in as from a device; a pedal too
    local pedals = require("ffi").new("unsigned[1]")
    local function holds()              -- a key or a pedal
      local keys = down()
      N.md_tg_voice_count(1, nil, pedals)
      return keys > 0 or pedals[0] ~= 0
    end
    for _, x in ipairs {
      { "synth.note_on", 'require("synth").note_on(1, 60, 100)' },
      { "midi.input", 'require("midi").input("t_h5", 0x9F, 60, 100)' },
      { "a pedal", 'require("midi").control(16, 64, 127)' },
    } do
      load(x[2])
      check(holds(), "notes: " .. x[1] .. ": held")
      scripts.unload("t_h5")
      check(not holds(), "notes: " .. x[1] .. ": none held once it is unloaded")
    end
    -- what came in from a bridge, let go by its name
    midi.input("t_bridge", 0x9F, 62, 100)
    midi.input("t_bridge", 0xBF, 64, 127)
    check(holds(), "notes: a bridge's held")
    midi.release("t_bridge")
    check(not holds(), "notes: a bridge's let go")
  end)

  section("globals", function()
    local real = type
    load('type = "saw" count = (count or 0) + 1')
    check(_G.type == real, "globals: a script's own")
    load('count = (count or 0) + 1')
    check(scripts.globals.t_h5.count == 2, "globals: kept over a reload")
    scripts.unload("t_h5")
    rawset(_G, "next", 1)
    scripts.restore_globals()
    check(real(next) == "function", "globals: put back")
    local remove = table.remove
    load("table.remove = function() end")
    scripts.unload("t_h5")
    check(table.remove ~= remove, "globals: a library's function replaced")
    scripts.restore_globals()
    check(table.remove == remove, "globals: a library's function put back")
  end)

  section("unload", function()
    load([[
      require("hooks").on("tick", function() end)
      return { unload = function() rawset(_G, "t_h5_unloads", (rawget(_G, "t_h5_unloads") or 0) + 1) end }
    ]])
    local release = hooks.remove_owner
    hooks.remove_owner = function() error("stopped") end        -- (as the watchdog's stop)
    local ok = pcall(scripts.unload, "t_h5")
    hooks.remove_owner = release
    check(not ok and scripts.is_loaded("t_h5"), "unload: cut short")
    check(scripts.load("t_h5", "return 1") == true, "unload: a new version loads")
    check(not (hooks.list().tick and table.concat(hooks.list().tick, " "):find("t_h5:", 1, true)),
      "unload: the old one's hook is gone")
    check(rawget(_G, "t_h5_unloads") == 1, "unload: its unload() ran once")
    rawset(_G, "t_h5_unloads", nil)
    scripts.unload("t_h5")
  end)

  section("module", function()
    local loads, ticks = 0, 0
    package.preload.t_h5_mod = function()
      loads = loads + 1
      require("hooks").on("tick", function() ticks = ticks + 1 end, { name = "mod" })
      require("sched").every(1, function() end, "t_h5 mod")
      return { n = loads }
    end
    load([[local m = require "t_h5_mod" assert(m == require "t_h5_mod") return m]])
    hooks.run("tick", 0)
    check(loads == 1 and ticks == 1, "module: loaded once by a script, and it runs")
    scripts.unload("t_h5")
    hooks.run("tick", 0)
    check(ticks == 1, "module: gone with the script")
    load([[return require "t_h5_mod"]])
    check(loads == 2 and scripts.loaded.t_h5.exports.n == 2, "module: read again")
    scripts.unload("t_h5")
    check(package.loaded.t_h5_mod == nil, "module: nobody else's")
    require("t_h5_mod")                 -- (as startup.lua, the console: everybody's)
    load([[return require "t_h5_mod"]])
    check(scripts.loaded.t_h5.exports == package.loaded.t_h5_mod, "module: one loaded before the scripts is shared")
    scripts.unload("t_h5")
    check(hooks.off("tick", "mod"), "module: and stays")
    for _, t in ipairs(sched.list()) do if sched.describe(t):find("t_h5 mod", 1, true) then t:cancel() end end
    package.preload.t_h5_mod, package.loaded.t_h5_mod = nil, nil
  end)

  section("input, exit", function()
    check(io.read() == nil and io.stdin:read("*a") == nil, "input: none")
    local lines = 0
    for _ in io.lines() do lines = lines + 1 end
    check(lines == 0, "input: no lines")
    check(pcall(os.exit) == false, "exit: an error")
  end)

  section("files", function()
    local a, b = "SD:/hunt5a.txt", "SD:/hunt5b.txt"
    local f = assert(io.open(a, "w"))
    f:write("x")
    f:close()
    for _ = 1, 30 do io.open(a) end
    f = io.open(a)
    check(f ~= nil, "files: the 31st opens")
    if f then f:close() end
    io.open(a)
    check(os.rename(a, b), "files: one left open is renamed")
    os.remove(a)
    os.remove(b)
  end)

  section("stopped", function()
    load('require("hooks").on("tick", function() end)')
    hooks.current = "t_h5"              -- (as a pass stopped in its handler leaves it)
    require("main").interrupted()
    check(not scripts.is_loaded("t_h5") and hooks.current == nil, "stopped: the script goes")
    -- stopped in a task's run: it is out of the heap
    local q = sched.new(function() return 0 end)
    local task = q:every(5, function() end)
    q.heap, task.index, q.running = {}, nil, task
    q:recover()
    check(q:list()[1] == task and q.running == nil, "stopped: MiniDexed's task runs on")
  end)

  section("refused", function()
    check(not pcall(hooks.on, "tick", function() end, { order = "first" }), "refused: an order")
    check(not pcall(midi.add_sysex, {}), "refused: a SysEx entry")
    local ok, err = scripts.load("t_h5",
      "error(setmetatable({}, { __tostring = function() return 5 end }))")
    check(ok == nil and type(err) == "string", "refused: an error that cannot be shown")
  end)

  scripts.unload("t_h5")
  scripts.errors.t_h5 = nil
  S.set(1, "channel", channel)
  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
