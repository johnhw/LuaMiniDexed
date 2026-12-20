-- Test of the screen's Lua console (screenconsole.lua, lineedit.lua,
-- panels.console; notes/hdmi-menu.md §12.1). Run with the console command
-- "test screencon".
--
--   1. The line editor alone: typing, moving by character and word, the
--      Ctrl keys, history (the line typed kept), the view scrolled sideways.
--   2. A panel with panels.console(): the console attached; its input row
--      dim with its hint. Keys through pckeyboard (as a USB keyboard's):
--      a note before F12; F12 takes the keys (no notes); a line typed,
--      edited and run: its echo and value in the pane, a print, an error
--      in red, a chunk over two lines, a ":" command; history; Page Up;
--      Esc on an empty line gives the keys back (a note again); a relayout
--      typed there (panels.set_theme) keeps the keys with the console.
--   3. Another layout: the console detached and unfocused; the hook print
--      and the action console stay (MiniDexed's) and do nothing.
-- The hash covers each check's name and result.

local ffi = require "ffi"
local N = require "native"
local T = N.test
local screen = require "screen"
local panels = require "panels"
local config = require "config"
local sched = require "sched"
local pckeyboard = require "pckeyboard"
local hooks = require "hooks"
local actions = require "actions"
local keycodes = require "keycodes"
local lineedit = require "lineedit"
local sc = require "screenconsole"
local hash = require "tests.hash"

local M = {}

local K = keycodes
local Ctrl, Shift = 0x01, 0x02          -- (the left keys')
local letter = keycodes.letter

-- The key (and Shift) that types a character
local code_of = {}
for code, c in pairs(keycodes.Chars) do
  if code < 0x54 then           -- (not the keypad's)
    if c[1] and not code_of[c[1]] then code_of[c[1]] = { code, 0 } end
    if c[2] and not code_of[c[2]] then code_of[c[2]] = { code, Shift } end
  end
end

function M.run(log)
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

  -- the console's handler of the hook print, and the action console
  local function hooked()
    for _, e in ipairs(hooks.lists.print or {}) do
      if e.name == "screenconsole" then return true end
    end
    return false
  end
  local function has_console_action()
    for _, n in ipairs(actions.list()) do if n == "console" then return true end end
    return false
  end

  -- 1. the line editor
  local ed = lineedit.new()
  local function edtype(s) for ch in s:gmatch(".") do local k = code_of[ch]; ed:key(k[1], k[2]) end end
  edtype("foo bar baz")
  check("typed", ed.text .. "|" .. ed.pos, "foo bar baz|11")
  ed:key(K.Left, Ctrl)
  check("ctrl+left: a word back", ed.pos, 8)
  ed:key(K.Left, Ctrl); ed:key(letter "k", Ctrl)
  check("ctrl+k: to the end", ed.text, "foo ")
  ed:key(letter "w", Ctrl)
  check("ctrl+w: the word before", ed.text .. "|" .. ed.pos, "|0")
  edtype("1+2"); ed:key(letter "a", Ctrl); ed:key(K.Delete)
  check("ctrl+a, delete", ed.text .. "|" .. ed.pos, "+2|0")
  ed:key(letter "e", Ctrl); ed:key(K.Backspace)
  check("ctrl+e, backspace", ed.text, "+")
  ed:key(K.Right, Ctrl); ed:key(K.Home); edtype("x"); ed:key(K.End); edtype("y")
  check("home, end", ed.text, "x+y")
  check("enter", ed:key(K.Enter), "enter")
  check("esc", ed:key(K.Escape), "esc")
  check("submitted", ed:submit(), "x+y")
  edtype("second"); ed:submit()
  edtype("draft")
  ed:key(K.Up)
  check("up: the last line", ed.text, "second")
  ed:key(K.Up); ed:key(K.Up)
  check("up again: the first (and no further)", ed.text, "x+y")
  ed:key(K.Down); ed:key(K.Down)
  check("down: the line being typed, kept", ed.text, "draft")
  ed:key(letter "u", Ctrl)
  check("ctrl+u: to the start", ed.text, "")
  ed:set(("x"):rep(30) .. "END")
  local text, col = ed:view(10)
  check("a long line: its end in view", text .. "|" .. col, "xxxxxxEND|9")
  ed:key(K.Home)
  text, col = ed:view(10)
  check("home: its start", text .. "|" .. col, "xxxxxxxxxx|0")
  check("alt+a: not used", ed:key(letter "a", 0x04), false)

  -- 2. on the screen
  local s = screen.stats()
  if s.available == 0 then
    log("no screen (screen.enabled false, or no framebuffer)")
    return false
  end
  T.md_test_screen_hold(1)
  T.md_test_screen_clear()
  config.set("screen.margin_x", 0)
  config.set("screen.margin_y", 0)
  local ok, err = panels.show { cols = {
    { size = 60, name = "con", title = "Lua console", widgets = { panels.console() } },
    { name = "rest" } } }
  check("shown", ok, true)
  if not ok then log(tostring(err)) end
  local con = panels.get("con")
  check("an input pane", con.input_pane ~= nil, true)
  check("the hook print handled", hooked(), true)
  check("the action console", has_console_action(), true)
  check("F12 runs it", pckeyboard.Actions[K.F12], "console")
  local inp, out = con.input_pane, con.log_pane
  check("the input row: the panel's last", con.iy + con.ih - 1, 58)
  check("the log above it", out.h, 57)
  check("unfocused: the hint", (inp:read(0, 0, 18)), "> F12: Lua console")

  local notes = 0
  local kbd = pckeyboard.new(function() notes = notes + 1 end)
  local report = ffi.new("uint8_t[8]")
  local function press(code, mods)
    report[0], report[1] = mods or 0, code
    kbd(report, 8)
    report[0], report[1] = 0, 0
    kbd(report, 8)
  end
  local function typ(str) for ch in str:gmatch(".") do local k = code_of[ch]; press(k[1], k[2]) end end
  local function settle()
    for _ = 1, 3 do sched.run() end
    T.md_test_screen_run(200, 0)
  end
  -- the newest lines of the output, joined with |
  local function tail(n)
    local lines = {}
    for r = 0, out.h - 1 do
      local t = (out:read(0, r, out.w)):gsub("%s+$", "")
      if t ~= "" then lines[#lines + 1] = t end
    end
    local from = math.max(1, #lines - n + 1)
    return table.concat(lines, "|", from)
  end
  local function colour_of_line(textstart)
    for r = 0, out.h - 1 do
      if (out:read(0, r, #textstart)) == textstart then
        local _, a = out:read(0, r, 1)
        return a[1] % 256
      end
    end
  end

  press(letter "z")
  check("before F12: a note on and off", notes, 2)
  press(K.F12)
  check("F12: focused", sc.focused(), true)
  check("F12: the keys to the console", pckeyboard.focus ~= nil, true)
  press(letter "z")
  check("then no note", notes, 2)
  check("the key typed", (inp:read(0, 0, 4)), "> z ")
  local _, a = inp:read(3, 0, 1)
  check("the cursor: reversed", math.floor(a[1] / 256), screen.colour("bright_white"))
  press(K.Backspace)
  typ("1+2")
  press(K.Enter)
  settle()
  check("a value", tail(2), "> 1+2|3")
  check("the echo dim", colour_of_line("> 1+2"), screen.colour(sc.Colours.echo))
  check("the value in cyan", colour_of_line("3"), screen.colour("bright_cyan"))
  check("the line cleared", (inp:read(0, 0, 3)), ">  ")
  typ("print('hi', 42)")
  press(K.Enter)
  settle()
  check("a print", tail(2):match("^> print%('hi', 42%)|hi%s+42$") ~= nil, true)
  typ("error('boom')")
  press(K.Enter)
  settle()
  check("an error", tail(1), "boom")
  check("in red", colour_of_line("boom"), screen.colour("bright_red"))
  typ("function sq(x)")
  press(K.Enter)
  settle()
  check("a chunk not yet whole: more", (inp:read(0, 0, 3)), ">> ")
  typ("return x*x end")
  press(K.Enter)
  settle()
  typ("sq(12)")
  press(K.Enter)
  settle()
  check("the chunk over two lines", tail(4), "> function sq(x)|>> return x*x end|> sq(12)|144")
  _G.sq = nil
  typ("synth.tg_count() == require('synth').tg_count()")
  press(K.Enter)
  settle()
  check("a module by its name", tail(1), "true")
  typ("x = (1")
  press(K.Enter); settle()
  press(K.Escape)
  check("esc: the chunk dropped", (inp:read(0, 0, 3)), ">  ")
  typ(":log")
  press(K.Enter)
  settle()
  check("a console command: its line here", tail(1):match("^log: %a+") ~= nil, true)
  press(K.Up); press(K.Up); press(K.Up); press(K.Up)
  check("up: history", (inp:read(0, 0, 8)), "> sq(12)")
  press(K.Escape)
  check("esc: the line cleared, still focused", sc.focused(), true)
  for i = 1, 70 do sc.run(("%d"):format(i)) end
  settle()
  check("70 more lines", tail(1), "70")
  press(K.PageUp)
  T.md_test_screen_run(200, 0)
  check("page up: older lines", tail(1) ~= "70", true)
  press(K.Enter)
  settle()
  check("enter: the newest again", tail(1), "70")
  press(K.Escape)
  check("esc on an empty line: the keys back", sc.focused(), false)
  check("pckeyboard's again", pckeyboard.focus, nil)
  press(letter "z")
  check("a note again", notes, 4)
  check("unfocused: the hint again", (inp:read(0, 0, 18)), "> F12: Lua console")
  press(K.F12); press(K.F12)
  check("F12 twice: back", sc.focused(), false)
  press(K.F12)
  typ("panels.set_theme('neon')")
  press(K.Enter)
  settle()
  check("a relayout: still focused", sc.focused(), true)
  check("its new input row has the keys", (panels.get("con").input_pane:read(0, 0, 3)), ">  ")
  panels.set_theme(nil)
  check("and again", sc.focused(), true)

  -- 3. detached
  screen.layout({})
  settle()
  check("another layout: unfocused", sc.focused(), false)
  check("the hook print still handled (MiniDexed's)", hooked(), true)
  check("the action console stays", has_console_action(), true)
  check("it does nothing", actions.run("console") and sc.focused(), false)
  print("no console")             -- (the hook print with none: nothing)
  press(letter "z")
  check("a note", notes, 6)

  panels.stop()
  config.set("screen.margin_x", nil)
  config.set("screen.margin_y", nil)
  T.md_test_screen_clear()
  screen.reset()
  T.md_test_screen_hold(0)
  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
