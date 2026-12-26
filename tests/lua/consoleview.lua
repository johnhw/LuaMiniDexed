-- Test of the Lua console over the whole screen (consoleview.lua,
-- screenconsole.lua), Tab in the consoles (complete.lua) and what sends
-- MIDI and OSC to the synth (send.lua; osc.run). Run with the console
-- command "test consoleview".
--
--   1. send.midi: each kind's bytes as the hook midi.in sees them, a note's
--      length, what is refused; send.osc: a setting set, refused each time.
--   2. complete.at: modules, functions, strings' names and values, the
--      parameters of a function.
--   3. F11 over a dashboard: the panel fills the screen within its margins,
--      its title names F11; it has the keys; what others print is not shown,
--      what its lines print is, also later; Tab; the dashboard's console is
--      apart; F11 back, the keys as they were; its text again at the next F11.
-- The hash covers each check's name and result.

local ffi = require "ffi"
local T = require("native").test
local screen = require "screen"
local panels = require "panels"
local sched = require "sched"
local hooks = require "hooks"
local pckeyboard = require "pckeyboard"
local K = require "keycodes"
local complete = require "complete"
local send = require "send"
local synth = require "synth"
local sc = require "screenconsole"
local view = require "consoleview"
local hash = require "tests.hash"
local screentest = require "tests.screentest"

local M = {}

