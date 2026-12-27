-- Test of the layouts of the HDMI screen that lie over each other (screen.lua's
-- "Layouts", panels.overlay), and of who has the PC keyboard's keys meanwhile
-- (pckeyboard.take, leave). Run with the console command "test layouts".
--
--   1. Scripts' layouts, of panes and of panels: when one goes the one before is back,
--      whichever goes first; the setting's under them all; screen.layout() with nil.
--   2. A layout of panes with a page over it: the same pane objects after, with what was
--      in them, and what was written, cleared and printed meanwhile.
--   3. Pages over each other: closed in any order, changed while under another; a script's
--      layout ends them.
--   4. The keys: each lets go of its own only; one that gives a key back; the dashboard's
--      Lua console going does not take them from another; none is left with a page that has gone.
--   5. The walkthrough on the screen: N and Esc come to it, also from the screen's console.
--   6. A widget too slow at every frame stops alone: the layout's task goes on.
-- The hash covers each check's name and result.

local ffi = require "ffi"
local N = require "native"
local T = N.test
local screen = require "screen"
local panels = require "panels"
local hooks = require "hooks"
local sched = require "sched"
local help = require "help"
local page = require "pinsafe.page"
local pckeyboard = require "pckeyboard"
local K = require "keycodes"
local sc = require "screenconsole"
local view = require "consoleview"
local config = require "config"
local fault = require "fault"
local hash = require "tests.hash"
local screentest = require "tests.screentest"

local M = {}

