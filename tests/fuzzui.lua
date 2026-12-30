-- Fuzz the HDMI screen's UI in QEMU (tests/run-fuzz.sh ui puts this on the
-- card as SD:/lua/tests/fuzzui.lua): a PC keyboard's reports at random (keys
-- held and let go, modifiers, F12 to the console and back, typing), MIDI
-- notes for the meters and the keys, and the layout turned over under it:
-- the examples' layouts shown and unloaded, panels switched off and on,
-- themes, screen.fps and the margins changed, splashes. A few things a
-- main-loop pass, from a timed task.
--
-- Then the checks a player relies on: no trap (after Esc, F12 and Home the
-- keys play notes again and the menus are at Home), one widget's faults
-- stopping only it, no note held after a panic, the errors caught (by
-- where: each is a bug to look at); and, logged only, the slowest of each
-- kind of event and the main loop's longest pass.
--
-- Typed at the console: no "=", ":", brackets or quotes (a line run is
-- Lua: names and arithmetic only, so nothing is set or called).
--
--   fuzzui.start(seconds, seed, per_tick)
--   fuzzui.report()   logs the results, last "fuzzui: verdict PASS" or
--                     "fuzzui: verdict FAIL (why)"

local N = require "native"
local ffi = require "ffi"
local bit = require "bit"
local S = require "synth"
local midi = require "midi"
local fault = require "fault"
local sched = require "sched"
local fuzzlib = require "tests.fuzzlib"
local config = require "config"
local console = require "console"
local screen = require "screen"
local panels = require "panels"
local scripts = require "scripts"
local keycodes = require "keycodes"
local pckeyboard = require "pckeyboard"
local screenconsole = require "screenconsole"
local menu = require "menu"

local M = {}

local K = keycodes
local r
local Examples = { "hdmilayout", "hdmistatus" }
local Themes = { "default", "plain", "midnight", "neon", "ember", "no_such" }

-- Keys by weight: the ones that move about many times
local Nav = { K.Up, K.Down, K.Left, K.Right, K.Enter, K.Escape, K.Backspace, K.Delete,
              K.Home, K.End, K.PageUp, K.PageDown, K.Tab, K.F12, K.F11 }
