-- Test of the PC keyboard on the menus shown on the screen (lua/menukeys.lua,
-- notes/hdmi.md). Run with the console command "test menukeys".
--
--   1. Without a menu view the keys are pckeyboard.lua's alone.
--   2. In a list: ↑ ↓ move the highlight as the screen shows it, onto the
--      Back row at the end; → and Enter open a submenu, ← Esc and Back go
--      back.
--   3. A value highlighted: → ← step it (opened or not), Shift finer, Ctrl
--      by 10, Home and End its ends, Delete its default; ↑ ↓ move on and
--      never change it; Esc goes back past it; Enter flips a switch.
--   4. The number field: typed and drawn, set by Enter, refused in red,
--      left by Esc; it takes every key, so no note plays.
--   5. Ctrl with a letter plays nothing; the parser (menukeys.parse).
--   6. The help page names every key bound, and the notes of Z and Q; and every button of a game pad.
-- Also: without a view the keypad's Enter selects; the field is edited at
-- its cursor (lineedit.lua) and held to menukeys.TypedMax.
-- The hash covers each check's name and result.

local ffi = require "ffi"
local screen = require "screen"
local panels = require "panels"
local menu = require "menu"
local view = require "menuview"
local keys = require "menukeys"
local pckeyboard = require "pckeyboard"
local hooks = require "hooks"
local S = require "synth"
local keycodes = require "keycodes"
local gamepad = require "gamepad"
local help = require "help"
local util = require "util"
local screentest = require "tests.screentest"

local M = {}

local K = keycodes
local Right, Left, Down, Up = K.Right, K.Left, K.Down, K.Up
local Enter, Esc, Backspace, Home, End = K.Enter, K.Escape, K.Backspace, K.Home, K.End
local Z = K.letter "Z"

