-- menus-test.lua REPO OUT [TGS]: the menus and what works them, each part something that once went wrong. With 1 for
-- TGS, a Pi with one TG: the paths alone.

local ffi = require "ffi"
local repo, out, tgs = arg[1], arg[2], tonumber(arg[3] or 8)
local here = arg[0]:match("^(.*)/[^/]*$")
local card = out .. "/card" .. tgs
local world = dofile(here .. "/world.lua")(repo, out, card, { cores = { "dexed", "pad", "sampler", "sid", "square" }, tgs = tgs })

local failed = 0
local function check(what, got, want)
  if got == want then return end
  failed = failed + 1
  print(("FAILED: %s: %s, want %s"):format(what, tostring(got), tostring(want)))
end

local clicks = 0
world.cfg.midi.cc[20] = { click = "test_click" }
world.cfg.controls.midi_channel = 1
require("actions").register("test_click", function() clicks = clicks + 1 return true end, false)
world.start()

local fault = require "fault"
local hooks = require "hooks"
local keycodes = require "keycodes"
local menu = require "menu"
local menukeys = require "menukeys"
local midi = require "midi"
local performance = require "performance"
local pckeyboard = require "pckeyboard"
local screen = require "screen"
local synth = require "synth"
local view = require "menuview"

local function go(path)
  local ok, why = menu.go(path)
  check("go to " .. path, ok, true)
  return ok, why
end
local function counts() return ("%d/%d"):format(menu.undo_count()) end
local function line(n) return (select(n, menu.shown_text())) end

if tgs == 1 then
  go "/Effects/Reverb/Size"
  check("one TG: a path of the main menu's", menu.path(), "/Effects/Reverb/Size")
  menu.go(menu.path())
  check("one TG: come back to", menu.path(), "/Effects/Reverb/Size")
  go "/TG1/Cutoff"
  check("one TG: the TG's", menu.path(), "/TG1/Cutoff")
  go "/Cutoff"
  check("one TG: without its name", menu.path(), "/TG1/Cutoff")
  menu.event "home"
  check("one TG: Home", menu.path(), "/TG1")
  go "/Effects/Reverb/Size"
  menu.event "up"
  menu.event "home"
  menu.undo()
  check("one TG: undo shows its item", menu.path(), "/Effects/Reverb/Size")
  os.exit(failed == 0 and 0 or 1)
end

for id = 2, 4 do
  world.put(("SD:/performance/001_One/%06d_P%d.lua"):format(id, id),
            ("return { tg = { { channel = 1, volume = %d } } }"):format(id * 10))
end
performance.choose_bank(1)
performance.select(2)
world.settle()
view.set_views(1)

-- What the HDMI screen shows of the item n of the list
local function shown(name)
  local l = menu.list()
  for _, i in ipairs(l.shown) do
    if l.items[i].name == name then return (menu.value_at(i) or {}).text end
  end
end
local style, state = view.style {}, {}
local function on_screen(text)
  for _, row in ipairs(view.rows(44, 14, style, state)) do
    local line = {}
    for i = 1, #row.runs, 2 do line[#line + 1] = screen.cells(row.runs[i]) end
    if table.concat(line):find(text, 1, true) then return true end
  end
  return false
end
local function key(name, mods, pad) return menukeys.key(keycodes[name], mods or 0, pad) end

---------------------------------------------------------------------------
-- What is asked is on the screen, by name; and what acts at once takes an Enter

go "/Performance/Delete"
key "Enter"
check("Delete asks, by name", shown "Delete", "Delete P2? No")
check("Delete asks on the screen", on_screen "Delete P2? No", true)
key "Right"
check("Delete: Yes is seen", shown "Delete", "Delete P2? Yes")
key "Left"
key "Enter"
check("Delete: no more asked", shown "Delete", "001:002 P2")
key "Escape"
check("nothing deleted", performance.valid(2), true)

go "/Performance/Save"
synth.set(1, "volume", 99)
local saved = 0
local save_as = performance.save_as
performance.save_as = function(...) saved = saved + 1 return save_as(...) end
key "Right" key "Right" key "Right"     -- (opens it, Yes, and no further)
world.settle()
check("right does not save", saved, 0)
check("Overwrite asks, by name", shown "Overwrite", "Overwrite P2? Yes")
key "Enter"
world.settle()
check("Enter does", saved, 1)
menu.dismiss()
performance.save_as = save_as
menu.dismiss()