local Typing = {}               -- letters, digits, space, . + - * / ,
for c in ("abcdefghijklmnopqrstuvwxyz0123456789"):gmatch(".") do
  Typing[#Typing + 1] = c:match("%d") and K.digit(c) or K.letter(c:upper())
end
for _, code in ipairs({ 0x2C, 0x37, 0x2D, 0x38, K.Comma, K.KeypadPlus, K.KeypadMinus,
                        K.KeypadEnter }) do
  Typing[#Typing + 1] = code
end
local Unsafe = { [0x2E] = true, [0x33] = true, [0x2F] = true, [0x30] = true, [0x34] = true,
                 [0x26] = true, [0x27] = true }   -- = ; [ ] ' ( ): not while the console types

local stats = { reports = 0, notes = 0, layouts = 0, ticks = 0, slowest = 0, emitted = 0 }
local slow = {}
local task, stop_at, memory0, faults0, slow_ms, cancel
local finished                  -- the task came to its end
local report = ffi.new("uint8_t[8]")
local down = {}                 -- codes held now
local kbd

-- (a list's nil: NONE, since # does not count a nil at either end)
local NONE = {}
local function pick(list)
  local v = list[r(1, #list)]
  if v == NONE then return nil end
  return v
end

local function timed(what, fn, ...)
  local t0 = fault.clock()
  local ok, err = pcall(fn, ...)
  local us = fault.clock() - t0
  if us > (slow[what] or 0) then slow[what] = us end
  if not ok then
    stats.thrown = (stats.thrown or 0) + 1
    local key = what .. ": " .. tostring(err)
    stats.throws = stats.throws or {}
    stats.throws[key] = (stats.throws[key] or 0) + 1
  end
end

local function send(mods)
  report[0] = mods
  for i = 1, 6 do report[i] = down[i] or 0 end
  report[7] = 0
  stats.reports = stats.reports + 1
  timed(("report %02X+%02X%s"):format(down[#down] or 0, mods, screenconsole.focused() and " console" or ""),
        kbd, report, 8)
end

local function a_code()
  local x = r(1, 100)
  local code
  if x <= 50 then code = pick(Nav)
  elseif x <= 92 then code = pick(Typing)
  elseif x <= 96 then code = r(0, 255)
  else code = 0x01 end            -- ErrorRollOver
  if screenconsole.focused() and Unsafe[code] then code = K.Escape end
  if not screenconsole.focused() and (code == 0x2E or code == 0x33) then code = K.Up end
  return code
end

local function a_mods()
  local x = r(1, 20)
  if x <= 12 then return 0 end
  if x <= 14 then return K.Shift end
  if x <= 16 then return K.Ctrl end
  if x <= 17 then return K.Alt end
  if x <= 18 then return bit.bor(K.Ctrl, K.Shift) end
  return r(0, 255)
end

local function keys()
  local x = r(1, 10)
  if x <= 5 or #down == 0 then          -- press one (with what is held)
    if #down < 6 then down[#down + 1] = a_code() end
    send(a_mods())
    if r(1, 3) > 1 then                 -- mostly let go at once
      table.remove(down)
      send(0)
    end
  elseif x <= 8 then                    -- let one go
    table.remove(down, r(1, #down))
    send(0)
  elseif x == 9 then                    -- all six slots, or the same code twice
    local c = a_code()
    for i = 1, 6 do down[i] = r(1, 2) == 1 and c or a_code() end
    send(a_mods())
  else                                  -- everything let go
    for i = #down, 1, -1 do down[i] = nil end
    send(0)
  end
end

local function notes()
  local ch, n = r(0, 3), r(21, 108)
  if r(1, 2) == 1 then midi.input(nil, 0x90 + ch, n, r(1, 127))
  else midi.input(nil, 0x80 + ch, n, 0) end
  stats.notes = stats.notes + 1
end

local function load_example(name)
  if scripts.is_loaded(name) then return scripts.unload(name) end
  local f = io.open("SD:/examples/" .. name .. ".lua", "rb")
  if not f then return end
  local source = f:read("*a")
  f:close()
  return scripts.load(name, source)
end

-- Sources and options a script could give by mistake, and a canary: a
-- widget beside them that must go on updating
local Junk = {
  function() return nil end, function() return 0 / 0 end, function() return math.huge end,
  function() return -math.huge end, function() return 1e300 end, function() return -1 end,
  function() return "abc" end, function() return {} end, function() return true end,
  function() error("boom") end,
  function() error(setmetatable({}, { __tostring = function() error("tostring") end })) end,
  function() return ("\195\169"):rep(3000) end, function() return "\0\1\27[2J" end,
  function() return setmetatable({}, { __tostring = function() error("tostring") end }) end,
}
local Formats = { NONE, "%d", "%s %s", "%99999d",
                  function(v) return ("%.1f"):format(v) end, function() error("format") end,
                  function() return {} end, function() return ("x"):rep(100000) end }
local Widths = { NONE, 1, 7.5, -2, 0, 1e9, 0 / 0, "3" }
local canary = 0

local function hostile(titled)
  local P = panels
  local list = {}
  local function add(fn, ...)
    local ok, w = pcall(fn, ...)
    if ok then list[#list + 1] = w end
  end
  add(P.value, "v", pick(Junk), { format = pick(Formats), label_width = pick(Widths),
                                  width = pick(Widths), every = 1 })
  add(P.bar, "b", pick(Junk), { format = pick(Formats), every = 1 })
  add(P.vu, "u", pick(Junk), { every = 1 })
  add(P.indicators, { { "a", pick(Junk) }, { "b", pick(Junk) } }, { columns = pick(Widths) })
  add(P.channels, pick(Junk), { heading = pick({ "ch", 5, NONE }) })
  add(P.table, { { heading = pick({ "h", 5, NONE }), fn = pick(Junk), format = pick(Formats),
                   width = pick(Widths), align = pick({ "right", "up", NONE }) },
                 { fn = pick(Junk), colours = pick({ { { 0, "red" } }, NONE }) } },
        { count = pick({ 3, 40, -1, 0 / 0, 1e9, pick(Junk) }), lines = pick({ 3, 0 }),   -- (some lines: the keys come after)
          page = r(0, 50), every = 1 })
  add(P.keys, { rows = r(1, 3), source = function(st, lv)
    st[200], st[-1], lv[1000], st[60], lv[60] = 3, 3, 300, pick({ 3, 2, 1, "x", 0 / 0 }), 0 / 0
  end })
  return { rows = {
    { name = "hostile", title = titled and "hostile" or pick({ "hostile", 5, NONE }), pad = r(0, 3),
      widgets = list },
    { size = 4, name = "canary", widgets = { P.value("c", function() canary = canary + 1; return canary end,
                                                     { every = 1 }) } },
    { name = "menu", widgets = { P.menu({}) } },
  } }
end

local function churn()
  local x = r(1, 100)
  stats.layouts = stats.layouts + 1
  if x <= 25 then timed("example", load_example, pick(Examples))
  elseif x <= 40 then
    timed("set_enabled", panels.set_enabled, pick({ "menu", "log", "console", "status", "keys",
                                                     "no_such" }), r(1, 2) == 1)
  elseif x <= 55 then timed("theme", panels.set_theme, pick(Themes))
  elseif x <= 70 then timed("fps", config.set, "screen.fps", pick({ 1, 5, 15, 30, 60, 120 }))
  elseif x <= 80 then
    timed("margins", config.set, "screen.margin_x", r(0, 12))
    timed("margins", config.set, "screen.margin_y", r(0, 6))
  elseif x <= 85 then timed("splash", screen.splash, "SD:/pictures/logo.lua", r(0, 300))
  elseif x <= 88 then timed("stop", panels.stop)
  elseif x <= 94 then timed("hostile", panels.show, hostile())
  else timed("relayout", panels.show, { panels.menu({}), panels.console({}) })
  end
end

local function one()
  local x = r(1, 100)
  if x <= 70 then keys()
  elseif x <= 92 then notes()
  else churn() end
end

-- What it makes go wrong on purpose, as run-fuzz.sh finds it in the log (plain text): the hostile panel's sources and widgets
M.Expected = { "panels hostile " }

-- The failures that count: the errors caught but the hostile panel's, and what was thrown
local function failures() return (stats.thrown or 0) + fuzzlib.faults() end

local steps, run                -- fuzzlib's: each step from a seed of its own

-- Steps played again, as the report gives them (a test of a failure)
function M.replay(list) run:replay(list) end

-- verbose: a step number, from which each is logged (true: from the first)
function M.start(seconds, seed, per_tick, verbose)
  steps = fuzzlib.steps(seed or 1)
  r = steps.r
  run = fuzzlib.runner("fuzzui", steps, one, failures)
  fuzzlib.meant(M.Expected)
  run.verbose = verbose == true and 1 or verbose
  kbd = pckeyboard.new(function() stats.emitted = stats.emitted + 1 end)
  collectgarbage()
  memory0 = collectgarbage("count")
  faults0 = 0
  for _, n in pairs(fault.counts) do faults0 = faults0 + n end
  N.md_loop_stats(nil, 1)
  load_example("hdmilayout")
  -- (a widget stopped for being slow is tested by test panels; here a busy
  -- host, QEMU's, would stop the menu now and then)
  slow_ms, panels.SlowMs = panels.SlowMs, 1000
  -- (Ctrl+C in the screen's console drops the commands that wait, and with them the one that asks for this
  -- report: counted here, no more. Test screencon has what it does)
  cancel, console.cancel = console.cancel, function() stats.cancels = (stats.cancels or 0) + 1 end
  stop_at = sched.now() + (seconds or 60) * 1e6
  finished = false
  task = sched.own.every(5, function()       -- (own: a System Reset, from a fuzz beside it, does not cancel it)
    if sched.now() >= stop_at then finished = true return false end
    local t0 = fault.clock()
    run:tick(per_tick or 3)
    stats.slowest = math.max(stats.slowest, fault.clock() - t0)
    stats.ticks = stats.ticks + 1
  end)
end

local function down_notes()
  local n = 0
  for tg = 1, N.md_tg_count() do n = n + select(2, S.voice_count(tg)) end
  return n
end

local function press(code, mods)
  down = { code }
  send(mods or 0)
  down = {}
  send(0)
end

function M.report(log)
  if slow_ms then panels.SlowMs, slow_ms = slow_ms, nil end
  if cancel then console.cancel, cancel = cancel, nil end
  log = log or print
  local fails = {}
  local function need(ok, what) if not ok then fails[#fails + 1] = what end end
  local why = run:report(log)    -- (first: what it watched, and a failure made short)
  need(why == nil, why)
  need(stats.ticks < 1000 or stats.reports > 0 and stats.notes > 0 and stats.layouts > 0, "a kind of step never played")
  -- (done: it came to its end; one that was cancelled, by a System Reset say, played on no more)
  local state = finished and "done" or sched.now() >= stop_at and "cancelled before its end" or "still running"
  need(finished, "the task " .. state)
  log(("fuzzui: %d ticks, %d reports, %d notes, %d layout changes; slowest tick %d us; task %s")
    :format(stats.ticks, stats.reports, stats.notes, stats.layouts, stats.slowest,
      state))
  local info = ffi.new("md_loop_info")
  N.md_loop_stats(info, 0)
  local screen_info = ffi.new("md_screen_info")
  N.md_screen_stats(screen_info, 0)
  log(("fuzzui: main loop: %d passes, longest %d us (synth %d, Lua %d, screen %d)")
    :format(info.passes, info.pass_worst, info.synth_worst, info.lua_worst, screen_info.worst_us))
  -- (the hostile panel's sources and widgets fail on purpose: counted apart)
  for where, n in pairs(fault.counts) do log(("fuzzui: errors at %s: %d"):format(where, n)) end
  local faults = fuzzlib.faults()
  log(("fuzzui: errors caught: %d (before: %d; made on purpose: %d)")
    :format(faults, faults0, fuzzlib.meant_count()))
  need(faults == 0, "errors caught")
  for what, n in pairs(stats.throws or {}) do log(("fuzzui: thrown %dx: %s"):format(n, what)) end
  log(("fuzzui: thrown: %d"):format(stats.thrown or 0))
  need(not stats.thrown, "thrown")
  local kinds = {}
  for what in pairs(slow) do kinds[#kinds + 1] = what end
  table.sort(kinds, function(a, b) return slow[a] > slow[b] end)
  for i = 1, math.min(25, #kinds) do log(("fuzzui: slowest %s: %d us"):format(kinds[i], slow[kinds[i]])) end
  local seen = {}
  for _, p in ipairs(fault.problems) do
    local key = p.where .. ": " .. p.text
    if not seen[key] then seen[key] = true; log("fuzzui: problem " .. key) end
  end

  -- One widget's faults stop that widget, not the panels: the canary goes on
  local ok, err = panels.show(hostile(true))
  local c0 = canary
  local threw = 0
  for _ = 1, 10 do
    if not pcall(panels.update, 1) then threw = threw + 1 end
  end
  log(("fuzzui: hostile panels shown: %s; updates thrown: %d; canary updated: %s")
    :format(tostring(ok or err), threw, tostring(canary - c0 >= 10)))
  need(threw == 0 and canary - c0 >= 10, "one widget's faults stopped the others")

  -- No trap: everything let go, out of whatever is open, then a note key plays
  for i = #down, 1, -1 do down[i] = nil end
  send(0)
  if not scripts.is_loaded("hdmilayout") then load_example("hdmilayout") end
  local ui = require "ui"
  if ui.locked() then                   -- (Lock is an item of the menus: the keys do nothing till it is opened)
    log("fuzzui: the panel was locked")
    ui.unlock()
  end
  for _ = 1, 8 do press(K.Escape) end
  if screenconsole.viewing() then press(K.F11) end
  if screenconsole.focused() then press(K.F12) end
  log(("fuzzui: console focused after Esc, F12: %s; pckeyboard.focus %s")
    :format(tostring(screenconsole.focused()), tostring(pckeyboard.focus)))
  need(not screenconsole.focused() and pckeyboard.focus == nil, "the keys trapped")
  press(K.Home)
  log(("fuzzui: menus at Home: %s"):format(menu.path()))
  need(menu.path() == "/", "the menus not at Home")
  local e0 = stats.emitted
  press(K.letter "Z")
  log(("fuzzui: a note key plays after: %s"):format(tostring(stats.emitted - e0 == 2)))
  need(stats.emitted - e0 == 2, "no note from a note key")
  midi.input(nil, 0xB0, 123, 0)
  require("actions").run("panic")
  local held = down_notes()
  log(("fuzzui: notes down after panic: %d"):format(held))
  need(held == 0, "notes down after panic")
  menu.event("home")
  collectgarbage()
  log(("fuzzui: Lua memory %d KB, was %d KB"):format(collectgarbage("count"), memory0))
  log("fuzzui: verdict " .. (#fails == 0 and "PASS" or "FAIL (" .. table.concat(fails, "; ") .. ")"))
end

return M
