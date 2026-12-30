-- Test of the USB game controllers (lua/gamepad.lua, midi/gamepad.cpp).
-- Run with the console command "test gamepad".
--
-- QEMU has no pads: md_test_pad_push gives pad 1 (and 2) a state as if one
-- had sent it, then gamepad.poll() reads it as the task would. Checked:
-- the state read (a known pad's names, the sticks' dead zone and sign, a
-- generic pad's b1/axis1 and D-pad, a DualSense's by M.Maps), the default bindings run their actions, a
-- press and release between two reads is seen, a button with another held
-- ("y+up"), the bindings over the default (settings, a performance's,
-- a script's, false), notes and CCs while held and let go when unplugged; what a pad
-- plays with no set-up (the chord, the sticks, the triggers), that all of it ends in each way there
-- is, that a mod route's source plays nothing by default, and that a stick makes no garbage;
-- the "gamepad" hook first, M.Enabled, the way of a PC keyboard's keys (the
-- welcome ended by a button that does nothing else, a page that has the keys,
-- which has its repeats too), the mod matrix sources, rumble and LEDs refused
-- without a device.

local ffi = require "ffi"
local native = require "native"
local gamepad = require "gamepad"
local actions = require "actions"
local config = require "config"
local fault = require "fault"
local hooks = require "hooks"
local modmatrix = require "modmatrix"
local display = require "display"
local keycodes = require "keycodes"
local menu = require "menu"
local pckeyboard = require "pckeyboard"
local sched = require "sched"
local hash = require "tests.hash"

local M = {}
local T = native.test
local B = gamepad.Buttons