go "/TG1/Note Limits"
key("Enter", 0, true)
check("a pad's A on a note limit waits for a key", shown "Low", "Play a key")
check("and opens no field", view.field, nil)
hooks.run("midi.note_on", 1, 40, 100, 0)
check("the limit played", synth.get(1, "note_low"), 40)
menu.undo()
menu.go "/TG1/Note Limits"
key "Enter"
check("a keyboard's Enter: a field", view.field ~= nil, true)
key "Escape"
key("Enter", 0, true)
check("a pad's A on any number: no field", view.field, nil)
go "/TG1/Volume"
local volume = synth.get(1, "volume")
key("Home", 0, true)
check("a pad's Back on a value: Home, and the value as it was", synth.get(1, "volume") == volume and menu.shown_text(), "MiniDexed")
go "/TG1/Volume"
menukeys.key(menukeys.SearchKey, keycodes.Ctrl)
check("a list to choose from is open", view.picker ~= nil, true)
key("Home", 0, true)
check("a pad's Back there: Home", view.picker == nil and menu.shown_text(), "MiniDexed")

---------------------------------------------------------------------------
-- A script that turns the menus goes with the load that it asked for

menu.undo_clear()
world.wait(1000)
go "/Performance/Load"
hooks.as("turner", menu.event, "up")
hooks.release "turner"
world.settle()
check("loaded", performance.current(), 3)
check("undo is not held up", menu.undo(), true)
world.settle()
check("undone", performance.current(), 2)

---------------------------------------------------------------------------
-- A script's own screen, whose item has a function for a handler: a pass of the main loop goes by it

hooks.as("screen", hooks.on, "menu.build", function(menus)
  menu.add(menus.main, { name = "Mine", handler = function(event) require("display").write("Mine", "", tostring(event)) end })
end)
go "/Mine"
check("its screen ticks", pcall(world.wait, 3000), true)
go "/"
hooks.release "screen"

---------------------------------------------------------------------------
-- A script that adds items leaves the menus where they are

local function add(menus) table.insert(menus.main, 1, menu.command_item { name = "Added", run = function() end }) end
local function script_comes() hooks.on("menu.build", add, { owner = "adder", name = "adder" }) end
local function script_goes() hooks.release "adder" end
go "/Performance/Load"
script_comes()
check("the same screen", menu.path(), "/Performance/Load")
menu.event "up"
world.settle()
check("and the knob goes on", performance.current(), 3)
script_goes()
check("the same as it goes", menu.path(), "/Performance/Load")
go "/TG3/Edit Voice"
menu.event "down"
local at = menu.current().name
script_comes()
check("the same list", menu.path(), "/TG3/Edit Voice")
check("the same item", menu.current().name, at)
go "/Added"
script_goes()
check("its own item gone: Home", menu.path(), "/")
go "/Performance/Save/New"
menu.set_text("HALF TYPED", 4)
script_comes()
check("a name being typed goes on", menu.text() and menu.text().text:sub(1, 10), "HALF TYPED")
check("at its place", menu.text() and menu.text().position, 4)
script_goes()
menu.event "home"

---------------------------------------------------------------------------
-- Undo: the setting, not where a route has it

local modmatrix = require "modmatrix"
modmatrix.source("one", function() return 1 end)
modmatrix.route { source = "one", target = "tg1.note_shift", depth = 5 }
world.tick(20)
menu.undo_clear()
check("a route moves it, not the setting", synth.applied(1, "note_shift") .. " " .. synth.get(1, "note_shift"), "5 0")
local function setting() return synth.get(1, "note_shift") end
go "/TG1/Note Limits/Shift"
menu.set_value(3)
check("set", setting(), 3)
menu.undo()
check("undone to the setting", setting(), 0)
world.tick(20)
go "/TG1/Note Limits/Shift"
menukeys.nudge(1, true)
check("a step is from the setting", setting(), 1)
world.tick(20)
key "Enter"
for _, c in ipairs { { keycodes.Equal, keycodes.Shift }, { keycodes.digit "2", 0 }, { keycodes.Enter, 0 } } do
  menukeys.key(c[1], c[2])
end
check("+2 typed is from the setting", setting(), 3)
modmatrix.clear()
world.tick(5)
synth.set(1, "note_shift", 0)

---------------------------------------------------------------------------
-- Undo: everything that a step changed

world.wait(1000)
menu.undo_clear()
for tg = 1, 4 do
  synth.set(tg, "channel", tg)
  synth.set(tg, "voice", 3 * tg)
  synth.set(tg, "volume", 50 + tg)
