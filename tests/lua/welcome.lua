-- Test of the welcome (menu.welcome, display.welcome, the display.welcome
-- setting): its text on the display, centred, on lines; "" for none; the
-- menus' writes held under it (messages, a program change, a redraw, the
-- MIDI mark) while notes play; the first control (a MIDI button, an
-- encoder's detent) or PC key used up, with the rest of that input, and
-- the menus' screen shown then; and no input used up when nobody sees it
-- (no display and no view of the menus); the boot's problems message
-- ending it. Run with the console command "test welcome". (The test card
-- has display.welcome = "": tests/run-welcome.sh boots with it.)
--
-- Each check logs a line only if it fails; the hash covers every check's
-- name and result. Leaves the menus at Home and the display as it was.

local ffi = require "ffi"
local events = require "events"
local fault = require "fault"
local hooks = require "hooks"
local menu = require "menu"
local display = require "display"
local config = require "config"
local buttons = require "buttons"
local midi = require "midi"
local native = require "native"
local sched = require "sched"
local ui = require "ui"
local util = require "util"
local view = require "menuview"

local M = {}

local ESC = "\27"
local Head = ESC .. "[H" .. ESC .. "[?25l"
local ButtonCC = 102                    -- (a CC the test card's settings leave free)

local function wait(ms)
  local t = sched.now() + ms * 1000
  while sched.now() < t do end
end

-- The welcome's ui.input hook is there
local function hooked()
  for _, name in ipairs(hooks.list()["ui.input"] or {}) do
    if name == "menu.welcome" then return true end
  end
  return false
end

local function inject(...)
  local bytes = { ... }
  local buf = ffi.new("uint8_t[?]", #bytes, bytes)
  assert(native.md_midi_inject("umidi1", buf, #bytes, 0) ~= 0)
  events.drain()
end

function M.run(log)
  local check = require("tests.check").new(log)

  -- The display's bytes, each write whole
  local sent = {}
  local raw, coalesce, diff, activity = display.raw, display.Coalesce, display.Diff,
        display.midi_activity
  local dcfg = config.current.display
  local type0 = dcfg.type
  local quiet, views = menu.WelcomeQuiet, view.views
  display.raw = function(bytes) sent[#sent + 1] = bytes end
  display.Coalesce, display.Diff = false, false
  display.set_size(16, 2)
  view.views = 0
  menu.WelcomeQuiet = 30
  local debounce = buttons.DebounceMs
  buttons.DebounceMs = 2                        -- (its clicks are shorter than the quiet time)
  local function take()
    local s = table.concat(sent)
    sent = {}
    return s
  end
  local function shows(...)    -- the bytes of a whole write of these rows
    local r = { ... }
    return display.format_rows(16, r[1], r[2], "", { unpack(r, 3) })
  end
  local blank = (" "):rep(16)

  -- The setting and its default
  check("default", config.default("display.welcome"), "LuaMiniDexed")
  check("test card: none", config.current.display.welcome, "")

  -- Shown: centred on the columns, the lines on the rows
  menu.event("home")
  local home = menu.path()
  take()
  menu.welcome("LuaMiniDexed")
  check("default shown", take(), shows("  LuaMiniDexed  ", blank))
  check("lines", table.concat(display.welcome_lines(), "|"), "LuaMiniDexed")
  menu.welcome("Hello\nWorld 2026")
  check("two lines", take(), shows("     Hello      ", "   World 2026   "))
  menu.welcome("One\nTwo\nThree")
  check("lines past the rows", take(), shows("      One       ", "      Two       "))
  menu.welcome(("x"):rep(20) .. "\r\n")
  check("cut, CR LF", take(), shows(("x"):rep(16), blank))
  display.set_size(16, 4)
  menu.welcome("Hello\nWorld 2026")
  check("four rows: in the middle", take(),
        shows(blank, "     Hello      ", "   World 2026   ", blank))
  display.set_size(16, 2)

  -- "": none (the menus' screen again)
  local _, l2 = menu.shown_text()
  menu.welcome("")
  check("none: ended", display.welcome_lines(), nil)
  local back = take()
  check("none: the menus' screen", back:find(l2, 1, true) ~= nil and back:sub(1, #Head) == Head, true)
  menu.welcome("")
  check("none again: nothing", take(), "")
  check("no input hook", hooked(), false)

  -- Held under it: the menus' writes and redraws; notes play; the menus'
  -- state moves underneath and shows when it ends
  menu.welcome("MiniDexed")
  take()
  local notes = {}
  local function note_on(ch, n) notes[#notes + 1] = ch .. ":" .. n end
  hooks.on("midi.note_on", note_on)
  menu.message("A", "message", "here")
  display.redraw()
  display.midi_activity = true
  inject(0x90, 60, 100)
  inject(0x90, 60, 0)
  display.flush()
  display.midi_activity = activity
  inject(0xC0, 3)                       -- (a program change: the menus redraw)
  menu.tick()
  check("go underneath", menu.go("/TG1/Cutoff"), true)
  menu.tick()
  check("nothing over it", take(), "")
  check("still shown", display.welcome_lines() ~= nil, true)
  check("notes play", table.concat(notes, " "), "1:60")
  check("state underneath", menu.path(), "/TG1/Cutoff")
  hooks.off("midi.note_on", note_on)
  menu.welcome("")
  check("then the menus' screen", take():find("Cutoff", 1, true) ~= nil, true)
  check("menus wrote it", select(2, menu.shown_text()), "Cutoff")

  -- A control (a MIDI button) used up, the rest of the click too; the
  -- menus' screen then; one after a quiet time acts
  local cfg = util.copy(config.current)
  cfg.midi.cc = { [ButtonCC] = "action:up" }
  cfg.controls.midi_channel = config.current.controls.midi_channel
  cfg.controls.encoders = { { clock = 10, data = 9, turn = "menu" } }
  ui.configure(cfg)
  local function click()
    inject(0xB0, ButtonCC, 127)
    wait(5)
    ui.tick()
    inject(0xB0, ButtonCC, 0)
    wait(5)
    ui.tick()
    menu.tick()
  end
  menu.event("home")
  local item = menu.current().name
  menu.welcome("MiniDexed")
  take()
  click()
  check("control: ended", display.welcome_lines(), nil)
  check("control: used up", menu.current().name, item)
  check("control: the menus' screen", take():find(item, 1, true) ~= nil, true)
  click()
  check("control: the next at once, used up", menu.current().name, item)
  wait(menu.WelcomeQuiet + 10)
  click()
  check("control: after a quiet time, acts", menu.current().name ~= item, true)
  check("control: hook gone", hooked(), false)

  -- An encoder's turn: its detents used up
  local enc = native.test.md_test_control_encoder
  local function detent()
    for _, l in ipairs { 1, 0, 2, 3 } do enc(1, math.floor(l / 2), l % 2) end
    events.drain()
    menu.tick()
  end
  enc(1, 1, 1)                          -- (at rest)
  events.drain()
  menu.event("home")
  menu.welcome("MiniDexed")
  detent()
  detent()
  check("turn: ended", display.welcome_lines(), nil)
  check("turn: used up", menu.current().name, item)
  wait(menu.WelcomeQuiet + 10)
  detent()
  check("turn: after a quiet time, acts", menu.current().name ~= item, true)

  -- Any other action is done at once: the volume turned as the first thing after power on, a panic
  local synth = require "synth"
  local volume = synth.master_volume()
  cfg.controls.encoders = { { clock = 10, data = 9, turn = "volume:4" } }
  cfg.midi.cc = { [ButtonCC] = "action:panic" }
  ui.configure(cfg)
  menu.welcome("MiniDexed")
  detent()
  check("volume: ended", display.welcome_lines(), nil)
  check("volume: turned", synth.master_volume(), volume + 4)
  synth.set_master_volume(volume)
  menu.dismiss()
  local panics = 0
  local function on_panic() panics = panics + 1 end
  hooks.on("midi.panic", on_panic)
  menu.welcome("MiniDexed")
  click()
  check("panic: ended", display.welcome_lines(), nil)
  check("panic: done", panics, 1)
  check("panic: said", (menu.message_text()), "Panic")
  hooks.off("midi.panic", on_panic)
  menu.dismiss()
  cfg.midi.cc = { [ButtonCC] = "action:up" }
  ui.configure(cfg)
  menu.event("home")
  menu.welcome("MiniDexed")
  click()
  check("then the menus' own: used up still", menu.current().name, item)
  wait(menu.WelcomeQuiet + 10)
  ui.configure(config.current)

  -- A PC key used up (and its release); one after a quiet time plays
  local report = ffi.new("uint8_t[7]")
  local function keys(code)
    report[0], report[1] = 0, code
    midi.keys(report, 7, "umidi1")
    events.drain()
  end
  local Z = 0x1D                        -- C2, note 48 (pckeyboard.Keys, Octave)
  notes = {}
  hooks.on("midi.note_on", note_on)
  menu.welcome("MiniDexed")
  keys(Z); keys(0)
  check("key: ended", display.welcome_lines(), nil)
  check("key: used up", #notes, 0)
  wait(menu.WelcomeQuiet + 10)
  keys(Z); keys(0)
  check("key: after a quiet time, plays", table.concat(notes, " "), "1:48")

  -- Ctrl+C is the panic under it too, and ends it
  local panics = 0
  hooks.on("midi.panic", function() panics = panics + 1 end, { name = "t_panic" })
  wait(menu.WelcomeQuiet + 10)
  menu.welcome("MiniDexed")
  report[0], report[1] = 1, 0           -- (Ctrl comes first, alone)
  midi.keys(report, 7, "umidi1")
  report[1] = 0x06
  midi.keys(report, 7, "umidi1")
  report[0] = 0
  keys(0)
  hooks.off("midi.panic", "t_panic")
  check("ctrl+c: a panic", panics, 1)
  check("ctrl+c: ended", display.welcome_lines(), nil)
  wait(menu.WelcomeQuiet + 10)

  -- Nobody sees it (no display, no view of the menus): the first input
  -- ends it and acts; with a view of the menus, it is used up
  dcfg.type = "none"
  notes = {}
  menu.welcome("MiniDexed")
  keys(Z); keys(0)
  check("unseen: ended", display.welcome_lines(), nil)
  check("unseen: plays", table.concat(notes, " "), "1:48")
  wait(menu.WelcomeQuiet + 10)
  view.views = 1
  notes = {}
  menu.welcome("MiniDexed")
  keys(Z); keys(0)
  check("in a view: used up", #notes, 0)
  view.views = 0
  dcfg.type = type0
  wait(menu.WelcomeQuiet + 10)
  notes = {}
  keys(0)                               -- (a key up, or an empty report, is no input)
  check("hook stays for a key up", hooked(), true)
  keys(Z); keys(0)                      -- (the hook goes, the key plays)
  hooks.off("midi.note_on", note_on)
  check("hook gone at last", hooked(), false)
  check("hook gone: the key plays", table.concat(notes, " "), "1:48")

  -- The boot's problems message matters more: it ends the welcome (and
  -- the first input then acts)
  fault.warn("test welcome", "a problem")
  menu.welcome("MiniDexed")
  take()
  menu.show_problems()
  check("problems: ended", display.welcome_lines(), nil)
  check("problems: shown", take():find("problem", 1, true) ~= nil, true)
  check("problems: no input hook", hooked(), false)
  -- The network's address, a moment later: once they have been read
  local netwait, said = menu.NetWait, (menu.message_text())
  menu.NetWait = 20
  hooks.run("net.up", "10.0.0.7", "minidexed")
  check("problems: the address waits", menu.message_text() or "", said)
  menu.dismiss()
  wait(30)
  sched.run()
  check("problems: then the address", (select(2, menu.message_text())), "10.0.0.7")
  menu.NetWait = netwait
  -- No problems: what the item is good for still
  local problems = fault.problems
  fault.problems = {}
  menu.dismiss()
  menu.go("/Problems")
  local line1, line2, line3 = menu.shown_text()
  check("no problems", ("%s|%s|%s"):format(line1, line2, line3), "|No problems|Select: log")
  fault.problems = problems
  menu.event("home")
  menu.event("back")                    -- (the message goes)

  -- As it was
  menu.WelcomeQuiet, view.views = quiet, views
  buttons.DebounceMs = debounce
  display.set_size(nil)
  display.raw, display.Coalesce, display.Diff = raw, coalesce, diff
  menu.event("home")
  check("home again", menu.path(), home)
  display.redraw()

  return check.done()
end

return M