function M.run(log)
  local h = hash.new()
  local count, failed = 0, 0
  local function check(name, got, want)
    count = count + 1
    h:add(name .. "=" .. tostring(got))
    if got ~= want then
      failed = failed + 1
      log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
    end
  end

  -- the actions the bindings run, recorded (the test's own: released after)
  local ran = {}
  local function record(name) actions.register(name, function() ran[#ran + 1] = name end, "test") end
  local function record_all()   -- (again after hooks.release("test"))
    for _, name in ipairs({ "arrow_up", "arrow_down", "select", "back", "home", "panic", "press_up", "tg_up",
                            "tg_down", "program_up", "program_down", "perf_up", "perf_down", "reset", "mute", "help" }) do
      record(name)
    end
  end
  record_all()
  local function took()
    local s = table.concat(ran, " ")
    ran = {}
    return s
  end
  -- the MIDI the buttons send, recorded
  local sent, quiet_sent = {}, false
  local inject = native.md_midi_inject
  native.md_midi_inject = function(dev, msg, n, cable)
    if quiet_sent then sent[0] = (sent[0] or 0) + 1 return 1 end
    sent[#sent + 1] = n == 2 and ("%s %02X %d"):format(tostring(dev), msg[0], msg[1])
                      or ("%s %02X %d %d"):format(tostring(dev), msg[0], msg[1], msg[2])
    return 1
  end
  local function midi()
    local s = table.concat(sent, ", ")
    sent = {}
    return s
  end
  local repeat_delay, enabled = gamepad.RepeatDelay, gamepad.Enabled
  gamepad.RepeatDelay = 0       -- (the main loop does not run during the test)
  gamepad.Enabled = true

  local st = ffi.new("md_pad_state")
  local function push(pad, buttons, axes, props, hat, product)
    st.buttons = buttons or 0
    st.properties = props or 1 + 2 + 8         -- known, LED, rumble
    st.vendor, st.product = product and 0x054c or 0x045e, product or 0x028e
    st.nbuttons, st.naxes, st.nhats = 19, 6, hat and 1 or 0
    st.hats[0] = hat or 0
    for i = 0, 15 do st.axis[i], st.axis_min[i], st.axis_max[i] = 128, 0, 255 end
    st.axis[4], st.axis[5] = 0, 0
    for i, v in pairs(axes or {}) do st.axis[i] = v end
    T.md_test_pad_push(pad - 1, st)
  end
  local function poll() gamepad.poll() end
  local function tap(name)                      -- pressed, a read, let go, a read
    push(1, B[name]) poll()
    push(1, 0) poll()
  end

  local ok, err = pcall(function()
    -- 1. no pad
    T.md_test_pad_push(0, nil)
    T.md_test_pad_push(1, nil)
    poll()
    check("no pads", #gamepad.pads(), 0)
    check("no value", gamepad.value(1, "a"), nil)
    check("source 0 with no pad", modmatrix.value("pad1_left_x"), 0)

    -- 2. a known pad: its state
    push(1, 0)
    poll()
    check("one pad", table.concat(gamepad.pads(), ","), "1")
    local s = gamepad.state(1)
    check("known", s.known, true)
    check("vendor", ("%04x:%04x"):format(s.vendor, s.product), "045e:028e")
    check("centre: 0 (dead zone)", gamepad.value(1, "left_x"), 0)
    check("trigger at rest", gamepad.value(1, "rt"), 0)
    push(1, 0, { [0] = 255, [1] = 0, [5] = 255 })
    poll()
    check("stick right: 1", gamepad.value(1, "left_x"), 1)
    check("stick up (Circle's 0): 1", gamepad.value(1, "left_y"), 1)
    check("trigger full", gamepad.value(1, "rt"), 1)
    check("raw axis 1", gamepad.value(1, "axis1"), 1)
    check("source", modmatrix.value("pad1_left_x"), 1)
    check("source of a button", modmatrix.value("pad1_a"), 0)
    push(1, 0)
    poll()
    took()

    -- 3. the default bindings
    for _, name in ipairs({ "up", "down", "right", "a", "left", "b", "back", "start",
                            "lb", "rb", "lt", "rt", "guide" }) do tap(name) end
    check("defaults", took(),
          "arrow_up arrow_down select select back back home panic perf_down perf_up help")
    midi()
    push(1, B.y) poll()
    for _, name in ipairs { "lb", "rb", "lt", "rt" } do push(1, B.y + B[name]) poll() push(1, B.y) poll() end
    push(1, B.y + B.lt, { [4] = 255 }) poll()
    push(1, B.y, { [4] = 128 }) poll()
    push(1, 0, { [4] = 64 }) poll()
    push(1, 0) poll()
    check("with Y: the TG, the program", took(), "tg_down tg_up program_down program_up program_down")
    check("and no pedal with it", midi(), "")
    push(1, B.back) poll()
    push(1, B.back + B.start) poll()
    push(1, 0) poll()
    check("Back and Start", took(), "home reset")
    push(1, B.start) poll()
    push(1, B.start + B.back) poll()
    push(1, 0) poll()
    check("Start and Back", took(), "panic reset")
    tap("plus") tap("minus")
    check("a Switch pad's", took(), "panic home")
    -- pressed and let go between two reads: seen once
    push(1, B.a) push(1, 0) poll()
    check("a quick press", took(), "select")
    -- let go and pressed again between two reads
    push(1, B.b) poll()
    push(1, 0) push(1, B.b) poll()
    push(1, 0) poll()
    check("let go and pressed again", took(), "back back")
    -- with another held: Y and up
    push(1, B.y) poll()
    push(1, B.y + B.up) poll()
    push(1, 0) poll()
    check("y+up", took(), "press_up")
    check("held as a source", (function()
      push(1, B.x) poll()
      local v = modmatrix.value("pad1_x")
      push(1, 0) poll()
      return v
    end)(), 1)

    -- 4. bindings over the default
    midi()
    gamepad.configure({ gamepad = { enabled = true, bindings = { x = "mute", start = false,
                                    a = "note:60", lb = "cc:64" } } })
    tap("x") tap("start")
    check("settings: x mute, start nothing", took(), "mute")
    push(1, B.a) poll()
    check("note on", midi(), "upad1 90 60 100")
    push(1, 0) poll()
    check("note off", midi(), "upad1 80 60 0")
    tap("lb")
    check("CC held and let go", midi(), "upad1 B0 64 127, upad1 B0 64 0")
    check("set_bindings", gamepad.set_bindings({ x = "help" }, "performance"), true)
    tap("x")
    check("a performance's over the settings'", took(), "help")
    hooks.as("test", function() gamepad.set_bindings({ x = "tg_up" }) end)
    tap("x")
    check("a script's over the performance's", took(), "tg_up")
    hooks.release("test")
    record_all()                                -- (released with the script)
    tap("x")
    check("the script gone: the performance's", took(), "help")
    gamepad.set_bindings(nil, "performance")
    gamepad.configure({ gamepad = { enabled = true } })
    tap("x")
    check("the settings without bindings: x nothing", took(), "")
    check("a bad binding", gamepad.set_bindings(5), nil)

    -- 4b. what it plays with no set-up
    local on = "upad1 90 48 100, upad1 90 58 100, upad1 90 62 100, upad1 90 63 100, upad1 90 67 100"
    local off = "upad1 80 48 0, upad1 80 58 0, upad1 80 62 0, upad1 80 63 0, upad1 80 67 0"
    gamepad.configure({ gamepad = { enabled = true } })
    midi()
    push(1, B.x) poll()
    check("X: the chord", midi(), on)
    push(1, 0) poll()
    check("let go", midi(), off)
    local function stick(a) push(1, 0, a) poll() return midi() end
    check("left stick right: the bend up", stick { [0] = 255 }, "upad1 E0 127 127")
    check("there still: nothing", stick { [0] = 255 }, "")
    check("left: down", stick { [0] = 0 }, "upad1 E0 0 0")
    check("within the dead zone: the middle", stick { [0] = 120 }, "upad1 E0 0 64")
    check("trembling there: nothing", stick { [0] = 135 }, "")
    check("up: the mod wheel", stick { [1] = 0 }, "upad1 B0 1 127")
    check("down: 0", stick { [1] = 255 }, "upad1 B0 1 0")
    check("back: nothing more", stick {}, "")
    check("the right stick: nothing", stick { [2] = 255, [3] = 0 }, "")
    push(1, B.lt, { [4] = 255 }) poll()
    check("LT: sustain, once", midi(), "upad1 B0 64 127")
    push(1, B.lt, { [4] = 255, [5] = 10 }) poll()
    check("RT within the dead zone: nothing", midi(), "")
    push(1, B.lt + B.rt, { [4] = 255, [5] = 255 }) poll()
    check("RT: aftertouch", midi(), "upad1 D0 127")
    check("both let go", (stick {}:gsub("upad1 D0 0", "P"):gsub("upad1 B0 64 0", "S"):gsub("S, P", "P, S")), "P, S")
    check("no action by any of it", took(), "")

    -- each way that all of it ends: the chord, the bend, the wheel, the pedal and the pressure held
    local function ended()
      local list = {}
      for m in (midi() .. ", "):gmatch("(.-), ") do list[#list + 1] = m end
      table.sort(list)
      return table.concat(list, ", ")
    end
    local all_off = off .. ", upad1 B0 1 0, upad1 B0 64 0, upad1 D0 0, upad1 E0 0 64"
    local held_axes = { [0] = 255, [1] = 0, [4] = 255, [5] = 255 }
    local function ends(what, by, again)
      push(1, 0) poll()
      push(1, B.x + B.lt + B.rt, held_axes) poll()
      midi()
      by()
      check(what .. ": all ends", ended(), all_off)
      if again == false then return end
      push(1, B.x + B.lt + B.rt, { [0] = 250, [1] = 5, [4] = 250, [5] = 250 }) poll()
      check(what .. ": held on, nothing", midi(), "")
      push(1, 0) poll()
      check(what .. ": let go, nothing", midi(), "")
      check(what .. ": and then as before", stick { [0] = 255 } .. " " .. stick {}, "upad1 E0 127 127 upad1 E0 0 64")
    end
    ends("a panic", function() hooks.run("midi.panic") end)
    ends("a panic of its channel", function() hooks.run("midi.panic", 1, 120) end)
    ends("another performance", function() hooks.run("performance.load", {}, {}) end)
    ends("a performance's bindings", function() gamepad.set_bindings({ b = "mute" }, "performance") end)
    ends("and without them", function() gamepad.set_bindings(nil, "performance") end)
    ends("the settings", function() gamepad.configure({ gamepad = { enabled = true, bindings = { b = "mute" } } }) end)
    ends("off", function() gamepad.Enabled = false poll() end, false)
    push(1, B.x, { [0] = 200 }) poll()
    check("off: nothing plays", midi(), "")
    gamepad.Enabled = true poll()
    push(1, 0) poll()
    ends("pulled out", function() T.md_test_pad_push(0, nil) poll() end, false)
    push(1, 0, held_axes) poll()
    check("held as it comes: nothing", stick { [0] = 250, [4] = 250 }, "")
    push(1, 0) poll()
    push(1, B.x) poll()
    midi()
    hooks.run("midi.panic", 2, 120)
    check("another channel's panic: it plays on", midi(), "")
    push(1, 0) poll()
    check("until let go", midi(), off)
    took()

    -- a control that a route has for its source plays nothing, unless it is bound on purpose
    modmatrix.set { routes = { { source = "pad1_left_x", target = "cutoff", depth = 10 },
                               { source = "lfo1", by = "pad1_x", target = "cutoff", depth = 1 },
                               { source = "pad1_rb", target = "cutoff", depth = 1 },
                               { source = "pad2_lt", target = "cutoff", depth = 1 } } }
    push(1, B.x + B.rb, { [0] = 255, [4] = 255 }) poll()
    check("a route's source: no bend, no chord; another pad's: as ever", midi() .. took(), "upad1 B0 64 127")
    push(1, 0) poll()
    midi()
    gamepad.set_bindings({ left_x = "cc:20", x = "note:50", lt = "program_down" }, "performance")
    push(1, B.x + B.lt, { [0] = 255, [4] = 255 }) poll()
    push(1, 0) poll()
    check("bound on purpose: played, and a trigger a button", midi() .. took(),
          "upad1 90 50 100, upad1 B0 20 127, upad1 80 50 0, upad1 B0 20 0program_down")
    gamepad.set_bindings(nil, "performance")
    modmatrix.set(nil)
    push(1, 0, { [0] = 255 }) poll()
    modmatrix.set { routes = { { source = "pad1_left_x", target = "cutoff", depth = 10 } } }
    midi()
    check("a route made meanwhile: it ends", stick { [0] = 250 } .. stick { [0] = 255 }, "upad1 E0 0 64")
    modmatrix.set(nil)
    push(1, 0) poll()

    -- wrong ones
    local warn, warned = fault.warn, {}
    fault.warn = function(_, text) warned[#warned + 1] = text end
    gamepad.set_bindings({ x = "chord:48+200", a = "chord:1+2+3+4+5+6+7+8+9", y = "note:60+61", left_x = "mute", left_y = "cc:120" }, "performance")
    tap("x") tap("x") tap("a") tap("y")
    stick { [0] = 255, [1] = 0 } stick {} stick { [0] = 255, [1] = 0 } stick {}
    gamepad.set_bindings(nil, "performance")
    fault.warn = warn
    table.sort(warned)
    check("wrong ones, each said once", table.concat(warned, "; "),
          'a: chord:1+2+3+4+5+6+7+8+9: 8 notes at most; left_x: "cc:N", "bend" or "aftertouch", not mute; '
          .. 'left_y: not a CC 0-119: cc:120; x: not a chord: chord:48+200; y: note:60+61: 1 notes at most')
    check("and nothing played", midi() .. took(), "")

    -- a stick that moves makes no garbage
    quiet_sent = true
    local axes, polls = { [0] = 0, [1] = 0 }, 0
    local function sweep(times)
      for i = 1, times do
        st.axis[0], st.axis[1] = i % 256, (i * 3) % 256
        T.md_test_pad_push(0, st)
        poll()
        polls = polls + 1
      end
    end
    push(1, 0, axes) poll()
    push(1, 0) poll()
    -- (once it is compiled: interpreted, each poll makes 480 bytes. What LuaJIT compiles differs from run to run, and in
    -- some a poll was left with 48: then it is compiled anew, five times at most)
    local made, tries = nil, 0
    repeat
      if jit and tries > 0 then jit.flush() end
      tries = tries + 1
      sweep(300)
      collectgarbage() collectgarbage "stop"
      local before = collectgarbage "count"
      if jit then jit.off() end
      sweep(1000)
      if jit then jit.on() end
      made = collectgarbage "count" - before
      collectgarbage "restart"
    until made < 8 or tries == 5
    push(1, 0) poll()
    quiet_sent = false
    log(("%d polls of a stick that moves: %.1f KB of garbage, %d messages (compiled %d times)"):format(1000, made, sent[0], tries))
    check("a stick that moves: no garbage", made < 8, true)
    sent = {}

    -- the display says it, as a pad comes
    local display_message, told = menu.message, {}
    menu.message = function(a, b, c) told[#told + 1] = a .. b .. "|" .. c end
    display.dismiss()
    local function comes(vendor, bindings)
      T.md_test_pad_push(0, nil) poll()
      gamepad.set_bindings(bindings, "performance")
      push(1, 0, nil, nil, nil, vendor == 0x054c and 0x05c4 or nil) poll()
      gamepad.set_bindings(nil, "performance")
      local s = table.concat(told, " ")
      told = {}
      return s
    end
    check("a pad comes", comes(0x045e), "Game pad|X plays a chord")
    check("a PlayStation's", comes(0x054c), "Game pad|Square: a chord")
    menu.welcome("Hello")
    check("plugged in: over the welcome", comes(0x045e) .. tostring(display.welcome_lines()), "Game pad|X plays a chordnil")
    check("with a note", comes(0x045e, { x = "note:60" }), "Game pad|X plays a note")
    check("with none", comes(0x045e, { x = "mute" }), "")
    menu.message = display_message
    T.md_test_pad_push(0, nil) poll()
    push(1, 0) poll()
    midi() took()

    -- 5. unplugged while a note is held: it ends
    gamepad.configure({ gamepad = { enabled = true, bindings = { a = "note:62" } } })
    push(1, B.a) poll()
    midi()
    T.md_test_pad_push(0, nil)
    poll()
    check("unplugged: the note ends", midi(), "upad1 80 62 0")
    check("no pad again", #gamepad.pads(), 0)
    gamepad.configure({ gamepad = { enabled = true } })

    -- 6. the gamepad hook first, and M.Enabled
    push(1, 0) poll()
    local seen = {}
    hooks.on("gamepad", function(n, name, down)
      seen[#seen + 1] = ("%d %s %s"):format(n, name, tostring(down))
      return name == "up"
    end, { owner = "test" })
    tap("up") tap("down")
    check("the hook sees each", table.concat(seen, ", "),
          "1 up true, 1 up false, 1 down true, 1 down false")
    check("the hook used up up", took(), "arrow_down")
    hooks.release("test")
    record_all()
    gamepad.configure({ gamepad = { enabled = false } })
    tap("up")
    check("off: nothing", took(), "")
    check("off: still read", gamepad.state(1) ~= nil, true)
    gamepad.configure({ gamepad = { enabled = true, bindings = { a = "note:60" } } })
    push(1, B.a) poll()
    midi()
    gamepad.configure({ gamepad = { enabled = false, bindings = { a = "note:60" } } })
    check("off while a note is held: it ends", midi(), "upad1 80 60 0")
    push(1, 0) poll()
    check("and that is all", midi(), "")
    gamepad.configure({ gamepad = { enabled = true, bindings = { a = "note:60" } } })
    push(1, B.a) poll()
    midi()
    hooks.on("gamepad", function() return true end, { owner = "test" })
    push(1, 0) poll()
    check("the let-go used by a hook: the note ends", midi(), "upad1 80 60 0")
    hooks.release("test")
    record_all()
    gamepad.configure({ gamepad = { enabled = true } })

    -- 6b. as a keyboard's keys: the welcome, then a page that has the keys
    local quiet = menu.WelcomeQuiet
    menu.WelcomeQuiet = 0
    menu.welcome("Hello")
    local type0 = config.current.display.type
    config.current.display.type = "hd44780"     -- (someone sees it)
    tap("down")
    check("the welcome is ended, and that is all", tostring(display.welcome_lines()) .. took(), "nil")
    config.current.display.type = type0
    tap("down")
    check("then it is the menus' again", took(), "arrow_down")
    menu.WelcomeQuiet = quiet
    local got = {}
    local page = { repeats = function(code) return code == keycodes.Down end,
                   key = function(code, _, pad) got[#got + 1] = code .. tostring(pad) return code ~= keycodes.Home end }
    pckeyboard.take(page)
    tap("down") tap("b") tap("back") tap("start")
    check("a page has the pad's keys", table.concat(got, " "),
          ("%dtrue %dtrue %dtrue"):format(keycodes.Down, keycodes.Escape, keycodes.Home))
    check("what it does not use is as bound", took(), "home panic")
    got, gamepad.RepeatDelay = {}, 5
    push(1, B.down) poll()
    local till = sched.now() + (5 + 2.5 * gamepad.RepeatEvery) * 1000
    while sched.now() < till do sched.run() end
    check("held, it repeats there", #got, 4)
    push(1, 0) poll()
    till = sched.now() + 2 * gamepad.RepeatEvery * 1000
    while sched.now() < till do sched.run() end
    check("let go, no more", #got, 4)
    gamepad.RepeatDelay = 0
    pckeyboard.leave(page)
    took()

    -- 7. a generic pad, and a second pad
    push(2, 1 + 4, { [2] = 255 }, 0)
    poll()
    local g = gamepad.state(2)
    check("generic: not known", g.known, false)
    check("generic: b1 held", gamepad.value(2, "b1"), 1)
    check("generic: b2 not", gamepad.value(2, "b2"), 0)
    check("generic: b3 held", gamepad.value(2, "b3"), 1)
    check("generic: axis3", gamepad.value(2, "axis3"), 1)
    check("generic: no left_x", gamepad.value(2, "left_x"), nil)
    poll()                              -- (its state is read again, a new table)
    local names = g.names
    poll()
    check("nothing new: not worked out again", g.names == names, true)
    check("two pads", table.concat(gamepad.pads(), ","), "1,2")

    -- 7a. a generic pad's D-pad (a hat), and one that M.Maps names (a DualSense)
    took()
    push(2, 0, nil, 0, 8) poll()
    check("a hat let go", took(), "")
    push(2, 0, nil, 0, 0) poll()
    check("a hat up", took() .. tostring(gamepad.value(2, "up")), "arrow_up1")
    push(2, 0, nil, 0, 1) poll()
    check("a hat up and right: up held on", took() .. gamepad.value(2, "up") .. gamepad.value(2, "right"), "select11")
    push(2, 0, nil, 0, 4) poll()
    push(2, 0, nil, 0, 6) poll()
    push(2, 0, nil, 0, 15) poll()
    check("a hat down, left, let go", took() .. gamepad.value(2, "left"), "arrow_down back0")
    T.md_test_pad_push(1, nil) poll()
    push(2, 0, nil, 0, 8, 0x0ce6) poll()
    push(2, 2, { [0] = 255, [1] = 0, [4] = 255 }, 0, 8, 0x0ce6) poll()
    check("a DualSense: Cross is a", took(), "select")
    check("its axes", ("%g %g %g"):format(gamepad.value(2, "left_x"), gamepad.value(2, "left_y"), gamepad.value(2, "lt")), "1 1 1")
    push(2, 0x1000 + 0x200, nil, 0, 8, 0x0ce6) poll()
    check("its Options and PS button", took(), "help panic")
    midi()
    push(2, 1, { [0] = 255 }, 0, 8, 0x0ce6) poll()
    check("its Square and left stick play", (midi():gsub(" 100", "")), "upad2 90 48, upad2 90 58, upad2 90 62, upad2 90 63, upad2 90 67, upad2 E0 127 127")
    push(2, 0, nil, 0, 8, 0x0ce6) poll()
    midi()

    -- 7b. what is moved is counted (gamepad.activity): not a stick trembling
    -- at rest, but a slow move, and a button
    push(1, 0) poll()
    local moves = gamepad.activity()
    for i = 1, 6 do push(1, 0, { [0] = 128 + i % 2 * 5 }) poll() end
    check("a trembling stick: nothing", gamepad.activity() - moves, 0)
    for i = 1, 20 do push(1, 0, { [0] = 128 + 2 * i }) poll() end
    check("a slow move: some", gamepad.activity() - moves > 0, true)
    moves = gamepad.activity()
    tap("a")
    check("a button: pressed, let go", gamepad.activity() - moves >= 2, true)
    took()

    -- 8. rumble and LEDs: no device behind a test's pad
    check("rumble refused", gamepad.rumble(1, 1), false)
    check("led refused", gamepad.led(1, 1), false)
    check("rumble bad mode", gamepad.rumble(1, 7), false)
  end)
  if not ok then
    failed = failed + 1
    log("FAILED: " .. tostring(err))
  end

  T.md_test_pad_push(0, nil)
  T.md_test_pad_push(1, nil)
  poll()
  native.md_midi_inject = inject
  gamepad.RepeatDelay, gamepad.Enabled = repeat_delay, enabled
  gamepad.set_bindings(nil, "performance")
  gamepad.configure(config.current)
  hooks.release("test")
  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
