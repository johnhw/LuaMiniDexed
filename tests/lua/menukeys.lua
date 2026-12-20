-- Test of the PC keyboard on the menus shown on the screen (lua/menukeys.lua,
-- notes/hdmi-menu.md §3, §5). Run with the console command "test menukeys".
--
--   1. Without a menu view the keys are pckeyboard.lua's alone.
--   2. In a list: ↑ ↓ move the highlight as the screen shows it, → opens,
--      ← and Esc go back.
--   3. A value: arrows step it, Shift finer, Ctrl by 10, Home and End its
--      ends, Backspace its default, Esc back; Enter flips a switch.
--   4. The number field: typed and drawn, set by Enter, refused in red,
--      left by Esc; it takes every key, so no note plays.
--   5. Ctrl with a letter plays nothing; the parser (menukeys.parse).
-- Also: without a view the keypad's Enter selects; the field is edited at
-- its cursor (lineedit.lua) and held to menukeys.TypedMax.
-- The hash covers each check's name and result.

local N = require "native"
local T = N.test
local ffi = require "ffi"
local screen = require "screen"
local panels = require "panels"
local menu = require "menu"
local view = require "menuview"
local keys = require "menukeys"
local pckeyboard = require "pckeyboard"
local config = require "config"
local S = require "synth"
local hash = require "tests.hash"

local M = {}

local Right, Left, Down, Up = 0x4F, 0x50, 0x51, 0x52
local Enter, Esc, Backspace, Home, End = 0x28, 0x29, 0x2A, 0x4A, 0x4D
local ShiftMod, CtrlMod = 0x02, 0x01