function M.run(log)
  if not screentest.available(log) then return false end
  local check = require("tests.check").new(log)
  local saved = {}
  for _, k in ipairs { "volume", "cutoff", "mono", "compressor.enabled", "pitch_bend.range" } do saved[k] = S.get(1, k) end
  local function key(code, mods) return keys.key(code, mods or 0) end
  local function typed(text) screentest.typed(key, text) end

  -- 1. no view: not used
  panels.stop()
  check("no view: not used", key(Up), false)
  menu.go("/TG1/Cutoff")
  menu.event("back")
  local kbd0 = pckeyboard.new(function() end)
  local r0 = ffi.new("uint8_t[8]")
  r0[1] = K.KeypadEnter                         -- (select)
  kbd0(r0, 8)
  r0[1] = 0
  kbd0(r0, 8)
  check("no view: keypad enter selects", menu.path(), "/TG1/Cutoff")
  menu.event("back")

  -- (a loaded host's QEMU can take over panels.SlowMs a draw: not stopped)
  local slow_ms = panels.SlowMs
  panels.SlowMs = 1000
  screentest.held(function()
    local ok, err = panels.show { cols = {
      { size = 40, name = "menu", widgets = { panels.menu() } }, { name = "rest" } } }
    check("shown", ok, true)
    if not ok then log(tostring(err)) end
    check("a view counted", view.views, 1)

    -- 2. a list
    menu.event("home")
    menu.go("/TG1")
    menu.event("back")
    local above = menu.path()                     -- (TG1's list's parent)
    menu.go("/TG1/Cutoff")
    menu.event("back")
    check("down: the next", key(Down) and menu.current().name, "Resonance")
    check("up: back again", key(Up) and menu.current().name, "Cutoff")
    menu.go("/TG1/Edit Voice")
    menu.event("back")
    key(Right)
    check("right: a submenu opened", menu.path(), "/TG1/Edit Voice")
    key(Left)                                     -- (on OP1: a submenu, not a value)
    check("left: back", menu.path(), "/TG1")
    key(Enter)
    check("enter: opened", menu.path(), "/TG1/Edit Voice")
    key(Esc)
    check("esc: back", menu.path(), "/TG1")
    menu.go("/TG1/Pitch Bend")
    S.set(1, "pitch_bend.range", 2)
    key(Left)                                     -- (on Bend Range: a value)
    check("left on a value: a step, not back", menu.path() .. " " .. S.get(1, "pitch_bend.range"),
          "/TG1/Pitch Bend/Bend Range 1")
    key(Esc)
    check("esc: back from it", menu.path(), "/TG1")
    check("a key not its own", key(Z), false)                   -- (a note)
    -- the Back row, after the last item
    menu.go("/TG1/Pitch Bend/Bend Step")
    menu.event("back")
    check("the last: down to Back", key(Down) and view.on_back(menu.list()), true)
    check("on Back: down is the first item", key(Down) and not view.on_back(menu.list())
          and menu.current().name, "Bend Range")
    check("up from the first: Back", key(Up) and view.on_back(menu.list()), true)
    check("up: the last again", key(Up) and not view.on_back(menu.list())
          and menu.current().name, "Bend Step")
    key(Down)
    key(Enter)
    check("enter on Back: back", menu.path(), "/TG1")
    check("the top: no Back", menu.go "/" == true and view.has_back(menu.list()), false)

    -- 3. a value
    S.set(1, "cutoff", 50)
    menu.go("/TG1/Cutoff")
    menu.event("back")                            -- (highlighted, not opened)
    key(Right)
    check("right: a step", S.get(1, "cutoff"), 51)
    key(Left)
    check("left: a step down", S.get(1, "cutoff"), 50)
    key(Right, K.Ctrl)
    check("ctrl: 10 steps", S.get(1, "cutoff"), 60)
    key(Down)
    check("down: the next item, the value as it was", menu.current().name .. " "
          .. S.get(1, "cutoff"), "Resonance 60")
    key(Up)
    key(Home)
    check("home: the least", S.get(1, "cutoff"), 0)
    key(End)
    check("end: the most", S.get(1, "cutoff"), 99)
    S.set(1, "cutoff", 50)
    key(K.Delete)
    check("delete: the default", S.get(1, "cutoff"), 99)
    key(Esc)
    check("esc: back past the value", menu.path(), above)
    menu.go("/TG1/Bank")
    key(End)
    local numbers = S.bank_numbers(1)
    check("end on a bank: the last there is", S.get(1, "bank"), numbers[#numbers])
    key(Home)
    check("home: the first", S.get(1, "bank"), numbers[1])
    S.set(1, "volume", 64)
    menu.go("/TG1/Volume")
    key(Right)
    check("volume: its step", S.get(1, "volume"), 72)
    key(Right, K.Shift)
    check("shift: by 1", S.get(1, "volume"), 73)
    S.set(1, "compressor.enabled", false)
    menu.go("/TG1/Compressor/On")
    key(Enter)
    check("enter: a switch flipped", S.get(1, "compressor.enabled"), true)
    key(Enter)
    check("and back", S.get(1, "compressor.enabled"), false)
    key(Backspace)
    check("backspace: back", menu.path(), "/TG1")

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
    report[1] = Z                                 -- (a note, but the field takes it)
    kbd(report, 8)
    report[1] = 0
    kbd(report, 8)
    check("no note while open", kbd_notes, 0)
    local panics = 0
    hooks.on("midi.panic", function() panics = panics + 1 end, { name = "t_panic" })
    report[0], report[1] = 1, 0x06                -- (Ctrl+C)
    kbd(report, 8)
    report[0], report[1] = 0, 0
    kbd(report, 8)
    hooks.off("midi.panic", "t_panic")
    check("ctrl+c while a value is typed: a panic", panics, 1)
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
    check("esc again: back", key(Esc) and menu.path(), above)
    menu.go("/TG1/Cutoff")
    key(Enter); typed("45"); key(Left); typed("2")
    check("the field: edited at its cursor", view.field and view.field.ed.text, "425")
    typed(("9"):rep(30))
    check("the field: held to TypedMax", view.field and #view.field.ed.text, keys.TypedMax)
    key(Esc); key(Esc)

    -- 5. ctrl, and the parser
    report[0], report[1] = K.Ctrl, Z              -- Ctrl+Z
    kbd(report, 8)
    report[0], report[1] = 0, 0
    kbd(report, 8)
    check("ctrl+z: no note", kbd_notes, 0)
    report[1] = Z                                 -- Z alone: a note on, then off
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

    -- 6. the help page
    local names = {}
    for name, text in pairs { Up = "↑", Down = "↓", Right = "→", Left = "←", PageUp = "Page Up",
        PageDown = "Down", KeypadEnter = "Enter", Escape = "Esc", KeypadPlus = "+", KeypadMinus = "-",
        KeypadStar = "*", KeypadSlash = "/" } do names[K[name]] = text end
    for _, name in ipairs { "Enter", "Backspace", "Tab", "Delete", "Home", "End", "F1", "F11", "F12" } do
      names[K[name]] = name
    end
    for c in ("ABCDEFGHIJKLMNOPQRSTUVWXYZ"):gmatch "." do names[K.letter(c)] = c end
    local rows = {}
    for _, line in ipairs(help.Pages[1][2]) do
      if type(line) == "table" then rows[#rows + 1] = line end
    end
    local function named(code, with)            -- (in one row: the modifiers, the key)
      for _, row in ipairs(rows) do
        local all = row[1]:find(names[code] or "?", 1, true)
        for mod in with:gmatch "%a+" do
          all = all and row[1]:find(mod:sub(1, 1):upper() .. mod:sub(2), 1, true)
        end
        if all then return true end
      end
    end
    local missing = {}
    local function every(t, with)
      for code in pairs(t) do
        if not named(code, with) then missing[#missing + 1] = with .. "+" .. (names[code] or code) end
      end
    end
    every(keys.Keys, "")
    every({ [keys.SearchKey] = true }, "ctrl")
    for _, tables in ipairs { pckeyboard.Bindings, pckeyboard.BeforeMenus } do
      for with, t in pairs(tables) do every(t, (with:gsub("_", " "))) end
    end
    table.sort(missing)
    check("help: every key bound", table.concat(missing, " "), "")
    local function said(code)
      for _, row in ipairs(rows) do
        if row[1]:sub(1, 2) == names[code] .. " " then
          return row[2]:find("from " .. util.note_name(pckeyboard.note(code)), 1, true) ~= nil
        end
      end
    end
    check("help: Z's note", said(Z), true)
    check("help: Q's note", said(K.letter "Q"), true)
    -- a game pad's: each bound is in a row of its own words, and each word there is a button bound.
    -- (Two held: "Y with LB RB" has Y with each; "Back with Start" is said once, whichever is held first)
    local function button(name)
      return (name:gsub("^up$", "D-pad"):gsub("^down$", "D-pad"):gsub("^left$", "D-pad"):gsub("^right$", "D-pad")
              :gsub("^left_[xy]$", "Left stick"):gsub("^plus$", "+"):gsub("^minus$", "-"):gsub("^[ablrx][bt]?$", string.upper)
              :gsub("^%l", string.upper))
    end
    local bound, words = {}, { with = true, ["↑"] = true, ["↓"] = true }
    for name in pairs(gamepad.Bindings) do
      local held, with = name:match("^(%w+)%+(%w+)$")
      local want = held and button(held) .. " with " .. button(with) or button(name)
      for word in want:gmatch "%S+" do words[word] = true end
      if not (held and bound[button(with) .. " with " .. button(held)] ~= nil) then bound[want] = false end
    end
    local from, extra = false, {}
    for _, line in ipairs(help.Pages[2][2]) do
      if type(line) == "string" then from = from or line:find("^A game pad") ~= nil
      elseif from then
        local held, rest = line[1]:match "^(%S+) with (.*)$"
        for word in (rest or line[1]):gmatch "%S+" do
          for _, want in ipairs { held and held .. " with " .. word or word, held and word .. " with " .. held or word } do
            if bound[want] ~= nil then bound[want] = true end
          end
          if not words[word] then extra[#extra + 1] = word end
        end
        if bound[line[1]] ~= nil then bound[line[1]] = true end
      end
    end
    missing = {}
    for want, there in pairs(bound) do if not there then missing[#missing + 1] = want end end
    table.sort(missing)
    check("help: every button of a pad", table.concat(missing, " "), "")
    check("help: and no other", table.concat(extra, " "), "")

    panels.stop()
    check("stopped: no view", view.views, 0)
  end)
  for k, v in pairs(saved) do S.set(1, k, v) end
  panels.SlowMs = slow_ms
  menu.event("home")
  return check.done()
end

return M
