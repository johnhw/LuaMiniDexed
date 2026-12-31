-- Test of MIDI learn (lua/learn.lua) with what hands and devices send, as it comes in time: a pot that jitters,
-- a pedal while one plays, encoders turned slowly, 14-bit and NRPN knobs, buttons, quick hands; and what
-- the display says. Tests/lua/learn.lua has the rest. Run with the console command "test learnhand".
--
-- Leaves the synthesizer's state as it was; its file goes in SD:/test.

local config = require "config"
local display = require "display"
local hooks = require "hooks"
local learn = require "learn"
local menu = require "menu"
local menuview = require "menuview"
local midi = require "midi"
local ownfile = require "ownfile"
local S = require "synth"

local M = {}

local Path = "/TG1/Cutoff"

function M.run(log)
  local check = require("tests.check").new(log)
  local pump = require "tests.pump"
  local written = require "tests.written"
  local saved = { file = learn.File, still = learn.StillMs, time = menu.MessageTime, pickup = learn.pickup, save = ownfile.save, quiet = menu.EditQuiet, map = config.get("midi.cc"),
      channel = config.get("controls.midi_channel") }
  local Settings = { "volume", "cutoff", "resonance", "pan" }
  for _, name in ipairs(Settings) do saved[name] = S.get(1, name) end
  learn.File = "SD:/test/learnhand.txt"
  learn.StillMs, menu.MessageTime = 600, 500            -- (1500 each: the test is shorter so)
  local saves, last, refused = 0, nil, nil
  ownfile.save = function(...) saves = saves + 1 return saved.save(...) end
  local function on_learnt(_, cc, t, _, mode) last = ("%d %s %s"):format(cc, t.path, mode) end
  local function on_refused(why, _, cc) refused = why .. " " .. tostring(cc) end
  hooks.on("learn.learnt", on_learnt, { owner = false })
  hooks.on("learn.refused", on_refused, { owner = false })

  local function pass()
    learn.tick()
    menu.tick()
  end
  local function wait(ms) pump.wait(ms, pass) end
  local function cc(n, v, ch) midi.input("virtual", 0xAF + (ch or 3), n, v) pass() end
  -- CC n's values, ms apart; beside: another's that comes with each { cc, v, v }
  local function play(n, ms, values, beside)
    for i, v in ipairs(values) do
      if beside then cc(beside[1], beside[2 + i % 2]) end
      cc(n, v)
      wait(ms)
    end
  end
  local function range(a, b, step)
    local t = {}
    for v = a, b, step or (a < b and 1 or -1) do t[#t + 1] = v end
    return t
  end
  local function said() return table.concat({ menu.message_text() }, "|", 1, menu.message_text() and 3 or 0) end
  local function begin(pickup)
    learn.set_mode(false)
    learn.forget()
    learn.pickup = pickup or false
    menu.event("home")
    menu.EditQuiet = 0
    wait(310)
    menu.dismiss()
    S.set(1, "volume", 100)
    S.set(1, "cutoff", 50)
    last, refused, saves = nil, nil, 0
  end
  local function mode(path) learn.set_mode(true) menu.go(path or Path) end
  local function arm(path) menu.go(path or Path) menu.go("/MIDI/Learn CC") menu.event("select") end
  local function cutoff() return S.get(1, "cutoff") end

  -- (what else runs at a moved target is not learn.lua's)
  local function target_moved()
    local run = hooks.run
    hooks.run = function(name, ...) if name ~= "target.moved" then return run(name, ...) end end
    return function() hooks.run = run end
  end

  -- A clean knob, and a button
  begin() arm()
  play(20, 20, range(60, 85))
  check("a knob", last, "20 tg1.cutoff absolute")
  check("a knob: saved once", saves, 1)
  begin() arm("/TG1/Volume")
  cc(80, 127) wait(100) cc(80, 0) wait(500)
  check("a button", last, "80 tg1.volume absolute")
  check("a button: not moved by its learning", S.get(1, "volume"), 100)

  -- A pot that jitters: before the hand moves, beside it, faster than it
  begin() arm()
  for i = 1, 60 do cc(30, 64 + i % 2) wait(10) end
  check("jitter: not learnt", last, nil)
  play(20, 15, range(30, 60), { 30, 64, 65 })
  check("jitter: the knob is", last, "20 tg1.cutoff absolute")
  begin() arm()
  for v = 1, 90 do
    if v % 6 == 1 then cc(20, 30 + v) end
    cc(30, 64 + v % 2)
    wait(7)
  end
  check("jitter: faster than the hand", last, "20 tg1.cutoff absolute")
  begin() arm()
  cc(30, 64) wait(1000)
  play(20, 20, range(30, 60))
  check("one stray message", last, "20 tg1.cutoff absolute")
  begin() cc(30, 60) cc(30, 70) menu.go(Path) menu.go("/MIDI/Learn CC")
  for i = 1, 20 do cc(30, i % 2 == 0 and 60 or 70) wait(20) end
  menu.event("select")
  for i = 1, 30 do cc(30, i % 2 == 0 and 60 or 70) wait(20) end
  check("a wide jitter from before Select", last, nil)
  play(30, 20, range(70, 110))
  check("... till a hand moves it", last, "30 tg1.cutoff absolute")

  -- Learn mode: what jitters keeps to itself, and nothing is written for it
  begin() mode()
  for i = 1, 100 do cc(30, 64 + i % 2) wait(10) end
  check("mode, jitter: not learnt, nothing written", tostring(last) .. " " .. saves, "nil 0")
  play(20, 20, range(30, 70))
  check("mode: learnt once", tostring(last) .. " " .. saves, "20 tg1.cutoff absolute 1")
  check("mode: and moves its value", cutoff(), 55)
  menu.go("/TG1/Resonance")
  cc(20, 71) wait(600)
  check("mode: its last step is not the next value's", learn.mapped(3, 20) .. " " .. saves, "TG1 Cutoff 1")
  -- ... nor what still turns as that is opened
  menu.go(Path)
  play(20, 20, range(71, 90))
  menu.go("/TG1/Resonance")
  play(20, 20, range(90, 120))
  check("mode: still turning", learn.mapped(3, 20), "TG1 Cutoff")

  -- Learn mode leaves the pedals and wheels; Learn CC takes them
  begin() mode("/TG1/Volume")
  cc(64, 127) wait(700) cc(64, 0) wait(500)
  play(1, 20, range(0, 60))
  play(11, 20, range(100, 127))
  cc(0, 0) cc(32, 1) wait(700)
  check("mode: a pedal, a wheel, expression, a bank", tostring(last) .. " " .. S.get(1, "volume"), "nil 100")
  cc(1, 0)
  begin() arm()
  cc(64, 127) wait(300) cc(64, 0) wait(300)
  check("Learn CC: a pedal", last, "64 tg1.cutoff absolute")
  begin() arm()
  cc(0, 0) wait(700)
  check("Learn CC: a bank select by itself", last, nil)
  cc(0, 0)

  -- Encoders: slowly, speeding up, to and fro, sign and size
  local Encoders = {
    { "slowly", 250, { 1, 1, 1 }, "relative" }, { "slowly, left", 250, { 127, 127, 127 }, "relative" },
    { "speeding up", 35, { 1, 1, 2, 3, 4, 5, 4, 3, 2, 1, 1, 1 }, "relative" }, { "to and fro", 100, { 1, 127, 1, 127, 1 }, "relative" },
    { "offset", 300, { 65, 65, 65 }, "offset" }, { "no encoder: each value twice", 40, { 70, 70, 71, 71, 72, 72, 73, 73, 74, 74, 75, 75 }, "absolute" },
    { "no encoder: from the bottom", 40, range(1, 12), "absolute" },
  }
  for _, x in ipairs(Encoders) do
    begin() arm()
    play(40, x[2], x[3])
    wait(500)
    check("encoder, " .. x[1], last, "40 tg1.cutoff " .. x[4])
  end
  begin() arm()
  play(40, 60, { 1, 1, 1, 1 }) wait(500)
  S.set(1, "cutoff", 50)
  cc(40, 65) cc(40, 65)
  check("sign and size: down", cutoff() < 50 and cutoff() > 45, true)
  begin() arm()
  play(40, 60, { 65, 65, 65, 65 }) wait(500)
  S.set(1, "cutoff", 50)
  cc(40, 1) cc(40, 1)
  check("... learnt to the left: up", cutoff() > 50 and cutoff() < 55, true)
  local before = cutoff()
  for _ = 1, 4 do cc(40, 65) end
  check("... and down", cutoff() < before and cutoff() > before - 5, true)
  written()
  learn.start()
  check("... and kept so", learn.list()[1].mode, "relative")

  -- 14 bits: the coarse CC, whichever comes first, and also if it has a use already
  local function fine(coarse, first, changes)
    local was
    for i = 0, 60 do
      local x = 6000 + i * 23
      local high = math.floor(x / 128)
      if first then cc(coarse + 32, x % 128) end
      if not changes or high ~= was then cc(coarse, high) end
      if not first then cc(coarse + 32, x % 128) end
      was = high
      wait(10)
    end
    wait(500)
  end
  begin() arm() fine(20)
  check("14 bits", last, "20 tg1.cutoff absolute")
  begin() arm() fine(12, true, true)
  check("14 bits: the fine one first, the coarse as it changes", last, "12 tg1.cutoff absolute")
  begin() arm() fine(7)
  check("14 bits: a mapped one", last, "7 tg1.cutoff absolute")
  begin() arm()
  for i = 20, 80, 2 do cc(20, 64) cc(52, i) wait(20) end
  wait(500)
  check("14 bits: turned by less than a coarse step: it waits", last, nil)
  play(20, 20, range(64, 80)) wait(500)
  check("... for the coarse one", last, "20 tg1.cutoff absolute")
  begin() arm() play(40, 20, range(20, 60)) wait(500)
  check("a knob on CC 40, with no CC 8", last, "40 tg1.cutoff absolute")

  -- NRPNs that nothing here knows
  begin() arm()
  for i = 1, 10 do
    cc(99, 1) cc(98, 20) cc(6, 60 + i)
    wait(20)
  end
  wait(200)
  check("an NRPN's knob", tostring(last) .. " " .. tostring(refused), "nil nrpn 99")
  check("... and said", said(), "|Not learnt|It sends NRPNs")
  cc(101, 127) cc(100, 127)

  -- Learn mode and the CCs that work the menus
  local ccs = {}
  for k, v in pairs(saved.map) do ccs[k] = v end
  ccs[85] = "action:mute_off"
  config.set("midi.cc", ccs)
  begin() mode()
  cc(85, 127) wait(50) cc(85, 0) wait(100)
  check("mode: a menu button", refused, nil)
  play(85, 10, range(20, 50)) wait(150)
  check("mode: a knob on its CC", tostring(last) .. " " .. tostring(refused), "nil menu 85")
  check("... and said", said(), "CC85|Menu key|Use Learn CC")
  config.set("controls.midi_channel", 16)
  begin() mode()
  play(85, 20, range(20, 60)) wait(400)
  check("mode: ... which is none on that channel", last, "85 tg1.cutoff absolute")
  config.set("controls.midi_channel", saved.channel)
  config.set("midi.cc", saved.map)

  -- Quick hands: back to the list before the 0.4 s are over
  begin() mode()
  play(20, 15, range(1, 10))
  menu.event("back")
  check("back at once: learnt", last, "20 tg1.cutoff absolute")
  begin() mode()
  cc(30, 64)
  menu.event("back")
  check("back at once: not a stray one", last, nil)

  -- Many at once, none of them moved; and a button held
  begin() arm()
  for n = 20, 27 do cc(n, 64) end
  wait(700)
  check("a scene's burst", tostring(last) .. " " .. said() .. " " .. tostring(learn.armed()), "nil |Several moved|Move just one true")
  begin() arm("/TG1/Volume")
  cc(80, 127) wait(700)
  check("a button held: learnt", last, "80 tg1.volume absolute")
  cc(80, 0)
  check("... let go: moves nothing", S.get(1, "volume"), 100)
  cc(80, 127) cc(80, 0)
  check("... the next press does", S.get(1, "volume"), 0)

  -- A touch before the knob, beside its fader; a mapped knob against a small one that is free
  begin() arm()
  cc(80, 127) wait(100) play(20, 20, range(30, 60)) cc(80, 0)
  check("a fader's touch", last, "20 tg1.cutoff absolute")
  begin() arm()
  for i = 0, 30 do cc(7, 40 + 2 * i) cc(22, 60 + i % 6) wait(15) end
  check("the one that went farthest", last, "7 tg1.cutoff absolute")

  -- Pickup: a button does not wait; a knob says that it does
  begin(true) arm("/TG1/Volume")
  cc(80, 127) wait(100) cc(80, 0) wait(500)
  S.set(1, "volume", 60)
  cc(80, 127)
  check("pickup: a button's first press", S.get(1, "volume"), 127)
  written()
  learn.start()
  S.set(1, "volume", 60)
  cc(80, 127)
  check("... after a start too", S.get(1, "volume"), 127)
  begin(true) arm()
  play(20, 15, range(100, 80)) wait(500)
  menu.event("home")
  S.set(1, "cutoff", 50)
  wait(600)
  cc(20, 100)
  check("pickup: it waits, and says so", said() .. " " .. cutoff(), "TG1|Cutoff|50, knob 78 50")
  wait(700)
  for i = 1, 20 do cc(20, 100 - i % 2) wait(10) end
  check("pickup: a jitter says nothing", said(), "")
  play(20, 5, range(99, 62))
  check("pickup: reached", said() .. " " .. cutoff(), "TG1|Cutoff|48 48")
  begin(true) arm("/TG1/Volume")
  play(20, 15, range(20, 40)) wait(500)
  menu.event("home") wait(600)
  cc(20, 20)
  check("pickup: a bar's number", said(), "TG1|Volume|100, knob 20")

  -- A learnt pot that jitters does not keep the display
  begin() arm()
  play(20, 15, range(40, 64)) wait(500)
  menu.event("home") wait(2000)
  local over = 0
  for i = 1, 300 do
    cc(20, 64 + i % 2)
    wait(10)
    if menu.message_text() then over = over + 1 end
  end
  check("a jitter shows for a moment", over > 0 and over < 100, true)
  cc(20, 90)
  check("... then a hand", said(), "TG1|Cutoff|70")

  -- The screen's menu says that a value listens
  local function rows()
    local out = {}
    for _, r in ipairs(menuview.rows(40, 60, menuview.style(), {})) do
      for i = 1, #r.runs, 2 do out[#out + 1] = r.runs[i][1] end
    end
    return table.concat(out)
  end
  begin() menu.go(Path)
  check("view: no Learn", rows():find("Cutoff  Learn", 1, true), nil)
  learn.set_mode(true) menu.event("update")
  check("view: Learn", rows():find("Cutoff  Learn", 1, true) ~= nil, true)

  -- Two controllers on one channel, by the names of the USB devices; one that is not there any more
  do
    local native, events, inputnames = require "native", require "events", require "inputnames"
    local usb = {}
    for _, name in ipairs(events.devices()) do if name:find("^umidi") then usb[#usb + 1] = name end end
    local function say(...)
      for i, name in ipairs(usb) do native.test.md_test_device_product(name, (select(i, ...)) or "") end
      inputnames.look_again()
    end
    local function turn(device, values)
      for _, v in ipairs(values) do midi.input(device, 0xB2, 20, v) pass() end
    end
    begin()
    say("Keystation 49", "nanoKONTROL2")
    menu.go(Path) learn.arm() turn(usb[1], range(40, 64)) wait(500)
    menu.go("/TG1/Volume") learn.arm() turn(usb[2], range(40, 64)) wait(500)
    check("two devices: each its own", learn.count(), 2)
    turn(usb[1], { 0 }) turn(usb[2], { 127 })
    check("two devices: each moves its own", S.get(1, "cutoff") .. " " .. S.get(1, "volume"), "0 127")
    menu.go("/MIDI/Learnt CCs")
    menu.dismiss()
    check("two devices: whose, in the list", (select(2, menu.shown_text())), "Keystation 49")
    written()
    learn.start()
    turn(usb[1], { 127 }) turn(usb[2], { 0 })
    check("two devices: after a restart", S.get(1, "cutoff") .. " " .. S.get(1, "volume"), "99 0")
    learn.forget(3, 20, "nanoKONTROL2")
    turn(usb[2], { 64 })
    check("two devices: a guest's moves nothing", S.get(1, "cutoff"), 99)
    say("nanoKONTROL2", "")                     -- (the first is not there since the start)
    turn(usb[1], { 0 })
    check("a new keyboard in the place of the old", S.get(1, "cutoff"), 0)
    say("", "")
    begin()
    -- another CC for the same value: both move it, and it is said
    menu.go(Path) learn.arm() play(20, 5, range(40, 64)) wait(500)
    menu.dismiss()
    learn.arm() play(21, 5, range(40, 64)) wait(500)
    check("a second knob: said", said(), "CC21|and CC20|TG1 Cutoff")
    check("a second knob: both", learn.count(), 2)
  end

  -- Learn CC waits for a knob: a key is told so
  begin() menu.go(Path) learn.arm()
  menu.dismiss()
  midi.input("virtual", 0x92, 60, 100) midi.input("virtual", 0x82, 60, 0)
  check("a key while it waits", said(), "|Not learnt|Knobs only (CC)")
  learn.disarm()

  -- Learn mode ends by itself
  begin()
  local most = learn.ModeMs
  learn.ModeMs = 100
  learn.set_mode(true)
  menu.dismiss()
  wait(50)
  check("learn mode: on", learn.mode(), true)
  wait(80)
  check("learn mode: off by itself, and said", tostring(learn.mode()) .. " " .. said(), "false |Learn Mode|Off by itself")
  learn.ModeMs = most

  -- A CC makes no garbage: one that is learnt, nor one that is watched and is not
  begin() arm()
  play(20, 15, range(40, 64)) wait(500)
  menu.event("home") wait(600)
  local function garbage(n)
    return pump.garbage(function()
      for i = 1, 1000 do learn.cc(3, n, 64 + i % 2) end
    end)
  end
  local restore = target_moved()
  check("garbage: a learnt CC", garbage(20) < 1, true)
  mode()
  local kb = garbage(30)
  check("garbage: one that jitters, watched", kb < 1, true)
  restore()

  -- As it was
  begin()
  hooks.off("learn.learnt", on_learnt)
  hooks.off("learn.refused", on_refused)
  written()
  ownfile.save = saved.save
  menu.EditQuiet, learn.StillMs, menu.MessageTime = saved.quiet, saved.still, saved.time
  learn.target(nil)
  learn.File, learn.pickup = saved.file, saved.pickup
  learn.start()
  for _, name in ipairs(Settings) do S.set(1, name, saved[name]) end
  display.dismiss()
  return check.done()
end

return M
