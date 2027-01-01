-- Test of the actions (lua/actions.lua) and of the controls settings
-- (config.lua's "buttons" and "encoders" kinds). Run with the console command "test
-- actions". Each check logs a line only if it fails; the hash covers every
-- check's name and result. Leaves the output unmuted, the master volume and
-- the tune offset as they were.

local native = require "native"
local actions = require "actions"
local hooks = require "hooks"
local tuning = require "tuning"
local S = require "synth"
local config = require "config"

local M = {}

function M.run(log)
  local check = require("tests.check").new(log)
  local N = native

  -- Specs
  check("parse name", select(1, actions.parse("mute")), "mute")
  check("parse amount", select(2, actions.parse(" tune_up : 5 ")), 5)
  check("parse bad", actions.parse("a b"), nil)
  check("unknown", actions.run("no_such_action"), nil)

  -- Mute
  N.md_mute_set(0)
  check("mute", actions.run("mute"), true)
  check("muted", N.md_mute_get(), 1)
  actions.run("mute")
  check("unmuted", N.md_mute_get(), 0)
  actions.run("mute_on")
  check("mute_on", N.md_mute_get(), 1)
  actions.run("mute_off")
  check("mute_off", N.md_mute_get(), 0)

  -- Master volume, of 127
  local v0 = S.master_volume()
  N.md_master_volume(64 / 127)
  local v = S.master_volume()
  actions.run("volume_up")
  check("volume_up", S.master_volume() - v, 8)
  actions.run("volume_down:3")
  check("volume_down:3", S.master_volume() - v, 5)
  actions.run("volume:2", -2)
  check("volume turned", S.master_volume() - v, 1)
  N.md_master_volume(v0 / 127)

  -- A tap: the tempo said; while a MIDI clock drives, that
  do
    local tempo, menu = require "tempo", require "menu"
    local clock, was, say, driving = tempo.default, tempo.default.set, menu.message, tempo.default.driving
    local said
    menu.message = function(...) said = table.concat({ ... }, "|", 1, 3) end
    clock.driving, clock.taps = "internal", {}
    actions.run("tap")
    check("tap: the first", said, ("Tempo|Tap again|%.0f bpm"):format(tempo.bpm()))
    clock.taps = { clock.clock() - 500000 }
    actions.run("tap")
    check("tap: the second", said:match("^Tempo|Tapped|1[12]%d bpm$") ~= nil, true)
    clock.driving = "midi"
    actions.run("tap")
    check("tap: a MIDI clock", said, "Tempo|Not tapped|On MIDI clock")
    clock.driving, clock.taps, menu.message = driving, {}, say
    clock:set_bpm(was)
  end

  -- Tune offset (every TG)
  local t0 = tuning.offset()
  tuning.set_offset(0)
  actions.run("tune_up")
  check("tune_up", tuning.offset(), 1)
  actions.run("tune_down:10")
  check("tune_down:10", tuning.offset(), -9)
  actions.run("tune:5", 3)
  check("tune turned", tuning.offset(), 6)
  actions.run("tune_reset")
  check("tune_reset", tuning.offset(), tuning.base_offset())
  tuning.set_offset(t0)

  -- A panic: the action as System Reset for what makes notes (the hooks), the matrix's
  -- controllers and the effects' tails; a handler that panics in turn is not run again
  local midi, modmatrix = require "midi", require "modmatrix"
  local cleared, told, clear = 0, 0, N.md_fx_clear
  N.md_fx_clear = function() cleared = cleared + 1 clear() end
  hooks.on("midi.panic", function() told = told + 1 midi.panic() end, { name = "test_actions" })
  modmatrix.route { source = "mod_wheel", target = "tg1.cutoff", depth = 1 }
  midi.input("test", 0xB0, 1, 127)
  check("panic: the wheel is up", modmatrix.value("mod_wheel"), 1)
  actions.run("panic")
  check("panic: the hooks run once, the tails go", told .. " " .. tostring(cleared > 0), "1 true")
  check("panic: the matrix's wheel at rest", modmatrix.value("mod_wheel"), 0)
  -- (over MIDI: CC 120 and FF clear the tails, CC 123 and 121 do not)
  local channel = S.get(1, "channel")
  S.set(1, "channel", 1)
  hooks.off("midi.panic", "test_actions")
  for _, x in ipairs { { 0xB0, 123, 0 }, { 0xB0, 121, 0 }, { 0xB0, 120, 1 } } do
    cleared = 0
    midi.input("test", x[1], x[2], 0)
    check(("CC %d: the tails"):format(x[2]), cleared, x[3])
    cleared = 0
    midi.play(x[1], x[2], 0)
    check(("CC %d of a script: the tails"):format(x[2]), cleared, x[3])
  end
  S.set(1, "channel", channel)
  N.md_fx_clear = clear
  modmatrix.release("script")

  -- A script's own action, and a built-in one it replaces
  local ran = 0
  actions.register("test_action", function(a, steps) ran = ran + (a or 1) * (steps or 1) end, "test")
  actions.register("mute", function() ran = ran + 100 end, "test")
  actions.run("test_action:2", 3)
  actions.run("mute")
  check("registered", ran, 106)
  check("listed", table.concat(actions.list(), ","):find("test_action") ~= nil, true)
  actions.release("test")
  check("removed", actions.run("test_action"), nil)
  actions.run("mute")
  check("built-in back", N.md_mute_get(), 1)
  N.md_mute_set(0)

  -- An action runs as its owner's; one that fails goes, and what it
  -- replaced is back; a script's nil takes away only its own
  local whose
  actions.register("mute", function() whose = hooks.owner_now() error("broken") end, "test")
  check("failed", select(2, actions.run("mute")), "action mute failed")
  check("run as its owner's", whose, "test")
  actions.run("mute")
  check("built-in back after the failure", N.md_mute_get(), 1)
  N.md_mute_set(0)
  actions.register("mute", function() end, "test")
  for _ = 1, 30000 do actions.register("mute", function() end, "test") end      -- (it stacked them all)
  actions.register("mute", nil, "test")
  actions.run("mute")
  check("nil: the built-in stays", N.md_mute_get(), 1)
  N.md_mute_set(0)

  -- set: a TG setting (one TG, every TG, stepped) and an effect's
  check("parse arg", select(3, actions.parse("set:tg2.cutoff+5")), "tg2.cutoff+5")
  check("set: a script's name with a -", table.concat({ actions.set_parts("script.my-arp.gate-7") }, " "), "script.my-arp.gate - 7")
  check("set: a step down", table.concat({ actions.set_parts("tg2.cutoff-7") }, " "), "tg2.cutoff - 7")
  check("set: a step alone", actions.set_parts("tg2.cutoff"), nil)
  local cut1, cut2 = S.get(1, "cutoff"), S.get(2, "cutoff")
  local res = {}
  for tg = 1, N.md_tg_count() do res[tg] = S.get(tg, "resonance") end
  local mode2 = S.get(2, "portamento.mode")
  actions.run("set:tg2.cutoff=50")
  check("set one TG", S.get(2, "cutoff") .. " " .. S.get(1, "cutoff"), "50 " .. cut1)
  actions.run("set:tg2.cutoff+5", -2)
  check("set stepped", S.get(2, "cutoff"), 40)
  actions.run("set:resonance=7")
  check("set every TG", S.get(1, "resonance") .. " " .. S.get(2, "resonance"), "7 7")
  actions.run("set:tg2.portamento.mode=full_time")
  check("set a choice", S.get(2, "portamento.mode"), "full_time")
  actions.run("set:tg2.cutoff+500")
  check("set kept to range", S.get(2, "cutoff"), 99)
  local fx = require "fx"
  local level = fx.get("reverb", "level")
  actions.run("set:reverb.level=0.5")
  check("set effect", fx.get("reverb", "level"), 0.5)
  actions.run("set:reverb.level-0.25")
  check("set effect stepped", fx.get("reverb", "level"), 0.25)
  fx.set("reverb", "level", level)
  check("set unknown", actions.run("set:no_such=1"), true)
  -- every TG setting of a performance file, in its form, and the controls
  local low2, voice2 = S.get(2, "note_low"), S.get(2, "voice")
  actions.run("set:tg2.note_low=36")
  check("set note limit", S.get(2, "note_low"), 36)
  actions.run("set:tg2.voice=7")
  check("set voice", S.get(2, "voice") .. " " .. S.tg_state(2).voice, "7 7")
  actions.run("set:tg2.voice+40")
  check("set voice kept to range", S.get(2, "voice"), 32)
  actions.run("set:all.resonance=9")
  check("set all.", S.get(1, "resonance") .. " " .. S.get(2, "resonance"), "9 9")
  check("set a control", actions.run("set:tg2.sustain=127"), true)
  actions.run("set:tg2.sustain=0")
  -- a voice parameter, in a voice table's numbers (patch.lua), or by name
  local alg, det, mode = S.voice_get(2, "algorithm"), S.voice_get(2, "op1.detune"), S.voice_get(2, "op1.mode")
  local targets = require "targets"
  actions.run("set:tg2.voice.algorithm=5")
  check("set voice.algorithm: 1-32", S.voice_get(2, "algorithm"), 4)
  check("get voice.algorithm", targets.find("tg2.voice.algorithm").get(2), 5)
  actions.run("set:tg2.op1.detune=-7")
  check("set op1.detune: -7..7", S.voice_get(2, "op1.detune"), 0)
  actions.run("set:tg2.op1.detune+20")
  check("set op1.detune kept to range", S.voice_get(2, "op1.detune"), 14)
  actions.run("set:tg2.op1.mode=fixed")
  check("set op1.mode by name", S.voice_get(2, "op1.mode"), 1)
  check("set op1.mode: not a name of it", select(2, targets.find("tg2.op1.mode").set(2, "loud")),
        "op1.mode: loud is not a value of it")
  check("voice.transpose range", targets.find("voice.transpose").min .. " " .. targets.find("voice.transpose").max,
        "-24 24")
  -- a CC's target the other way round, and the same one plain beside it (targets.lua)
  local turned, plain = targets.find("-tg2.voice.op1.detune"), targets.find("tg2.voice.op1.detune")
  if turned then
    targets.cc(turned)(127)
    check("a turned target: 127 is the least", S.voice_get(2, "op1.detune"), 0)
    check("its position", targets.position(turned), 127)
    targets.cc(plain)(127)
    check("the plain one is as it was", S.voice_get(2, "op1.detune"), 14)
    check("the turned one's position", targets.position(turned), 0)
  end
  targets.cc(targets.find("-cutoff"))(2, 127)
  check("a turned setting", S.get(2, "cutoff"), targets.find("cutoff").min)
  check("a turned one that is not there", targets.find("-no_such"), nil)
  S.voice_set(2, "algorithm", alg)
  S.voice_set(2, "op1.detune", det)
  S.voice_set(2, "op1.mode", mode)
  check("get unknown", S.get(2, "no_such"), nil)
  check("set bad value", select(2, S.set(2, "channel", 17)), "channel: 17 is not a value of it")
  S.set(2, "note_low", low2)
  S.set(2, "voice", voice2)
  S.set(1, "cutoff", cut1)
  S.set(2, "cutoff", cut2)
  for tg, r in pairs(res) do S.set(tg, "resonance", r) end
  S.set(2, "portamento.mode", mode2)

  -- The settings: controls.buttons
  local function buttons(v)
    local _, w = config.resolve({ controls = { buttons = v } })
    return #w == 0, table.concat(w, "; ")
  end
  check("buttons pin", buttons { { pin = 5, click = "mute" } }, true)
  -- a MIDI button is a CC's entry in midi.cc, not a controls.buttons one
  local _, wcc = config.resolve({ midi = { cc = { [20] = { long_press = "tune_reset", double_click = "panic" } } } })
  check("midi.cc button", #wcc, 0)
  check("buttons cc", buttons { { cc = 20, click = "mute" } }, false)
  check("buttons none", buttons {}, true)
  check("buttons no trigger", buttons { { pin = 5 } }, false)
  check("buttons bad pin", buttons { { pin = 60, click = "mute" } }, false)
  check("buttons bad field", buttons { { pin = 5, clik = "mute" } }, false)
  check("buttons not a list", buttons { x = { pin = 5, click = "mute" } }, false)
  check("buttons hold", buttons { { pin = 5, hold = "reboot", hold_time = 3000 } }, true)
  check("buttons bad hold time", buttons { { pin = 5, hold = "reboot", hold_time = 0 } }, false)
  check("buttons hold time only", buttons { { pin = 5, hold_time = 3000 } }, false)
  check("buttons warning", select(2, buttons { { pin = 5 } }),
        "controls.buttons: a table is not a list of { pin = pin, [click, double_click, long_press, hold, press, release = \"action\" or { \"action\", ... }], [hold_time = ms] } (a trigger at least)")

  -- One bad entry: the others kept
  local c, wl = config.resolve({ controls = { buttons = { { pin = 5, click = "mute" }, { pin = 6 } } },
               midi = { cc = { [20] = "cutoff", [21] = { click = {} }, [200] = "pan" } } })
  check("one bad button: the other kept", #c.controls.buttons == 1 and c.controls.buttons[1].pin, 5)
  check("one bad CC: the other kept", c.midi.cc[20], "cutoff")
  check("one bad CC: left out", c.midi.cc[21], nil)
  check("bad entries named", table.concat(wl, "; "):match("midi.cc: (%[200%], %[21%]) left out") or table.concat(wl, "; "),
        "[200], [21]")

  -- The settings: controls.encoders, and pins in use (no display, the
  -- default: an HD44780 on GPIO pins would take 4, 17 and 22-25)
  local function encoders(v, more)
    local root = { controls = { encoders = v } }
    for k, x in pairs(more or {}) do root[k] = x end
    local c, w = config.resolve(root)
    w = table.concat(w, "; ")
    return not w:find(" is not ") and #c.controls.encoders or nil, w    -- nil: not valid
  end
  local E = { clock = 17, data = 27, turn = "volume" }
  check("encoders one", encoders { E }, 1)
  check("encoders switch", encoders { { clock = 17, data = 27, switch = 22, turn = "volume:4",
    click = "mute", resolution = "Half" } }, 1)
  check("encoders same pin", encoders { { clock = 17, data = 17, turn = "volume" } }, nil)
  check("encoders no turn", encoders { { clock = 17, data = 27 } }, nil)
  check("encoders click without switch", encoders { { clock = 17, data = 27, turn = "volume",
    click = "mute" } }, nil)
  check("encoders bad resolution", encoders { { clock = 17, data = 27, turn = "volume",
    resolution = "eighth" } }, nil)
  local many = {}               -- (one more than the C++ code has slots for)
  for i = 1, config.platform.MaxEncoders + 1 do many[i] = { clock = 2 * i + 12, data = 2 * i + 13, turn = "volume" } end
  check("encoders too many", encoders(many), nil)
  check("encoders press_turn", encoders { { clock = 17, data = 27, switch = 22, turn = "menu",
    press_turn = "menu_press", hold = "reboot", hold_time = 120000 } }, 1)
  check("encoders press_turn without switch", encoders { { clock = 17, data = 27, turn = "menu",
    press_turn = "menu_press" } }, nil)
  check("encoders default", encoders(nil), 1)
  check("encoders reset pin", encoders({ E }, { reset_button = { pin = 17 } }), 0)
  check("encoders reset pin warning", select(2, encoders({ E }, { reset_button = { pin = 17 } })),
        "controls.encoders[1].clock: pin 17 is used by reset_button.pin (left out)")
  check("encoders twice", encoders { E, { clock = 5, data = 27, turn = "tune" } }, 1)
  check("encoders led", encoders({ E }, { midi_led = { pin = 27 } }), 0)
  local c, w = config.resolve({ controls = { encoders = { { clock = 17, data = 27, switch = 22,
    turn = "volume", click = "mute" } }, buttons = { { pin = 22, click = "panic" }, { pin = 5, click = "panic" } } } })
  check("button on encoder switch", #c.controls.buttons, 1)
  check("button on encoder switch warning", table.concat(w, "; "),
        "controls.buttons[1].pin: pin 22 is used by controls.encoders[1].switch (left out)")

  -- Settings that name an action that is not there
  local fault = require "fault"
  local warn, said = fault.warn, {}
  fault.warn = function(_, text) said[#said + 1] = text:match("^(.-): no action") or text end
  actions.check({ midi = { cc = { [20] = "cutoff", [21] = "action:mute", [22] = "action:nosuch", [23] = { click = "gone" } } },
    controls = { buttons = { { pin = 5, click = "mute", hold = { "panic", "nosuch:3" } } },
                 encoders = { { turn = "volume:4", press_turn = "menu_press", click = "select" } } },
    gamepad = { bindings = { x = "nosuch", a = "note:60", b = "cc:64", y = false, lb = { "mute", "home" },
                             left_x = "bend", rt = "aftertouch", rb = "chord:60+64", lt = "chord:60+200" } } })
  fault.warn = warn
  table.sort(said)
  check("actions that are not there", table.concat(said, " "),
        "controls.buttons[1].hold gamepad.bindings.lt: not a chord: chord:60+200 gamepad.bindings.x midi.cc[22] midi.cc[23].click")

  -- An arrow goes up a list as it is read, and a value up (an encoder's step on is the next item)
  local menu = require "menu"
  menu.go("/TG1/Cutoff")
  local cutoff = S.get(1, "cutoff")
  S.set(1, "cutoff", 50)
  actions.run("arrow_up")
  check("arrow up: a value is more", S.get(1, "cutoff"), 51)
  actions.run("arrow_down")
  check("arrow down: and less", S.get(1, "cutoff"), 50)
  menu.event("back")
  actions.run("arrow_down")
  check("arrow down: a list's next item", (menu.current()).name, "Resonance")
  actions.run("arrow_up")
  check("arrow up: the one before", (menu.current()).name, "Cutoff")
  S.set(1, "cutoff", cutoff)
  menu.event("home")

  return check.done()
end

return M