end
synth.keep(2, { { path = { "future" }, raw = 5 } }, nil)
local function tg_text(tg) return ("%s %s %s"):format(synth.voice_name(tg), synth.get(tg, "channel"), synth.get(tg, "volume")) end
local was = { tg_text(1), tg_text(2), tg_text(3) }
go "/TG1/Unison/Voices"
for _, e in ipairs { "up", "up", "down" } do menu.event(e) end
check("unison: a step", counts(), "1/0")
menu.undo()
for tg = 1, 3 do check(("unison one too far, and undone: TG%d"):format(tg), tg_text(tg), was[tg]) end
check("unison undone: what its file had besides", synth.kept(2) and #synth.kept(2), 1)
menu.event "up"
world.wait(1000)
go "/Performance/Load"
menu.event "up"
world.settle()
menu.undo()
world.settle()
menu.undo()
world.settle()
check("unison, a load, both undone", tg_text(2), was[2])

synth.set(1, "note_filter.every", 3)
synth.set(1, "note_filter.offset", 2)
go "/TG1/Note Limits/Filter"
menu.event "down"
check("the filter's place is held to it", synth.get(1, "note_filter.offset"), 1)
menu.undo()
check("the filter undone", synth.get(1, "note_filter.every") .. " " .. synth.get(1, "note_filter.offset"), "3 2")
synth.set(1, "note_filter.every", 1)

-- press and turn to a TG that plays another synth: its own menu, and back again
synth.play_synth(2, "sid")
for _, from in ipairs { "/TG1/Volume", "/TG1/Edit Voice/Transpose", "/TG1/Phase" } do
  go(from)
  menu.event "press_up"
  check(from .. ": on to a SID", (menu.path():gsub("/Tone/TG1%-8", "")):sub(1, 4), "/TG2")
  while select(2, menu.current()) do menu.event "back" end
  while not menu.list().items.of_tg do menu.event "back" end
  local names = " "
  for _, it in ipairs(menu.list().items) do names = names .. it.name .. "," end
  check(from .. ": the SID's own menu", names:find("Phase", 1, true), nil)
end
synth.play_synth(2, "dexed")

synth.play_synth(1, "sid")
synth.play_synth(3, "sid")
synth.set(3, "sid.chip", "8580")
synth.voice_set(3, "filter.cutoff", 777)
synth.set_voice_name(3, "Mine")
world.wait(1000)
menu.undo_clear()
go "/TG3/Synth"
menu.set_value(1)
check("another synth", synth.synth(3), "pad")
world.wait(1000)
go "/All TGs/Voice"
menu.event "up"
check("every TG as TG1", synth.synth(3), "sid")
menu.undo()
menu.undo()
check("the synth, and its voice, back", ("%s %s %s"):format(synth.synth(3), synth.voice_name(3):match "%S+",
      synth.voice_get(3, "filter.cutoff")), "sid Mine 777")
go "/TG3/Synth"
menu.set_value(1)
world.wait(1000)
go "/Performance/Load"
menu.event "up"
world.settle()
for _ = 1, 2 do
  menu.undo()
  world.settle()
end
check("after a load too, with the synth's own setting", ("%s %s %s"):format(synth.synth(3),
      synth.voice_name(3):match "%S+", synth.get(3, "sid.chip")), "sid Mine 8580")

-- a step that changes nothing is none, and leaves what can be redone
for tg = 1, tgs do synth.set(tg, "volume", 127) end
menu.undo_clear()
go "/TG2/Cutoff"
menu.set_value(20)
menu.undo()
check("one to redo", counts(), "0/1")
go "/All TGs/Volume"
menu.event "up"
check("nothing changed: no step", counts(), "0/1")
world.wait(1000)
go "/TG2/Voice"
synth.set(2, "voice", 1)
menu.choices().choose(1)
check("the voice it has: no step", counts(), "0/1")

-- no memory for a synth
for tg = 1, 3 do synth.play_synth(tg, "dexed") end
synth.set(2, "voice", 7)
synth.play_synth(1, "pad")
world.no_core[2] = true
local name, problems = synth.voice_name(2), #fault.problems
go "/TG2/Synth"
menu.event "up"
check("refused, and said", line(2), "Not possible")
check("in the Problems", #fault.problems > problems, true)
menu.dismiss()
go "/TG1/Unison/Voices"
menu.set_value(3)
check("unison leaves that TG alone", synth.voice_name(2), name)
check("and says how many it has", (menu.value() or {}).value, 1)
menu.dismiss()
go "/All TGs/Synth"
world.no_core[2] = nil
for tg = 1, 2 do synth.play_synth(tg, "dexed") end

-- a script loaded again: its variables are others
local function item(value)
  return hooks.as("mover", function()
    local v = value
    hooks.on("menu.build", function(menus)
      table.insert(menus.main, menu.value_item { name = "Move", min = 0, max = 9, get = function() return v end,
                                                 set = function(x) v = x end })
    end, { name = "mover" })
  end)
end
item(0)
go "/Move"
menu.undo_clear()
menu.event "up"
check("a script's value: a step", counts(), "1/0")
hooks.release "mover"
item(0)
check("its steps go with it", counts(), "0/0")
hooks.release "mover"

---------------------------------------------------------------------------
-- MIDI learn, once it has learnt

go "/TG1/Cutoff"
go "/MIDI/Learn CC"
menu.event "select"
check("it waits", line(2), "Move a control")
for v = 1, 9 do
  midi.input("ttyS1", "\176\21" .. string.char(v * 5))
  world.wait(30)
end
world.wait(3000)
menu.dismiss()
check("it has learnt, and waits no more", line(2), "Press:")

---------------------------------------------------------------------------
-- The library: a folder and a file of one name; and what was found stays

local function bank(first)
  local data, sum = {}, 0
  for v = 0, 31 do
    local voice = ("\50"):rep(118) .. ("%s %-6d"):format("NEW", first + v)
    voice = string.char((first + v) % 50) .. voice:sub(2)
    data[#data + 1] = voice
    for i = 1, 128 do sum = sum + voice:byte(i) end
  end
  return "\240\67\0\9\32\0" .. table.concat(data) .. string.char(bit.band(-sum, 127)) .. "\247"
end
os.execute(("mkdir -p '%s/sysex/library/Same' '%s/sysex/voice'"):format(card, card))
world.put("SD:/sysex/library/Same/inner.syx", bank(100))
world.put("SD:/sysex/library/Same.syx", bank(200))
go "/TG1/Library"
for _ = 1, 200 do world.wait(10) end
go "/TG1/Library/Same"
check("the folder", menu.path() .. " " .. menu.current().name, "/TG1/Library/Same inner")
go "/TG1/Library/Same (2)"
menu.event "up"
check("the file beside it", synth.voice_name(1):match "^%S+ %S+", "NEW 200")
menu.event "home"
menu.undo()
check("undone, and shown", menu.path(), "/TG1/Library/Same (2)")
go "/TG1/Library/Find/Text"
menu.set_text("new 10", 0)
menu.event "select"
menu.dismiss()
go "/TG1/Library/Find/Found"
menu.event "up"
local place = line(2)
menukeys.key(menukeys.SearchKey, keycodes.Ctrl)
for _ = 1, 2 do menukeys.key(keycodes.letter "V", 0) end
key "Escape"
menu.event "update"
check("Ctrl+F leaves what was found", line(2), place)

---------------------------------------------------------------------------
-- Controls

local function cc(value) midi.input("umidi1", "\176\20" .. string.char(value)) end
for _ = 1, 5 do
  cc(127)
  cc(0)
  world.tick(250)
end
check("a MIDI button pressed and let go in one pass clicks", clicks, 5)
cc(127)
world.tick(20)
cc(0)
world.tick(250)
check("and one held a while, once", clicks, 6)

local sounding = {}
world.native.md_midi_inject = function(_, m)
  local on = bit.band(m[0], 0xF0) == 0x90
  sounding[m[1]] = on or nil
end
local report = ffi.new("uint8_t[8]")
local function press(code)
  report[1] = code
  midi.keys(report, 7, "ukbd1")
end
view.set_views(0)
press(keycodes.letter "Q")
check("a key plays", next(sounding) ~= nil, true)
pckeyboard.Enabled = false
press(0)
check("the keyboard off: a key held still ends", next(sounding), nil)
press(keycodes.letter "Q")
check("and none begins", next(sounding), nil)
press(0)
pckeyboard.Enabled = true

-- a pad's button held asks at each repeat whether it still does so
view.set_views(1)
local gamepad = require "gamepad"
gamepad.start(world.cfg)
local pad = { buttons = 0, changes = 0 }
function world.native.md_pad_read(n, c)
  if n ~= 0 then return 0 end
  ffi.fill(c, ffi.sizeof(c))
  c.properties, c.buttons, c.changes = 1, pad.buttons, pad.changes
  return 1
end
local function hold(name)
  pad.buttons, pad.changes = name and gamepad.Buttons[name] or 0, pad.changes + 1
end
world.wait(20)
synth.set(1, "cutoff", 10)
go "/TG1/Cutoff"
menu.event "back"
hold "right"
for _ = 1, 100 do world.wait(10) end
check("a value held repeats", synth.get(1, "cutoff") > 12, true)
menu.go "/TG1"
while menu.current().name ~= "Edit Voice" do menu.event "up" end
local path = menu.path()
for _ = 1, 100 do world.wait(10) end
check("a menu come to under it is not opened", menu.path(), path)
hold(nil)
world.wait(20)
-- Y with down is the knob turned back while pressed, not the arrow key: an undo
go "/TG1/Cutoff"
local cutoff = synth.get(1, "cutoff")
menu.event "up"
menu.event "back"
path = menu.path()
hold "y"
world.wait(20)
pad.buttons, pad.changes = gamepad.Buttons.y + gamepad.Buttons.down, pad.changes + 1
world.wait(20)
hold(nil)
world.wait(20)
check("a pad's Y with down: undone, the list as it was", synth.get(1, "cutoff") == cutoff and menu.path(), path)

---------------------------------------------------------------------------
-- A TG's overdrive, filter and compressor (tone.lua), which the DX7 and the pad both have

do
  local perffile = require "perffile"
  local targets, util, datafile = require "targets", require "util", require "datafile"
  local function read(text)
    local perf, _, warnings = perffile.parse(assert(perffile.run(text, "x.lua")), 8)
    return perf, table.concat(warnings, "; ")
  end
  local function saved(perf) return perffile.run(perffile.serialize(perf, 8), "x.lua") end
  local function applied(root)
    local ok
    performance.apply_table(root, nil, function(yes) ok = yes end)
    world.settle()
    return ok
  end
  local function captured()
    return perffile.run(perffile.serialize((perffile.parse(performance.capture(), 8)), 8), "x.lua")
  end

  -- A pad of before it had them: all off, whatever the DX7 that was there left beside it, which is kept.
  -- (the overdrive is the host's setting, beside the others: it is its own)
  local old = 'return { tg = { { channel = 1, synth = "pad", core = { pad = { voice = 3 } } },'
    .. ' { channel = 2, synth = "pad", cutoff = 20, compressor = { ratio = 9 }, core = { pad = { voice = 4 } } } } }'
  local perf = read(old)
  for t = 1, 2 do
    local tg = perf.tg[t]
    check("an old pad: " .. t, ("%s %s %s"):format(tg.cutoff, tg.compressor.enabled, tg.compressor.ratio), "99 false 5")
  end
  local again = saved(perf)
  check("saved, it says nothing of them", again.tg[1].core.pad.compressor, nil)
  check("and what was the DX7's is there still", ("%s %s"):format(again.tg[2].cutoff, again.tg[2].compressor.ratio), "20 9")
  check("an old DX7 has its compressor on", read('return { tg = { { channel = 1 } } }').tg[1].compressor.enabled, true)

  -- There and back, the DX7's and the pad's side by side; as JSON too
  local own = '{ cutoff = 60, resonance = 30, filter = { mode = "ladder", drive = 40, poles = 2 }, compressor = { enabled = true, ratio = 3 } }'
  local both = "return { tg = { { channel = 1, core = { pad = " .. own .. ' }, synth = "pad", overdrive = 12 }, ' .. own:sub(1, -2) .. ", overdrive = 12, channel = 2 } } }"
  local first, said = read(both)
  check("nothing is said of them", said, "")
  for _, path in ipairs { "cutoff", "resonance", "filter.mode", "filter.drive", "filter.poles", "filter.output",
                          "compressor.enabled", "compressor.ratio", "compressor.attack" } do
    check("the same on either: " .. path, util.lookup(first.tg[1], path), util.lookup(first.tg[2], path))
  end
  local text = perffile.serialize(first, 8)
  check("written and read, the same", perffile.serialize((read(text)), 8), text)
  local t1, t2 = saved(first).tg[1], saved(first).tg[2]
  check("the pad's in its table", ("%s %s %s"):format(t1.cutoff, t1.core.pad.cutoff, t1.core.pad.filter.mode), "nil 60 ladder")
  check("the DX7's where lua-1.6 has them", ("%s %s %s"):format(t2.cutoff, t2.filter.mode, t2.core), "60 ladder nil")
  check("on, which is the DX7's default and not the pad's", ("%s %s"):format(t1.core.pad.compressor.enabled, t2.compressor.enabled), "true nil")
  local bad = 'return { tg = { { synth = "pad", core = { pad = { cutoff = 300, filter = { mode = "comb", slope = 2 }, compressor = 7 } } } } }'
  perf, said = read(bad)
  check("what is no value is said", select(2, said:gsub("tg%[1%]", "")), 4)
  local kept = saved(perf).tg[1]
  check("and kept, in the pad's table", kept.core and datafile.serialize(kept.core.pad), datafile.serialize { cutoff = 300, filter = { mode = "comb", slope = 2 }, compressor = 7 })

  -- Played, moved from one synth to the other, and saved
  check("a performance of both", applied(perffile.run(both, "x.lua")), true)
  check("the pad plays with them", ("%s %s %s"):format(synth.get(1, "cutoff"), synth.get(1, "filter.mode"), synth.get(1, "compressor.enabled")), "60 ladder true")
  check("captured, the same", datafile.serialize(captured().tg[1].core.pad.filter), datafile.serialize(t1.core.pad.filter))
  synth.play_synth(2, "pad")
  check("a DX7 made a pad keeps its filter, and its compressor is off until it is turned", ("%s %s %s"):format(synth.get(2, "cutoff"), synth.get(2, "filter.mode"), synth.get(2, "compressor.enabled")), "60 ladder false")
  synth.set(2, "cutoff", 33)
  synth.set(2, "compressor.enabled", false)
  synth.play_synth(2, "square")
  check("the square has none", synth.get(2, "cutoff"), nil)
  check("nor its menu", menu.go "/TG2/Filter" or false, false)
  synth.play_synth(2, "dexed")
  check("back, it is as the pad left it", ("%s %s %s"):format(synth.get(2, "cutoff"), synth.get(2, "overdrive"), synth.get(2, "compressor.enabled")), "33 12 false")
  synth.play_synth(2, "pad")
  synth.set(2, "cutoff", 44)
  local x = synth.sound(2)
  synth.set(2, "cutoff", 55)
  synth.set_sound(2, x)
  check("a sound put back has its own", synth.get(2, "cutoff"), 44)
  check("the next performance's pad has none of it", applied { tg = { {}, { synth = "pad" } } }, true)
  check("all off", ("%s %s %s"):format(synth.get(2, "cutoff"), synth.get(2, "overdrive"), synth.get(2, "compressor.enabled")), "99 0 false")

  -- The setting that forces every TG's compressor, whichever synth, and through a change of synth
  local curves, config = require "curves", require "config"
  local function heard() return curves.value(curves.TargetTGParam, 2, synth.params["compressor.enabled"].id, 1) end
  synth.set(2, "compressor.enabled", true)
  check("on", heard(), 1)
  config.set("sound.compressor", false)
  check("forced off: what is set is kept", synth.get(2, "compressor.enabled"), true)
  check("and it is off", heard(), 0)
  applied { tg = { {}, { synth = "square" } } }
  synth.play_synth(2, "pad")
  synth.set(2, "compressor.enabled", true)
  check("still", heard(), 0)
  config.set("sound.compressor", nil)
  check("no more", heard(), 1)

  -- The menus, a CC and an address are the same
  synth.play_synth(3, "sid")
  synth.play_synth(4, "sampler")
  for tg = 1, 4 do
    for _, item in ipairs { "Overdrive", "Cutoff", "Resonance", "Filter/Mode", "Filter/Drive", "Compressor/On", "Compressor/Ratio" } do
      go(("/TG%d/%s"):format(tg, item))
    end
    local t = targets.at(targets.find("tg" .. tg .. ".cutoff"), tg)
    t.set(tg, 70)
    check("set by its name", synth.get(tg, "cutoff"), 70)
  end
  -- (a filter of the voice's own is another thing, by another name)
  synth.play_synth(1, "pad")
  for tg, item in pairs { "Note Filter/Cutoff", nil, "Chip Filter/Cutoff", "Note Filter/Cutoff" } do
    go(("/TG%d/Edit Voice/%s"):format(tg, item))
    local before = synth.voice_get(tg, "filter.cutoff")
    synth.set(tg, "cutoff", 12)
    check("the voice's own filter is another", synth.voice_get(tg, "filter.cutoff"), before)
  end
  for tg = 1, 4 do synth.play_synth(tg, "dexed") end
  menu.event "home"
end

---------------------------------------------------------------------------
-- The HDMI screen says which one, as the LCD does: a CC learnt (Enter forgets it; the one learnt above), a problem

fault.warn("controls.encoders[1]", "pin 18")
go "/MIDI/Learnt CCs"
check("a CC learnt", shown "Learnt CCs", "CC21 ch1 TG1 Cutoff")
check("and no value of a list's", menu.value(), nil)
menu.event "back"
check("not while it is closed", shown "Learnt CCs", nil)
go "/Problems"
menu.event "up"
for _ = 1, 50 do menu.event "up" end
check("a problem", shown "Problems":match(", (.*)"), "controls.encoders[1]: pin 18")
menu.event "home"

---------------------------------------------------------------------------
-- Every list goes round at its ends; one with wrap = false stops

local function item() return (menu.current() or {}).name end
go "/TG1"
menu.event "down"
check("a TG's menu: down from the first is Back", item(), "Back")
menu.event "down"
check("then the last", item(), menu.list().items[#menu.list().items].name)
menu.event "up"
menu.event "up"
check("and up from the last, past Back, the first", item(), "Voice")
menu.menus.tg.wrap = false
menu.event "down"
check("wrap = false: it stops", item(), "Voice")
menu.menus.tg.wrap = nil
go "/TG1/Volume"
menu.set_value(127)
menu.event "up"
check("a value stops at its most", synth.get(1, "volume"), 127)

---------------------------------------------------------------------------
-- Press and turn in a list: undo and redo, said, and the list stays; on a value, as ever

menu.dismiss()
menu.undo_clear()
synth.set(1, "pan", 64)
world.wait(1000)
go "/TG1/Pan"
menu.event "up"
menu.event "back"
menu.event "press_down"
check("press and turn left in a list: undone", synth.get(1, "pan"), 64)
check("said, by its name", table.concat({ menu.message_text() }, "|", 1, 3), "Undone|TG1|Pan")
check("the list stays", menu.path() .. " " .. item(), "/TG1 Pan")
menu.event "press_up"
check("right: done again", synth.get(1, "pan"), 72)
check("said", (menu.message_text()), "Redone")
menu.event "press_up"
check("no more: said", select(3, menu.message_text()), "Nothing to redo")
menu.event "up"
check("and the next detent moves on", item() ~= "Pan", true)
menu.undo_clear()
go "/TG1/Pan"
menu.event "press_up"
check("on a value: the next TG's", menu.path(), "/TG2/Pan")
check("nothing undone there", counts(), "0/0")
go "/TG1/Pan"
menu.event "up"
menu.event "back"
go "/TG1"
menu.event "up"
for _ = 1, 40 do if menu.current().menu then break end menu.event "up" end
key("Up", keycodes.Shift)
check("a PC keyboard's Shift and arrow on a submenu undoes nothing", counts(), "1/0")
menu.undo_clear()

---------------------------------------------------------------------------
-- A bank chosen in the menus, and then the one before from elsewhere: the next step goes from that

os.execute(("mkdir -p '%s/performance/002_Two' '%s/performance/003_Three'"):format(card, card))
for _, folder in ipairs { "002_Two", "003_Three" } do
  world.put(("SD:/performance/%s/000002_B.lua"):format(folder), "return { tg = { { channel = 1 } } }")
end
local perffile = require "perffile"
performance.state.banks = perffile.list_banks()
performance.choose_bank(1)
performance.select(2)
world.settle()
go "/Performance/Load"
menu.event "press_up"
world.settle()
check("the menus' bank", performance.bank(), 2)
menu.event "home"
performance.choose_bank(1)
world.settle()
go "/Performance/Load"
menu.event "press_up"
world.settle()
check("another from elsewhere: a step from that one", performance.bank(), 2)
performance.choose_bank(1)
performance.select(2)
world.settle()

---------------------------------------------------------------------------
-- What writes over a file asks first, and No writes nothing (P6 overwrote a factory performance by a miscount). What was
-- changed in the menus before can be undone still

do
  local saved = {}
  local save_as = performance.save_as
  performance.save_as = function(default, done) saved[#saved + 1] = tostring(default) done(true) return true end
  local function shown() return table.concat({ menu.shown_text() }, "|") end
  menu.undo_clear()
  menu.go "/TG1/Cutoff"
  menu.event "down"
  local cutoff = synth.get(1, "cutoff")
  for _, c in ipairs { { "Overwrite", "Overwrite?", "false" }, { "Use at start", "Use at start?", "true" }, { "Save as default", "Use at start?", "true" } } do
    saved = {}
    go("/Performance/Save/" .. c[1])
    check(c[1] .. " asks", shown() .. #saved, "|" .. c[2] .. "|No0")
    menu.event "select"
    check(c[1] .. ": No", menu.path() .. #saved, "/Performance/Save0")
    go("/Performance/Save/" .. c[1])
    menu.event "up"
    menu.event "back"
    check(c[1] .. ": left", menu.path() .. #saved, "/Performance/Save0")
    go("/Performance/Save/" .. c[1])
    menu.event "up"
    menu.event "select"
    check(c[1] .. ": Yes", table.concat(saved, " "), c[3])
    check(c[1] .. ": said", (select(2, menu.message_text())):match("^Saved"), "Saved")
    menu.dismiss()
  end
  performance.save_as = save_as
  check("one step to undo still", (menu.undo_count()), 1)
  menu.undo()
  check("undone", synth.get(1, "cutoff"), cutoff + 1)
  menu.event "home"
end

---------------------------------------------------------------------------
-- A card that is read-only: what writes to it is refused in its list, before the walk; what lasts till the
-- power goes says so

do
  local lock = require "card"
  local locked, mode = lock.locked, lock.mode
  lock.locked, lock.mode = function() return true end, function() return "readonly" end
  for _, path in ipairs { "/Performance/Save", "/Performance/Delete", "/TG1/Edit Voice/Store", "/TG1/Edit Voice/Keep" } do
    local list = path:match "^(.*)/"
    check(path .. ": not to be gone to", (menu.go(path)), nil)
    check(path .. ": its list stays", menu.path(), list)
    check(path .. ": said as it is chosen", table.concat({ menu.message_text() }, "|", 1, 3), "|Read-only card|Not possible")
    menu.dismiss()
    check(path .. ": marked in its list", table.concat({ menu.shown_text() }, "|"), "|Read-only card|" .. path:match "[^/]*$")
  end
  for _, path in ipairs { "/Venue EQ", "/MIDI/Learn CC", "/MIDI/Learnt CCs", "/MIDI/Forget CCs" } do
    go(path)
    check(path .. ": said, as it is opened", table.concat({ menu.message_text() }, "|", 1, 3), "|Read-only card|Till power off")
  end
  menu.event "select"
  check("Forget CCs asks", line(2) .. "|" .. line(3), "Forget all?|No")
  menu.event "up"
  menu.event "select"
  check("Forget CCs is not Done", select(3, menu.message_text()), "Till power off")
  -- (iron: the card in RAM, where a save lasts as long)
  lock.locked, lock.mode = function() return false end, function() return "iron" end
  go "/Performance/Save"
  check("iron: Save opens, and says how long", select(3, menu.message_text()), "Till power off")
  lock.locked, lock.mode = locked, mode
  go "/Performance/Save"
  check("a card as ever: nothing said", menu.message_text(), nil)
  menu.event "home"
end

---------------------------------------------------------------------------
-- Randomize: an algorithm of the DX7's

synth.play_synth(1, "dexed")
local strange = 0
for _ = 1, 300 do
  synth.voice_random(1)
  if synth.voice_get(1, "algorithm") > 31 then strange = strange + 1 end
end
check("random algorithms that are none", strange, 0)

-- All TGs: what TG 1's synth has not is shown, and set, by the first TG that has it
for tg = 1, 3 do synth.play_synth(tg, "dexed") end
synth.play_synth(1, "sid")
go "/All TGs/Phase"
check("All TGs, by TG 2", ({ menu.shown_text() })[3] ~= "?", true)
local phase = synth.get(2, "phase")
menu.event "up"
menu.event "down"
menu.event "up"
check("and set there", synth.get(2, "phase") ~= phase or synth.get(3, "phase") ~= phase, true)

-- ... and what no TG's has is not there
for tg = 1, synth.tg_count() do synth.play_synth(tg, "sid") end
check("All TGs, of no synth that is there", menu.go "/All TGs/Phase" and true or false, false)
check("and the others", menu.go "/All TGs/Volume" ~= nil and menu.go "/All TGs/Pan" ~= nil, true)
for tg = 1, synth.tg_count() do synth.play_synth(tg, "dexed") end

-- A script's setting moved by a knob is named and written as in its menu
require("scripts").load("t_look", [[
  local performance, menu, hooks = require "performance", require "menu", require "hooks"
  local cfg = performance.script_settings("t_look", { { "level", "number", -18, min = -48, max = 0, unit = "dB" },
    { "to", "number", 0, min = 0, max = 17, label = "To Ch", least = "Same", most = "Nothing" }, { "key", "number", 60, min = 0, max = 127, scale = "note" } })
  hooks.on("menu.build", function(menus) menu.add(menus.main, menu.settings("Look", cfg)) end)]])
for _, x in ipairs { { "level", "Level", "-18 dB" }, { "to", "To Ch", "Same" }, { "key", "Key", "C3" } } do
  local r = menu.target_value("script.t_look." .. x[1])
  check("a script's " .. x[1] .. ", named", r and r.label, x[2])
  check("a script's " .. x[1] .. ", written", r and r.text, x[3])
  go("/Look/" .. x[2])
  check("a script's " .. x[1] .. ", in its menu", ({ menu.shown_text() })[3]:match("^%s*(.-)%s*$"), x[3])
end
require("scripts").unload("t_look")

-- A name longer than the display is wide: the part with the cursor
synth.play_synth(1, "pad")
go "/TG1/Edit Voice/Name"
for _ = 1, 17 do menu.event "press_up" end
menu.event "up"
local typed = ({ menu.shown_text() })[3]
check("the cursor is on the display", tonumber(typed:match "2;(%d+)H") <= require("display").columns(), true)

-- Muted, then soloed: it is heard
local mutesolo = require "mutesolo"
mutesolo.mute(2, true)
mutesolo.solo(2, true)
check("a muted TG soloed", mutesolo.silent(2), false)
mutesolo.clear()

if failed > 0 then
  for _, text in ipairs(world.said) do print("  said: " .. text) end
  os.exit(1)
end
print "ok: the menus"