function M.run(log)
  if screen.stats().available == 0 then
    log("no screen (screen.enabled false, or no framebuffer)")
    return false
  end
  local h = hash.new()
  local count, failed = 0, 0
  local function check(name, got, want)
    count = count + 1
    if got ~= want then
      failed = failed + 1
      log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
    end
    h:add(name):add(tostring(got))
  end
  local saved = {}
  for _, k in ipairs { "volume", "cutoff", "mono", "compressor.enabled" } do saved[k] = S.get(1, k) end
  local function key(code, mods) return keys.key(code, mods or 0) end
  local function typed(text)
    for c in text:gmatch(".") do
      local code, mods
      if c:match("%d") then code = c == "0" and 0x27 or 0x1D + tonumber(c)
      elseif c == "+" then code, mods = 0x2E, ShiftMod
      elseif c == "*" then code, mods = 0x25, ShiftMod
      elseif c == "-" then code = 0x2D
      elseif c == "/" then code = 0x38
      elseif c:match("%a") then code = 0x04 + c:lower():byte() - 97 end
      key(code, mods)
    end
  end

  -- 1. no view: not used
  panels.stop()
  check("no view: not used", key(Up), false)
  menu.go("/TG1/Cutoff")
  menu.event("back")
  local kbd0 = pckeyboard.new(function() end)
  local r0 = ffi.new("uint8_t[8]")
  r0[1] = 0x58                                  -- the keypad's Enter: select
  kbd0(r0, 8)
  r0[1] = 0
  kbd0(r0, 8)
  check("no view: keypad enter selects", menu.path(), "/TG1/Cutoff")
  menu.event("back")

  T.md_test_screen_hold(1)
  T.md_test_screen_clear()
  local ok, err = panels.show { cols = {
    { size = 40, name = "menu", widgets = { panels.menu() } }, { name = "rest" } } }
  check("shown", ok, true)
  if not ok then log(tostring(err)) end
  check("a view counted", view.views, 1)

  -- 2. a list
  menu.event("home")
  menu.go("/TG1/Cutoff")
  menu.event("back")
  check("down: the next", key(Down) and menu.current().name, "Resonance")
  check("up: back again", key(Up) and menu.current().name, "Cutoff")
  key(Right)
  check("right: opened", menu.path(), "/TG1/Cutoff")
  key(Esc)
  check("esc: back", menu.path(), "/TG1")
  menu.go("/TG1/Pitch Bend")
  key(Left)
  check("left: back", menu.path(), "/TG1")
  check("a key not its own", key(0x1D), false)                -- (Z: a note)

  -- 3. a value
  S.set(1, "cutoff", 50)
  menu.go("/TG1/Cutoff")
  key(Up)
  check("up: a step", S.get(1, "cutoff"), 51)
  key(Left)
  check("left: a step down", S.get(1, "cutoff"), 50)
  key(Up, CtrlMod)
  check("ctrl: 10 steps", S.get(1, "cutoff"), 60)
  key(Home)
  check("home: the least", S.get(1, "cutoff"), 0)
  key(End)
  check("end: the most", S.get(1, "cutoff"), 99)
  S.set(1, "cutoff", 50)
  key(Backspace)
  check("backspace: the default", S.get(1, "cutoff"), 99)
  key(Esc)
  S.set(1, "volume", 64)
  menu.go("/TG1/Volume")
  key(Right)
  check("volume: its step", S.get(1, "volume"), 72)
  key(Right, ShiftMod)
  check("shift: by 1", S.get(1, "volume"), 73)
  key(Esc)
  S.set(1, "compressor.enabled", false)
  menu.go("/TG1/Compressor/On")
  key(Enter)
  check("enter: a switch flipped", S.get(1, "compressor.enabled"), true)
  key(Enter)
  check("and back", S.get(1, "compressor.enabled"), false)
  key(Esc)

  -- 4. the number field
  S.set(1, "cutoff", 10)
  menu.go("/TG1/Cutoff")
  key(Enter)
  check("enter: the field open", view.field ~= nil, true)
  typed("42")
  check("typed", view.field and view.field.ed.text, "42")
  panels.update(1)
  local pane = panels.get("menu").text_pane
  local found = false
  local _, rows = screen.size()
  for r = 0, rows - 3 do
    if (pane:read(1, r, 36)):find("[42_", 1, true) then found = true end
  end
  check("drawn", found, true)
  local kbd_notes = 0
  local kbd = pckeyboard.new(function() kbd_notes = kbd_notes + 1 end)
  local report = ffi.new("uint8_t[8]")
  report[1] = 0x1D                              -- Z: C3, but the field takes it
  kbd(report, 8)
  report[1] = 0
  kbd(report, 8)
  check("no note while open", kbd_notes, 0)
  check("the key typed", view.field and view.field.ed.text, "42z")
  key(Backspace)
  key(Enter)
  check("enter: set", S.get(1, "cutoff"), 42)
  check("and closed", view.field, nil)
  key(Enter); typed("+8"); key(Enter)
  check("+8", S.get(1, "cutoff"), 50)
  key(Enter); typed("*2"); key(Enter)
  check("out of range: refused", view.field and view.field.error, "out of range")
  check("the value kept", S.get(1, "cutoff"), 50)
  key(Backspace); key(Backspace); typed("abc"); key(Enter)
  check("not a number: refused", view.field and view.field.error ~= nil, true)
  key(Esc)
  check("esc: closed", view.field, nil)
  check("esc: the value as it was", S.get(1, "cutoff"), 50)
  check("esc again: back", key(Esc) and menu.path(), "/TG1")
  menu.go("/TG1/Cutoff")
  key(Enter); typed("45"); key(Left); typed("2")
  check("the field: edited at its cursor", view.field and view.field.ed.text, "425")
  typed(("9"):rep(30))
  check("the field: held to TypedMax", view.field and #view.field.ed.text, keys.TypedMax)
  key(Esc); key(Esc)

  -- 5. ctrl, and the parser
  report[0], report[1] = CtrlMod, 0x1D          -- Ctrl+Z
  kbd(report, 8)
  report[0], report[1] = 0, 0
  kbd(report, 8)
  check("ctrl+z: no note", kbd_notes, 0)
  report[1] = 0x1D                              -- Z alone: a note on, then off
  kbd(report, 8)
  report[1] = 0
  kbd(report, 8)
  check("z: a note", kbd_notes, 2)
  for _, c in ipairs {
    { "64", 64 }, { "-12", -12 }, { "64-12", 52 }, { "(1+2)*3", 9 }, { "+5", 15 },
    { "*2", 20 }, { "/2", 5 }, { "2.5k", 2500 }, { "300 ms", 300 }, { "2k Hz", 2000 },
    { "2.5kHz", 2500 }, { " 7 ", 7 }, { "1/0", nil }, { "abc", nil }, { "", nil },
    { "3 +", nil }, { "(2", nil }, { "1e-05", 1e-05 }, { "2.5E3", 2500 },
  } do
    check("parse " .. c[1], keys.parse(c[1], 10), c[2])
  end
  check("parse +5 on 1e-05", ("%.6g"):format(keys.parse("+5", 1e-05) or 0), "5.00001")
  check("parse -0: 0", tostring(keys.parse("-0", 10)), "0")

  panels.stop()
  check("stopped: no view", view.views, 0)
  for k, v in pairs(saved) do S.set(1, k, v) end
  menu.event("home")
  T.md_test_screen_clear()
  screen.reset()
  T.md_test_screen_hold(0)
  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
