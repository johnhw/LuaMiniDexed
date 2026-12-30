-- Test of what scripts build their own UI from: menu.current, menu.path,
-- menu.go and the goto action (lua/menu.lua, lua/actions.lua); the
-- display.draw hook and rows past two (lua/display.lua); the keys hook and
-- pckeyboard.Enabled (lua/midi.lua's midi.keys); and the argument checks of
-- lua/i2c.lua and lua/spi.lua. Run with the console command "test uiapi".
--
-- Each check logs a line only if it fails; the hash covers every check's
-- name and result. What the buses find depends on the hardware: it is
-- logged, not hashed. Leaves the menus at Home and the display as it was.

local ffi = require "ffi"
local events = require "events"
local hooks = require "hooks"
local actions = require "actions"
local menu = require "menu"
local display = require "display"
local config = require "config"
local midi = require "midi"
local pckeyboard = require "pckeyboard"
local i2c = require "i2c"
local spi = require "spi"
local synth = require "synth"
local voices = require "voices"
local native = require "native"

local M = {}

local ESC = "\27"

function M.run(log)
  local check = require("tests.check").new(log)

  -- Menus: where they are, and getting there
  local home = native.md_tg_count() == 1 and "/TG1" or "/"
  menu.event("home")
  check("path home", menu.path(), home)
  check("go cutoff", menu.go("/TG1/Cutoff"), true)
  check("path editing", menu.path(), "/TG1/Cutoff")
  local item, editing = menu.current()
  check("current editing", item and item.name, "Cutoff")
  check("current editing flag", editing, true)
  menu.event("back")
  check("path list", menu.path(), "/TG1")
  item, editing = menu.current()
  check("current highlighted", item and item.name, "Cutoff")
  check("current highlighted flag", editing, false)
  menu.event("up")
  check("current moved", (menu.current()).name, "Resonance")
  check("current submenu", (menu.current()).menu ~= nil, false)
  menu.go("/TG1/Note Limits")
  check("path submenu", menu.path(), "/TG1/Note Limits")
  menu.go("/TG1/Detune")
  local path = menu.path()
  menu.event("home")
  check("go path back", menu.go(path), true)
  check("go path back where", menu.path(), "/TG1/Detune")
  check("parse spaces", select(3, actions.parse(" goto : /TG1/Note Limits ")), "/TG1/Note Limits")
  check("goto action", actions.run("goto:/TG1/Note Limits/Low"), true)
  check("goto action where", menu.path(), "/TG1/Note Limits/Low")
  menu.event("home")
  check("go missing", select(2, menu.go("/TG1/No Such")), "no No Such in TG1")
  menu.event("home")

  -- The Back row that ends a list, and a click on a value: the way back by turning and clicking
  local function shown() return (select(3, menu.shown_text())) end
  menu.go("/TG1/Pitch Bend/Bend Range")
  menu.event("select")
  check("a click on a value goes back", menu.path(), "/TG1/Pitch Bend")
  check("... to its item", (menu.current()).name, "Bend Range")
  menu.event("down")
  check("before the first is Back", shown() .. " " .. (menu.current()).name, "Back Back")
  check("Back is no item", menu.list().on_back, true)
  menu.event("up")
  check("after Back is the first", (menu.current()).name, "Bend Range")
  menu.event("down")
  menu.event("down")
  local last = (menu.current()).name
  check("before Back is the last", last ~= "Back" and last ~= "Bend Range", true)
  menu.event("up")
  menu.event("select")
  check("a click on Back goes back", menu.path(), "/TG1")
  check("... to the menu it was", (menu.current()).name, "Pitch Bend")
  if native.md_tg_count() > 1 then
    menu.event("home")
    local seen = false
    for _ = 1, #menu.list().items + 1 do
      menu.event("up")
      seen = seen or menu.list().on_back
    end
    check("the top list has no Back", seen, false)
  end
  menu.event("home")

  -- A message showing does not use up the first event of a relative path
  menu.go("/TG1")
  menu.message("A", "message", "here")
  check("go under a message", menu.go("Voice") and menu.path(), "/TG1/Voice")
  -- A message is over the menus: they go on underneath, and show then
  menu.go("/TG1/Cutoff")
  local cutoff = synth.get(1, "cutoff")
  menu.message("A", "message", "here")
  synth.set(1, "cutoff", 33)
  menu.tick()
  check("a message stays over a redraw", (select(2, menu.shown_text())), "message")
  menu.event("up")
  check("a key ends it, and does no more", synth.get(1, "cutoff") .. " "
        .. select(3, menu.shown_text()), "33 33")
  menu.message("A", "message", "here", 1)
  local t = native.md_clock_us()
  while native.md_clock_us() - t < 2000 do end
  menu.tick()
  check("its time ends it", menu.message_text(), nil)
  synth.set(1, "cutoff", cutoff)
  menu.message("A", "message", "here")
  menu.event("tg_up")
  check("a TG key acts too", menu.message_text() == nil and menu.path(),
        native.md_tg_count() > 1 and "/TG2" or "/TG1/Cutoff")
  menu.go("/TG1/Voice")
  -- a voice with a blank name shows as any other
  local name = synth.voice_name(1)
  menu.event("back")
  synth.set_voice_name(1, "")
  menu.go("Voice")
  check("a voice named blank: shown", (menu.shown_text()):match("TG1$"), "TG1")
  synth.set_voice_name(1, name)
  -- synth.VolumeStep, changed by a user, is every volume's
  local step = synth.VolumeStep
  synth.VolumeStep = 1
  menu.go("/TG1/Volume")
  local volume = synth.get(1, "volume")
  synth.set(1, "volume", 60)
  menu.event("up")
  check("volume: synth.VolumeStep", synth.get(1, "volume"), 61)
  synth.set(1, "volume", volume)
  synth.VolumeStep = step
  -- an edit from outside (SysEx) of another TG's parameter than the one shown
  if native.md_tg_count() > 1 then
    local quiet = menu.EditQuiet
    menu.EditQuiet = 0
    menu.go("/TG1/Edit Voice/Algorithm")
    menu.configure { display = { show_midi_edits = true, show_cc_edits = false } }
    local offset = voices.VoiceField.algorithm[2]
    hooks.run("voice.edited", 1, offset, 4)
    check("an edit of the parameter shown: no message", (menu.shown_text()), "TG1")
    hooks.run("voice.edited", 2, offset, 4)
    check("an edit of another TG's: shown", (menu.shown_text()), "TG2")
    menu.event("back")
    menu.configure(config.current)
    menu.EditQuiet = quiet
  end
  menu.event("home")

  -- The display: rows past two, and the display.draw hook
  local sent = {}
  local raw, coalesce, diff = display.raw, display.Coalesce, display.Diff
  display.raw = function(bytes) sent[#sent + 1] = bytes end
  display.Coalesce, display.Diff = false, false    -- whole writes
  display.set_size(16, 2)
  local function write()
    sent = {}
    display.write("TG1", "Cutoff", "50", true, true)
    return table.concat(sent)
  end
  check("two rows as before", write(), display.format(16, "TG1", "Cutoff", "50", true, true))
  check("format_rows", display.format_rows(16, display.lines(16, "TG1", "Cutoff", "50", true, true)),
        display.format(16, "TG1", "Cutoff", "50", true, true))
  display.set_size(16, 4)
  local blank = (" "):rep(16)
  local full = write()
  check("four rows blank", full:find(ESC .. "[3;1H" .. blank .. ESC .. "[4;1H" .. blank, 1, true) ~= nil, true)
  local voices = 3
  local function draw(rows, width)
    check("draw columns", width, 16)
    check("draw rows", #rows, 4)
    rows[3] = ("Voices %d"):format(voices)
    rows[4] = ("x"):rep(40)
  end
  hooks.on("display.draw", draw)
  full = write()
  check("hook row 3", full:find(ESC .. "[3;1HVoices 3       ", 1, true) ~= nil, true)
  check("hook row 4 cut", full:find(ESC .. "[4;1H" .. ("x"):rep(16) .. ESC, 1, true) ~= nil, true)
  check("hook line 2 last", full:sub(-#"<50            >"), "<50            >")
  voices = 4
  display.Diff = true
  sent = {}
  display.redraw()
  check("redraw sends the change", table.concat(sent), ESC .. "[3;8H4")
  hooks.off("display.draw", draw)
  display.Diff = false
  local function status(rows) rows[1] = "Status" end
  hooks.on("display.draw", status)
  check("hook row 1", write():find("Status          ", 1, true) ~= nil, true)
  hooks.off("display.draw", status)
  display.set_size(nil)
  display.raw, display.Coalesce, display.Diff = raw, coalesce, diff
  display.redraw()

  -- Key reports: the keys hook, then pckeyboard.lua
  local notes = {}
  local function note_on(channel, note) notes[#notes + 1] = channel .. ":" .. note end
  hooks.on("midi.note_on", note_on)
  local report = ffi.new("uint8_t[7]")
  local function keys(modifiers, code)
    report[0], report[1] = modifiers, code
    midi.keys(report, 7, "umidi1")
    events.drain()
  end
  local Z = 0x1D                        -- C2, note 48 (pckeyboard.Keys, Octave)
  keys(0, Z); keys(0, 0)
  check("keys play", table.concat(notes, " "), "1:48")
  local seen = nil
  local function used(r, n, device)
    seen = ("%02X %02X %d %s"):format(r[0], r[1], n, device)
    return true
  end
  hooks.on("keys", used)
  notes = {}
  keys(0x02, Z); keys(0, 0)
  check("keys hook sees", seen, "00 00 7 umidi1")       -- the last report: all released
  check("keys hook uses up", #notes, 0)
  hooks.off("keys", used)
  pckeyboard.Enabled = false
  keys(0, Z); keys(0, 0)
  check("keys disabled", #notes, 0)
  pckeyboard.Enabled = true
  keys(0, Z); keys(0, 0)
  check("keys enabled again", table.concat(notes, " "), "1:48")
  -- the keypad's * and /: the octave up and down; Q an octave above Z
  local Star, Slash, Q = 0x55, 0x54, 0x14
  notes = {}
  keys(0, Star); keys(0, 0)
  keys(0, Z); keys(0, 0)
  keys(0, Q); keys(0, 0)
  keys(0, Slash); keys(0, 0)
  keys(0, Z); keys(0, 0)
  check("octave keys", table.concat(notes, " "), "1:60 1:72 1:48")
  check("octave back", pckeyboard.octave, pckeyboard.Octave)
  for _ = 1, 20 do keys(0, Slash); keys(0, 0) end
  check("octave: held to its least", pckeyboard.octave, pckeyboard.OctaveMin)
  pckeyboard.octave = pckeyboard.Octave
  menu.event("back")                    -- (the octave's message goes)
  hooks.off("midi.note_on", note_on)

  -- The buses: argument checks (the same everywhere)
  check("i2c address", select(2, i2c.write(0x80, { 1 })), "bad parameter")
  check("i2c count", select(2, i2c.read(0x50, 0)), "bad parameter")
  check("i2c write_read count", select(2, i2c.write_read(0x50, { 0 }, 0)), "bad parameter")
  check("spi nothing", select(2, spi.transfer({})), "nothing to send")
  check("spi cs", select(2, spi.transfer({ 1 }, { cs = 5 })), "cs: 0, 1 or \"none\"")
  -- A transfer ends in time, whatever the bus does (QEMU has no I2C
  -- controller: there it times out, as on a stuck bus)
  local sched = require "sched"
  local t0 = sched.now()
  local ok, err = i2c.read(0x08, 1)
  local us = sched.now() - t0
  check("i2c read ends in time", us < 500000, true)
  log(("i2c read 0x08: %s (%d us)"):format(ok and "answered" or err, us))
  t0 = sched.now()
  local list, why = i2c.scan()
  us = sched.now() - t0
  check("i2c scan ends in time", us < 2000000, true)
  -- and what they find (logged only)
  local found = {}
  for i, a in ipairs(list) do found[i] = ("0x%02X"):format(a) end
  log(("i2c scan: %s%s (%d us)"):format(#found > 0 and table.concat(found, " ") or "nothing",
                 why and ", " .. why or "", us))
  ok, err = spi.transfer({ 0 })
  log("spi transfer: " .. (ok and "done" or err))

  -- An item taken out of a menu by what it edits (layout.remove): Volume, and nothing else
  local layout = require "menu.layout"
  local tg = require("util").copy(layout.Menus.tg)
  local items = #tg
  check("layout.remove", layout.remove(tg, "volume"), true)
  local volume = 0
  for _, x in ipairs(tg) do if type(x) == "table" and x[2] == "volume" then volume = volume + 1 end end
  check("layout.remove: that one", (items - #tg) .. " " .. volume, "1 0")

  local save = require("util").copy(layout.Menus.save)
  check("layout.remove: a screen and what it is for", layout.remove(save, "@save default"), true)
  local names = {}
  for i, x in ipairs(save) do names[i] = x[1] end
  check("layout.remove: that one", table.concat(names, " "), "Overwrite New Export JSON")

  -- An item that asks before it is set (ask): No first; only a Yes sets it; it is no step to undo
  do
    local v, asks = 1, true
    local build = function(menus)
      menus.main[#menus.main + 1] = menu.value_item { name = "Asks", min = 1, max = 3,
        get = function() return v end, set = function(n) v = n end,
        ask = function(n) return asks and ("Lose %d for %d?"):format(v, n) or nil end }
    end
    hooks.on("menu.build", build, { name = "uiapi" })
    menu.tick()
    menu.undo_clear()
    local function shown() local a, b, c = menu.shown_text() return ("%s|%s|%s"):format(a, b, c) end
    check("ask: there", menu.go("/Asks") and shown(), "MiniDexed|Asks|1")
    menu.event("up")
    check("ask: asked, not set", shown() .. v, "|Lose 1 for 2?|No1")
    menu.event("select")
    check("ask: No", shown() .. v, "MiniDexed|Asks|11")
    menu.event("up") menu.event("up") menu.event("down") menu.event("select")
    check("ask: turned back to No", v, 1)
    menu.event("up") menu.event("up")
    check("ask: Yes shown", shown(), "|Lose 1 for 2?|Yes")
    menu.event("select")
    check("ask: Yes", shown() .. v, "MiniDexed|Asks|22")
    check("ask: nothing to undo", (menu.undo_count()), 0)
    menu.event("up") menu.event("back")
    check("ask: left", menu.go("/Asks") and shown(), "MiniDexed|Asks|2")
    check("ask: a view's value", menu.set_value(3) and shown() .. v, "|Lose 2 for 3?|No2")
    menu.event("select")
    asks = false
    menu.event("up")
    check("ask: nothing to ask", v, 3)
    hooks.off("menu.build", build)
    menu.event("home")
    menu.tick()
  end

  -- MIDI learn learns what is shown: a script's setting by its name, and nothing where the item shown has none
  -- (it learnt the one shown before)
  do
    local scripts = require "scripts"
    local learn = require "learn"
    check("a script with a menu", scripts.load("t_menu", [[
      local menu, cfg = require "menu", require("performance").script_settings("t_menu", { { "steps", "number", 2, min = 1, max = 4 } })
      require("hooks").on("menu.build", function(menus)
        menu.add(menus.main, menu.settings("T menu", cfg, { menu.value_item { name = "Other", get = function() return 1 end, set = function() end } }))
      end)
    ]]), true)
    menu.tick()
    menu.go("/TG1/Cutoff")
    check("learn: Cutoff", (learn.current() or {}).path, "tg1.cutoff")
    check("learn: the setting is there", menu.go("/T menu/Steps"), true)
    check("learn: a script's setting", (learn.current() or {}).path, "script.t_menu.steps")
    menu.go("/T menu/Other")
    check("learn: an item with none", learn.current(), nil)
    menu.go("/MIDI/Learn CC")
    check("learn: said", (select(3, menu.shown_text())), "Edit one first")
    menu.go("/TG1/Cutoff")
    menu.go("/MIDI/Learn Mode")
    check("learn: Learn Mode leaves it", (learn.current() or {}).path, "tg1.cutoff")
    scripts.unload("t_menu")
    menu.event("home")
    menu.tick()
  end

  -- A bank and a performance of it on one button: its third, not the old bank's
  do
    local performance = require "performance"
    local jobs = require "jobs"
    local loaded = nil
    local was = performance.where()
    local function settle() while jobs.busy() do jobs.tick() end end
    settle()
    local other
    for b = 1, performance.last_bank() do if b ~= performance.bank() and performance.bank_valid(b) then other = other or b end end
    performance.select(nil, nil, nil, other)
    settle()
    local ids = {}
    for id = 1, performance.last() do if performance.valid(id) then ids[#ids + 1] = id end end
    performance.select(nil, nil, nil, was.bank)
    settle()
    loaded = actions.run({ "perf_bank:" .. other, "perf:" .. ids[#ids] })
    settle()
    local now = performance.where()
    check("perf_bank and perf", ("%s %d:%d"):format(tostring(loaded), now.bank, now.id), ("true %d:%d"):format(other, ids[#ids]))
    performance.select(was.id, nil, nil, was.bank)
    settle()
  end

  return check.done()
end

return M