function M.run(log)
  if not screentest.available(log) then return false end
  local h = hash.new()
  local failed = 0
  local function check(what, got, want)
    local ok = got == want
    h:add(what .. (ok and " ok" or " FAILED"))
    if not ok then
      failed = failed + 1
      log(("FAILED: %s: %s (want %s)"):format(what, tostring(got), tostring(want)))
    end
  end

  local notes = 0
  local kbd = pckeyboard.new(function(m) if m[0] >= 0x90 then notes = notes + 1 end end)
  local report = ffi.new("uint8_t[8]")
  local function press(code)
    report[1] = code
    kbd(report, 7)
    report[1] = 0
    kbd(report, 7)
  end
  local function plays()                -- (Z plays its note)
    local before = notes
    press(K.letter "Z")
    return notes > before
  end
  local function frames(n) for _ = 1, n or 4 do T.md_test_screen_run(50, 0) end end
  local function by(owner, fn, ...)     -- (as a script's)
    local ok, a, b = hooks.as(owner, fn, ...)
    if not ok then error(a, 0) end
    return a, b
  end
  local function panel(name) return { name = name, title = name, widgets = { panels.label(name) } } end
  local function panes()
    return { { name = "t", kind = "text", x = 2, y = 2, w = 20, h = 3 },
             { name = "p", kind = "log", x = 30, y = 2, w = 20, h = 4, level = "none" } }
  end
  local function text(pane, row) return (pane:read(0, row, pane.w):gsub("%s+$", "")) end
  local function printed(pane)
    local out = {}
    for r = 0, pane.h - 1 do
      local s = text(pane, r)
      if s ~= "" then out[#out + 1] = s end
    end
    return table.concat(out, ",")
  end

  local function on_screen()
    -- 1. scripts' layouts
    screen.layout()
    check("the setting's", screen.pane "log" ~= nil, true)
    by("t_a", panels.show, panel "a")
    by("t_b", panels.show, panel "b")
    by("t_c", screen.layout, panes())
    check("the last is shown", screen.pane "t" ~= nil and panels.get "b" == nil, true)
    check("whose it is", screen.layout_owner(), "t_c")
    hooks.release("t_b")
    check("one under it goes: nothing changes", screen.pane "t" ~= nil, true)
    hooks.release("t_c")
    check("it goes: the one still there is back", panels.get "a" ~= nil and screen.layout_owner(), "t_a")
    check("and drawn", screen.background:read(0, 0, 192):find(" a ", 1, true) ~= nil, true)
    by("t_c", screen.layout, panes())
    by("t_c", panels.show, panel "c")
    hooks.release("t_c")
    check("a script has one: not its own before", panels.get "a" ~= nil, true)
    by("t_b", screen.layout)
    check("a script asks for the setting's", screen.pane "log" ~= nil, true)
    hooks.release("t_b")
    check("and goes", panels.get "a" ~= nil, true)
    local ok = by("t_b", screen.layout, { { x = 0, y = 0, w = 0, h = 0 } })
    check("one refused changes nothing", ok == nil and panels.get "a" ~= nil and screen.layout_owner(), "t_a")
    hooks.release("t_a")
    check("the last goes: the setting's", screen.pane "log" ~= nil and screen.layout_owner(), nil)
    by("t_a", panels.show, panel "a")
    screen.layout()
    hooks.release("t_a")
    check("the console's screen.layout(): the setting's", screen.pane "log" ~= nil, true)

    -- 2. a page over panes
    by("t_a", screen.layout, panes())
    local t, p = screen.pane "t", screen.pane "p"
    t:put(0, 0, "before")
    t:put(0, 1, "stays")
    p:print("one")
    frames()
    local cover = panels.overlay()
    check("a page over them", cover:open(panel "page"), true)
    check("the panes are not gone", t.gone, nil)
    check("a script finds its own", by("t_a", screen.pane, "t"), t)
    check("another does not", by("t_b", screen.pane, "t"), nil)
    t:put(0, 0, "after ", "bright_red")
    t:put(18, 2, "cut at the edge")
    check("what is there now", (t:read(0, 0, 7)), "after  ")
    p:print("two")
    p:print("three", nil, nil, "key")
    p:print("four", nil, nil, "key")
    check("nothing of it on the page", screen.background:read(2, 2, 5):find("after", 1, true), nil)
    check("closed", cover:close(), true)
    frames()
    check("the same pane", screen.pane "t", t)
    check("its text", text(t, 0) .. "," .. text(t, 1) .. "," .. t:read(16, 2, 4), "after,stays,  cu")
    check("in its colours", select(2, t:read(0, 0, 1))[1], screen.colours.bright_red)
    check("the lines printed", printed(p), "one,two,four")
    cover:open(panel "page")
    t:clear("white", "blue")
    p:clear()
    p:print("new")
    cover:close()
    frames()
    check("cleared meanwhile", text(t, 0) .. select(2, t:read(0, 0, 1))[1], tostring(screen.attr("white", "blue")))
    check("a log cleared meanwhile", printed(p), "new")
    cover:open(panel "page")
    hooks.release("t_a")
    check("its script goes under a page: the page stays", cover:shown() and t.gone, true)
    cover:close()
    check("then the setting's", screen.pane "log" ~= nil, true)

    -- the setting's own panes, that a script fills
    config.set("screen.panes", { { name = "mine", kind = "text", x = 1, y = 1, w = 20, h = 3 } })
    local mine = screen.pane "mine"
    mine:put(0, 0, "the setting's")
    cover:open(panel "page")
    mine:put(0, 1, "meanwhile")
    cover:close()
    check("the setting's panes, too", screen.pane "mine" == mine and text(mine, 0) .. "," .. text(mine, 1),
          "the setting's,meanwhile")
    cover:open(panel "page")
    config.set("screen.panes", nil)
    check("another setting under the page: the page stays", cover:shown() and mine.gone, true)
    cover:close()
    check("and is there after", screen.pane "log" ~= nil and screen.pane "mine", nil)

    -- 3. pages over each other
    by("t_a", panels.show, panel "a")
    local one, two = panels.overlay(), panels.overlay()
    one:open(panel "one")
    two:open(panel "two")
    check("two pages: the last on top", two:shown() and not one:shown() and one.is_open, true)
    one:update(panel "changed")
    check("one changes under the other", panels.get "two" ~= nil and panels.get "changed" == nil, true)
    two:close()
    check("and is there as it is now", panels.get "changed" ~= nil and one:shown(), true)
    two:open(panel "two")
    one:close()
    check("the one under goes: the other stays", panels.get "two" ~= nil, true)
    one:open(panel "one")
    two:open(panel "two again")
    check("opened again: on top", two:shown() and panels.get "two again" ~= nil, true)
    by("t_b", panels.show, panel "b")
    check("a script's layout ends them", one.is_open or two.is_open, false)
    check("and is shown", panels.get "b" ~= nil, true)
    hooks.release("t_b")
    check("it goes: what was before, no page", panels.get "a" ~= nil, true)
    check("closed twice does nothing", two:close() and panels.get "a" ~= nil, true)

    -- 4. the keys
    local got
    local function handler(name, uses)
      return { key = function() got = name return uses end, repeats = function() return false end }
    end
    local x, y = handler("x", true), handler("y", false)
    check("no one has them: a note", plays(), true)
    pckeyboard.take(x)
    check("one has them: none", plays() or got, "x")
    pckeyboard.take(y)
    check("one that gives it back: a note", plays() and got, "y")
    pckeyboard.leave(x)
    check("the one under lets go: nothing changes", pckeyboard.focus, y)
    pckeyboard.leave(y)
    check("no one again", pckeyboard.focus, nil)

    by("t_a", panels.show, { name = "con", widgets = { panels.console() } })
    pckeyboard.take(x)
    one:open(panel "one")
    check("the console goes under a page: another's keys stay", pckeyboard.focus, x)
    one:close()
    pckeyboard.leave(x)
    sc.focus(true)
    pckeyboard.take(x)
    one:open(panel "one")
    pckeyboard.leave(x)
    check("the console's keys go with it", pckeyboard.focus, nil)
    one:close()
    check("and it does not think that it has them", sc.focused(), pckeyboard.focus ~= nil)
    sc.focus(false)

    config.set("screen.margin_x", 4)
    help.open()
    check("the help: no notes", plays(), false)
    local cut = 0
    for _, name in ipairs(help.Pages) do
      local column = panels.get("help." .. name[1])
      for _, w in ipairs(column.spec.widgets) do
        if #screen.cells(w.text) > column.iw - 2 * column.pad then cut = cut + 1 end
      end
      if #column.spec.widgets > column.ih then cut = cut + 1 end
    end
    check("and all of its lines fit", cut, 0)
    config.set("screen.margin_x", 0)
    by("t_b", panels.show, panel "b")
    check("a layout takes the screen: the keys play at once", plays(), true)
    help.open()
    help.open()
    help.close()
    check("the help again, and closed", plays() and pckeyboard.focus, nil)

    local found = { { id = "a", area = "Knob", level = "bad", text = "is wrong", fix = { "do this" } } }
    page.show(found, "1 wrong", {})
    check("the wiring's page: notes play", plays() and page.shown(), true)
    press(K.F1)
    check("F1 opens the help over it", help.shown(), true)
    page.show(found, "2 wrong", {})
    check("the findings change under it", help.shown() and page.shown(), true)
    page.close()
    check("its time is up: the help stays", help.shown(), true)
    page.show(found, "3 wrong", {})
    help.open()
    press(K.Escape)
    check("Esc closes the help alone", not help.shown() and page.shown(), true)
    press(K.Escape)
    check("Esc closes the page", page.shown() or pckeyboard.focus ~= nil, false)
    check("and a note plays", plays(), true)
    view.open()
    help.open()
    check("the help over the whole screen's console", sc.viewing(), false)
    view.open()
    check("that console again", sc.viewing() and sc.focused() and not help.shown(), true)
    press(K.F11)
    check("and back", sc.focused() or sc.viewing() or pckeyboard.focus ~= nil, false)

    -- 5. the walkthrough, on a made-up Pi
    by("t_a", panels.show, { name = "con", widgets = { panels.console() } })
    local guide = require "pinsafe.guide"
    local ended = false
    local nothing = setmetatable({}, { __index = function() return 0 end })
    local shared = { kept = {}, result = function() return nil end, findings = function() return {} end,
      watching = function() return { moved = nothing, followed = nothing, spare = {}, knobs = {}, pressed = {} } end,
      picture = function() return { "the header" } end, report_lines = function() return {} end,
      serial_console = function() return true end, serial_errors = function() return nil end,
      changed = function() end, rewired = function() end, opening = function() page.close() end,
      ended = function() ended = true end }
    local save = require("logging").save
    require("logging").save = function() end
    local function pass(ms) screentest.until_(function() sched.run() return false end, ms) end
    for _, from in ipairs { "the dashboard", "its console" } do
      sc.focus(from == "its console")
      check("the walkthrough from " .. from, guide.start(shared), true)
      screentest.until_(function() sched.run() return panels.get "wiring.step" ~= nil end, 3000)
      pass(50)
      check("its page", panels.get "wiring.step" ~= nil, true)
      check("its keys play nothing", plays(), false)
      press(K.Escape)
      check("Esc ends it", guide.running() or not ended, false)
      check("the dashboard, and its keys", panels.get "con" ~= nil and not sc.focused() and plays(), true)
      ended = false
    end
    require("logging").save = save

    -- 6. a widget that is too slow each time, in a layout of a script's
    local slow_ms, late = fault.SlowMs, panels.SlowMs
    fault.SlowMs, panels.SlowMs = 20, 10
    local good, slow, beside = 0, 0, 0
    by("t_b", panels.show, { cols = {
      { name = "g", widgets = { panels.value("n", function() good = good + 1 return good end, { every = 0 }) } },
      { name = "s", widgets = { panels.row(panels.value("n", function()
          slow = slow + 1
          local t0 = fault.clock()
          while fault.clock() - t0 < 30000 do end
          return slow
        end, { every = 0 }), panels.value("m", function() beside = beside + 1 return beside end, { every = 0 })) } } } })
    pass(1500)
    local at, next_to = good, beside
    pass(1000)
    check("the slow one is stopped", slow > 0 and slow < 10, true)
    check("the others go on", good - at > 5, true)
    check("and the one beside it", beside - next_to > 5, true)
    fault.SlowMs, panels.SlowMs = slow_ms, late
    hooks.release("t_b")
    hooks.release("t_a")
  end

  screentest.held(on_screen, 0)
  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
