-- Test of switching panels off and on (panels.set_enabled, enabled). Run
-- with the console command "test panelsoff".
--
-- With the log held off the panes, a layout of three panels: "vals" (a
-- value whose source counts its calls), "msgs" (a log printed to) and
-- "keep" (a value, never switched off).
--   1. All on: the panes are there, the source is read as frames pass.
--   2. "vals" and "msgs" off: laid out again with fewer panes, none of
--      theirs; their titles say "(off)", their insides are blank (the
--      panel's background); the source is not read any more, prints to
--      "msgs" are dropped; "keep" goes on.
--   3. Off holds for a new layout (panels.show again).
--   4. On again: their panes and widgets are back, the source read again.
--   5. Refusals: a name not a string; a name no layout has is only noted.
--   6. Off by two scripts: on again once both are gone.
-- The hash covers the cells after each part.

local N = require "native"
local T = N.test
local screen = require "screen"
local panels = require "panels"
local hooks = require "hooks"
local hash = require "tests.hash"
local screentest = require "tests.screentest"

local M = {}

function M.run(log)
  if not screentest.available(log) then return false end
  local h = hash.new()
  local failed = 0
  local function check(ok, what)
    if not ok then
      failed = failed + 1
      log("FAILED: " .. what)
    end
  end

  screentest.held(function()
    local reads, kept = 0, 0
    local function layout()
      return { cols = {
        { name = "vals", title = "Values", widgets = {
          panels.value("Count", function() reads = reads + 1; return reads end, { every = 1 }) } },
        { name = "msgs", title = "Messages", widgets = { panels.log { level = "none" } } },
        { name = "keep", title = "Kept", widgets = {
          panels.value("Kept", function() kept = kept + 1; return kept end, { every = 1 }) } },
      } }
    end
    local function title_row(name)
      local p = panels.get(name)
      return screen.background:read(p.x, p.y, p.w)
    end
    local function blank_inside(name)
      local p = panels.get(name)
      for r = 0, p.ih - 1 do
        local chars, attrs = screen.background:read(p.ix, p.iy + r, p.iw)
        if chars ~= (" "):rep(p.iw) then return false end
      end
      return true
    end

    -- 1. all on
    check(panels.enabled("vals") and panels.enabled("msgs"), "all on at the start")
    check(panels.show(layout()), "a layout")
    local panes_on = #screen.panes
    check(panes_on == 3 and screen.pane("vals.widgets") and screen.pane("msgs.log"), ("its panes (%d)"):format(panes_on))
    reads, kept = 0, 0
    panels.update(5)
    check(reads > 0 and kept > 0, ("the sources read (%d, %d)"):format(reads, kept))
    panels.get("msgs"):print("one")
    T.md_test_screen_run(100, 0)
    h:add(T.md_test_screen_hash())

    -- 2. two off
    check(panels.set_enabled("vals", false), "vals off")
    check(panels.set_enabled("msgs", false), "msgs off")
    check(not panels.enabled("vals") and not panels.enabled("msgs") and panels.enabled("keep"), "enabled()")
    check(#screen.panes == 1 and not screen.pane("vals.widgets") and not screen.pane("msgs.log")
          and screen.pane("keep.widgets"), ("their panes gone (%d left)"):format(#screen.panes))
    check(title_row("vals"):find("Values (off)", 1, true), "the title says off: " .. title_row("vals"))
    check(title_row("msgs"):find("Messages (off)", 1, true), "the title says off: " .. title_row("msgs"))
    check(blank_inside("vals") and blank_inside("msgs"), "blank inside")
    reads, kept = 0, 0
    panels.update(5)
    check(reads == 0, ("the source of a panel off is not read (%d)"):format(reads))
    check(kept > 0, "a panel on goes on")
    local ok, err = pcall(function() panels.get("msgs"):print("dropped") end)
    check(ok, "a print to a panel off is dropped: " .. tostring(err))
    T.md_test_screen_run(100, 0)
    h:add(T.md_test_screen_hash())

    -- 3. it holds for a new layout
    check(panels.show(layout()), "the layout again")
    check(#screen.panes == 1 and not panels.enabled("vals"), "still off after a new layout")
    check(panels.set_enabled("vals", false), "off again: no change")

    -- 4. on again
    check(panels.set_enabled("vals", true), "vals on")
    check(panels.set_enabled("msgs", true), "msgs on")
    check(panels.enabled("vals") and panels.enabled("msgs") and #screen.panes == panes_on,
          ("the panes back (%d)"):format(#screen.panes))
    check(title_row("vals"):find("Values", 1, true) and not title_row("vals"):find("(off)", 1, true), "the title back")
    reads = 0
    panels.update(5)
    check(reads > 0, "the source read again")
    check(pcall(function() panels.get("msgs"):print("two") end), "the log printed to again")
    T.md_test_screen_run(100, 0)
    local msgs = screen.pane "msgs.log"
    check(msgs:read(0, msgs.h - 2, 3) == "one" and msgs:read(0, msgs.h - 1, 3) == "two", "what was printed before is back")
    h:add(T.md_test_screen_hash())

    -- 5. refusals
    local got, why = panels.set_enabled(42, false)
    check(got == nil and type(why) == "string", "a name not a string: " .. tostring(why))
    check(panels.set_enabled("nosuch", false) and not panels.enabled("nosuch"),
          "a name no layout has: noted")
    check(panels.set_enabled("nosuch", true) and panels.enabled("nosuch"), "and on again")

    -- 6. switched off by two scripts
    hooks.as("t_a", panels.set_enabled, "vals", false)
    hooks.as("t_b", panels.set_enabled, "vals", false)
    hooks.release("t_b")
    check(not panels.enabled("vals") and not screen.pane("vals.widgets"), "one script gone: still off")
    hooks.release("t_a")
    check(panels.enabled("vals") and screen.pane("vals.widgets"), "both gone: on")
  end)
  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