function M.run(log)
  local guard = require "cpuguard"      -- (it may log its own lines here)
  guard.stop()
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

  -- 1. MIDI and OSC to the synth
  local seen = {}
  hooks.on("midi.in", function(_, data, n)
    local b = {}
    for i = 0, n - 1 do b[#b + 1] = ("%02X"):format(data[i]) end
    seen[#seen + 1] = table.concat(b, " ")
  end, { name = "t_send" })
  local function sent(t)
    seen = {}
    local ok = send.midi(t)
    return ok == true and table.concat(seen, ",") or ok
  end
  check("note_on", sent { note_on = 64 }, "90 40 64")
  check("note_on: velocity, channel", sent { note_on = 64, velocity = 1, channel = 16 }, "9F 40 01")
  check("note_off", sent { note_off = 64 }, "80 40 00")
  check("cc", sent { cc = 74, value = 90 }, "B0 4A 5A")
  check("program", (sent { program = 5, channel = 16 } or ""):sub(1, 5), "CF 05")
  check("bend", sent { bend = 8191 }, "E0 7F 7F")
  check("bend centred", sent { bend = 0 }, "E0 00 40")
  check("aftertouch", (sent { aftertouch = 80 } or ""):sub(1, 5), "D0 50")
  check("a key's aftertouch", sent { aftertouch = 80, note = 60 }, "A0 3C 50")
  check("bytes", sent { 0x90, 60, 0 }, "90 3C 00")
  check("a length: the note off", sent { note_on = 60, length = 0 }, "90 3C 64")
  screentest.until_(function() sched.run() return seen[2] end, 500)
  check("... comes", seen[2], "80 3C 00")
  for what, t in pairs { nothing = {}, ["two at once"] = { note_on = 1, cc = 2, value = 3 },
      ["not known"] = { note = 3, notes_on = 1 }, ["cc without a value"] = { cc = 1 },
      ["a note of 200"] = { note_on = 200 }, ["channel 0"] = { note_on = 1, channel = 0 },
      ["half a message"] = { 0x90, 60 }, ["no status"] = { 60, 60, 60 }, NaN = { note_on = 0 / 0 },
      ["a length in words"] = { note_on = 1, length = "long" } } do
    seen = {}
    local ok, why = send.midi(t)
    if ok ~= nil or type(why) ~= "string" or #seen > 0 then check("refused: " .. what, ok, nil) end
  end
  check("not a table", (send.midi(64)), nil)
  hooks.off("midi.in", "t_send")

  local cutoff = synth.get(1, "cutoff")
  check("osc: /tg/1/cutoff", send.osc("/tg/1/cutoff", 41) and synth.get(1, "cutoff"), 41)
  check("osc: /tg1/cutoff", send.osc("/tg1/cutoff", 42) and synth.get(1, "cutoff"), 42)
  check("osc: a wave by name", (send.osc("/tg1/op1/wave", "W1")), true)
  synth.set(1, "cutoff", cutoff)
  for i = 1, 2 do                       -- (the log says it once; this, each time)
    local ok, why = send.osc("/no/such", 1)
    check("osc: refused " .. i, ok == nil and why:find("no such address", 1, true) ~= nil, true)
  end
  local ok, why = send.osc("/tg1/no_such", 1)
  check("osc: not a setting", ok == nil and why:find("no_such", 1, true) ~= nil, true)
  check("osc: not an address", (send.osc("tg1")), nil)

  -- 2. completion
  local function at(text)
    local c = complete.at(text, sc.Env)
    local names = table.concat(c.names, " ")
    return #c.names == 1 and names .. c.ending(names) or names, c
  end
  local function has(text, name)
    local all = at(text)
    return (" " .. all .. " "):find(" " .. name .. " ", 1, true) ~= nil
  end
  check("a module", at("scree"):match("^screen screenconsole") ~= nil, true)
  check("a function", at("x = synth.note_of"), "note_off(")
  check("in any case", at("SYNTH.Master_V"), "")
  check("the last word in any case", at("synth.Master_V"), "master_volume(")
  check("a method", at("panels.get('x') synth:tg_cou"), "tg_count(")
  check("nothing after a call", at("f().x"), "")
  check("nothing in a number", at("12"), "")
  check("send_midi", at("send_m"), "send_midi(")
  check("send_midi's fields", at("send_midi{note_on=64, vel"), "velocity=")
  check("... in brackets too", at("send_midi({chan"), "channel=")
  check("a TG setting", at('synth.set(1, "cuto'), 'cutoff"')
  check("... to its dot", has('synth.set(1, "p', "pitch_bend."), true)
  check("... its values", at('synth.set(1, "portamento.mode", "full_t'), 'full_time"')
  check("a setting", at("config.get('sound.master_v"), "sound.master_volume'")
  check("a target", at('curves.play{target="tg1.op1.wav'), 'tg1.op1.wave"')
  check("osc: a TG", at('send_osc("/tg1'), "/tg1/")
  check("osc: a parameter", at('send_osc("/tg1/cuto'), '/tg1/cutoff"')
  check("osc: an operator's", at('send_osc("/tg/1/op1/wav'), '/tg/1/op1/wave"')
  check("osc: its values", has('send_osc("/tg1/op1/wave", "', "czsaw"), true)
  check("osc: an action", at('send_osc("/action/pani'), '/action/panic"')
  check("a command", at(":fault"), "faults ")
  local _, c = at("synth.set(")
  check("the parameters", c.hint, "synth.set(tg, path, v)")
  check("what they all begin with", complete.common { "abcd", "abxy", "ab" }, "ab")
  for _, text in ipairs { "", "(", "((", "}", '"', "'\\", "a.b.c.", "..", "x[", "-- a", ":", ": ", "{,", "nil.",
                          'f("a", "', "synth.set(1,\"\\", "synth..x", "_G._G.", "ed:" } do
    local fine, err = pcall(complete.at, text, sc.Env)
    if not fine then check("no error for " .. text, err, "") end
  end

  -- 3. on the screen
  if not screentest.available(log) then return false end
  screentest.held(function()
    local kbd = pckeyboard.new(function() end)
    local report = ffi.new("uint8_t[8]")
    local function press(code, mods)
      report[0], report[1] = mods or 0, code
      kbd(report, 8)
      report[0], report[1] = 0, 0
      kbd(report, 8)
    end
    local function typ(s) screentest.typed(press, s) end
    local function settle()
      for _ = 1, 3 do sched.run() end
      T.md_test_screen_run(200, 0)
    end
    local function shows(text)          -- (anywhere in the console shown)
      local pane = (panels.get("console_view") or panels.get("con")).log_pane
      for r = 0, pane.h - 1 do
        if (pane:read(0, r, pane.w)):find(text, 1, true) then return true end
      end
      return false
    end
    local function input()
      return ((panels.get("console_view") or panels.get("con")).input_pane:read(0, 0, 50)):gsub("%s+$", "")
    end

    panels.show { cols = { { name = "con", widgets = { panels.console() } }, { name = "rest" } } }
    press(K.F12)
    typ("'dash' .. 'board'"); press(K.Enter); settle()
    check("the dashboard's console", shows("dashboard"), true)
    typ("half")
    press(K.F11)
    settle()
    check("F11: the whole screen's", sc.viewing() and panels.get("con") == nil, true)
    local p = panels.get("console_view")
    local x, y, w, hh = screen.area()
    check("within the margins", ("%d %d %d %d"):format(p.x, p.y, p.w, p.h), ("%d %d %d %d"):format(x, y, w, hh))
    check("the title says how to go back", (screen.background:read(x, y, w)):find("F11", 1, true) ~= nil, true)
    check("the banner", shows("Ready."), true)
    check("a line of its own", (input()), ">")
    check("nothing of the other's", shows("dashboard"), false)
    print("t_from_elsewhere")
    require("util").logger("t_mod")("t_logged")
    settle()
    check("no log lines", shows("t_from_elsewhere") or shows("t_logged"), false)
    typ("print('t_a' .. 'b')"); press(K.Enter); settle()
    check("its print", shows("t_ab"), true)
    typ("sched.after(0, function() print('t_l' .. 'ater') end)"); press(K.Enter); settle()
    check("a print of its task", shows("t_later"), true)
    check("the task itself in a line", shows("table: 0x") and not shows("metatable"), true)
    print("t_again")
    settle()
    check("and still no other's", shows("t_again"), false)
    typ("error('t_b' .. 'oom')"); press(K.Enter); settle()
    print("t_after")
    settle()
    check("an error, and no log after it", shows("t_boom") and not shows("t_after"), true)
    typ(":log"); press(K.Enter); settle()
    check("a command's lines", shows("log: "), true)
    typ("send_midi(note_on=64)"); press(K.Enter); settle()
    check("the braces told of", shows("go in braces"), true)
    typ("synth.note_of"); press(K.Tab)
    check("Tab: completed", (input()), "> synth.note_off(")
    press(K.Tab); settle()
    check("Tab again: the parameters", shows("synth.note_off(tg, note)"), true)
    press(K.Escape)
    typ("synth.note_"); press(K.Tab); settle()
    check("Tab: the names it may be", shows("note_filter") and shows("note_limits"), true)
    press(K.Escape); press(K.Escape); press(K.F12)
    check("Esc and F12 do not leave it without keys", sc.viewing() and sc.focused(), true)
    panels.set_theme("neon")
    settle()
    check("a relayout: its text and the keys", sc.focused() and shows("t_later"), true)
    panels.set_theme(nil)

    press(K.F11)
    settle()
    check("F11: the dashboard", panels.get("con") ~= nil and not sc.viewing(), true)
    check("its console has the keys again", sc.focused(), true)
    check("... and its half line", (input()), "> half")
    check("nothing of the whole screen's", shows("t_ab"), false)
    press(K.Escape); press(K.Escape)
    press(K.F11)
    settle()
    check("F11 again: its text is there", shows("t_ab") and shows("Ready."), true)
    press(K.F11)
    check("back: the keys unfocused, as they were", sc.focused() or pckeyboard.focus ~= nil, false)
    view.open()
    screen.layout({})
    check("another layout: the keys let go", sc.focused() or sc.viewing() or pckeyboard.focus ~= nil, false)
    check("closing it then does nothing", pcall(view.close), true)
  end, 0)
  local config = require "config"
  if config.current then guard.configure(config.current) end
  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
