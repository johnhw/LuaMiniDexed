-- Test of what several players round one box need, and one who tunes, drones and draws numbers (P24 of
-- notes/design/personas.md): a tuning for each TG, kept with the performance; All Notes Off by device; the panel
-- locked; mute and volume said; random numbers new or the same again; a recording asked for at the start.
-- "test players": the log says what failed. Leaves all as it was.

local ffi = require "ffi"
local native = require "native"
local actions = require "actions"
local checkpoint = require "checkpoint"
local config = require "config"
local datafile = require "datafile"
local fault = require "fault"
local hooks = require "hooks"
local lfs = require "lfs"
local menu = require "menu"
local midi = require "midi"
local performance = require "performance"
local pump = require "tests.pump"
local rng = require "rng"
local scripts = require "scripts"
local synth = require "synth"
local tuning = require "tuning"
local ui = require "ui"

local M = {}

local Scale = "! harry7.scl\nseven\n 7\n!\n9/8\n5/4\n4/3\n3/2\n5/3\n7/4\n2/1\n"
local Keys = "0\n0\n127\n60\n69\n440.0\n0\n"
local Name = "players-test.scl"

local settle = pump.settle

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks.ok
  settle()
  local cp = checkpoint.take()

  -- A tuning for a TG, by the setting; the others as they were
  local a4 = function(tg) return math.floor(tuning.get(tg)[70] * 100 + 0.5) / 100 end          -- (the A sharp above)
  local equal = a4(2)
  lfs.mkdirs(tuning.Dir)
  datafile.write(tuning.Dir .. "/" .. Name, Scale)
  datafile.write(tuning.Dir .. "/players-test.kbm", Keys)
  check(synth.set(1, "tuning", Name) and a4(1) ~= equal and a4(2) == equal, "a TG's own scale", a4(1))
  local own = a4(1)
  check(performance.capture().tg[1].tuning == Name and performance.capture().tg[2].tuning == nil, "saved, where it is set")
  check(synth.set(1, "tuning", Name .. ", players-test.kbm") and tuning.custom(1) ~= nil, "with a mapping")
  check(synth.set(2, "tuning", "equal") and tuning.custom(2) == nil, "equal")
  synth.set(1, "tuning", Name)
  -- another performance has none of it, and this one has it back
  local with = performance.capture()
  performance.apply_table({ tg = {} })
  settle()
  check(a4(1) == equal, "another performance: as the settings", a4(1))
  performance.apply_table(with)
  settle()
  check(a4(1) == own, "back with its own", a4(1))
  -- a file that is not there: said, the settings' plays, and a save has the name still
  local before = fault.problem_count
  synth.set(1, "tuning", "players-none.scl")
  check(fault.problem_count == before + 1 and a4(1) == equal and synth.get(1, "tuning") == "players-none.scl", "a scale that is not there")
  local _, bad, which = menu.message_text()
  check(bad == "Bad scale" and which == "players-none", "and said on the display", bad)
  synth.set(1, "tuning", Name)
  -- a script's goes over it, and goes with the script
  scripts.load("players_t", 'local t = require "tuning" local hz = t.equal() hz[70] = 500 t.set(1, hz) t.set(2, hz)')
  check(a4(1) == 500 and a4(2) == 500, "a script's tuning")
  performance.apply_table(with)
  settle()
  check(a4(1) == 500, "it stays through a performance")
  scripts.unload("players_t")
  check(a4(1) == own and a4(2) == equal, "and goes with the script", a4(1))
  -- a checkpoint has what was given by hand, and nothing where nothing was
  local mine = tuning.equal()
  mine[70] = 480
  tuning.set(3, mine)
  local kept = checkpoint.take()
  tuning.clear(3)
  tuning.set(1, mine)
  checkpoint.restore(kept)
  settle()
  check(a4(3) == 480 and a4(1) == own and tuning.given(1) == nil, "a checkpoint has them", a4(3))
  tuning.clear("all")

  -- A new performance's name: none that is there
  do
    local voice_name = synth.voice_name
    local first = performance.name(1):sub(1, performance.NameSize)
    synth.voice_name = function() return first end
    check(performance.new_name() == first:sub(1, performance.NameSize - 2):match("^(.-)%s*$") .. " 2", "a new name, with a number",
          performance.new_name())
    synth.voice_name = function() return "Unheard  " end
    check(performance.new_name() == "Unheard", "a new name, not there yet", performance.new_name())
    synth.voice_name = voice_name
  end

  -- A script's setting, by the console's set
  do
    scripts.load("players_s", 'require("performance").script_settings("players_s", ' ..
      '{ { "piece", "number", 7, min = 0, max = 999999 }, { "way", "choice", "Up", choices = { "Up", "Down" } } })')
    local console = require "console"
    console.execute("set script.players_s.piece 142444")
    console.execute('set script.players_s.way "Down"')
    local cfg = require("scriptdata").find("players_s")
    check(cfg.piece == 142444 and cfg.way == "Down", "set script.NAME.KEY VALUE", cfg.piece)
    console.execute("set script.players_s.piece default")
    check(cfg.piece == 7, "set script.NAME.KEY default", cfg.piece)
    scripts.unload("players_s")
  end

  -- All Notes Off by device: two players on channel 1
  synth.set(1, "channel", 1) synth.set(2, "channel", 1) synth.set(3, "channel", 1)
  synth.set(1, "device", "left") synth.set(2, "device", "right") synth.set(3, "device", "")
  local function sounding(tg) return (synth.voice_count(tg)) end
  local function play()
    midi.input("left", 0x90, 60, 100)
    midi.input("right", 0x90, 64, 100)
  end
  -- (a key down, as the note may sound on: its release)
  local down, pedals = ffi.new("unsigned[1]"), ffi.new("unsigned[1]")
  local function held(tg) native.md_tg_voice_count(tg, down, pedals) return down[0] end
  local was = config.get("midi.notes_off_by_device")
  config.set("midi.notes_off_by_device", true)
  play()
  check(held(1) == 1 and held(2) == 1 and held(3) == 2, "both play", held(3))
  midi.input("right", 0xB0, 123, 0)
  check(held(1) == 1 and held(2) == 0 and held(3) == 0, "the right one's All Notes Off", ("%d %d %d"):format(held(1), held(2), held(3)))
  midi.control(1, 123, 0)
  check(held(1) == 0, "a script's: every TG's")
  -- (a drone: a script's note on a TG whose channel is off. A visitor's keyboard has nothing in it)
  synth.set(3, "channel", "off")
  synth.note_on(3, 48, 100)
  check(held(3) == 1, "a drone", held(3))
  midi.input("right", 0xB0, 123, 0)
  check(held(3) == 1, "a visitor's All Notes Off leaves the drone", held(3))
  synth.set(3, "channel", 1)
  synth.set(3, "channel", "off")
  synth.note_on(3, 48, 100)
  midi.control(1, 123, 0)
  check(held(3) == 0, "a script's ends it", held(3))
  synth.set(3, "channel", 1)
  play()
  midi.input("right", 0xB0, 120, 0)
  check(held(1) == 0 and held(2) == 0, "All Sound Off is everyone's")
  config.set("midi.notes_off_by_device", false)
  play()
  midi.input("right", 0xB0, 123, 0)
  check(held(1) == 0 and held(2) == 0, "without the setting, everyone's")
  config.set("midi.notes_off_by_device", was)
  -- (what plays again: for the TGs that heard it first, and let go with the script)
  synth.set(3, "device", "looper")
  scripts.load("players_a", 'require("midi").input("looper", 0x90, 62, 100, "left")')
  check(held(1) == 1 and held(2) == 0 and held(3) == 1, "played again, as from the left one", ("%d %d %d"):format(held(1), held(2), held(3)))
  scripts.unload("players_a")
  check(held(1) == 0 and held(3) == 0, "and let go with its script", held(1))
  midi.input("looper", 0x90, 62, 100)
  check(held(1) == 0 and held(3) == 1, "nothing left of it", held(1))
  midi.input("looper", 0x80, 62, 0)
  synth.set(3, "device", "")

  -- The inputs by the names people know; what is kept is the device's
  do
    local label, events = require("inputnames").label, require "events"
    local usb = {}
    for _, name in ipairs(events.devices()) do if name:find("^umidi") then usb[#usb + 1] = name end end
    local function say(...)
      for i, name in ipairs(usb) do native.test.md_test_device_product(name, (select(i, ...))) end
    end
    check(#usb >= 2, "two USB inputs", #usb)
    say("", "")
    check(label(usb[1]) == "umidi1" and label("ttyS1") == "MIDI DIN" and label("ukbd1") == "PC keyboard"
          and label("ukbd2") == "PC keyboard 2" and label("left") == "left", "inputs' names", label("ukbd2"))
    say("Keystation 49 ", "KeyLab  mkII \195\169 88-key controller, black")
    check(label(usb[1]) == "Keystation 49" and label(usb[2]) == "KeyLab mkII 88", "a USB keyboard's own name", label(usb[2]))
    say("Keystation 49 MK3", "Keystation 49 MK3")
    check(label(usb[1]) == "Keystation 1" and label(usb[2]) == "Keystation 2", "two alike", label(usb[2]))
    say("Keystation 49")
    synth.set(2, "device", usb[1])
    menu.go("/TG2/Device")
    local shown = table.concat({ menu.shown_text() }, "|")
    check(shown:find("Keystation 49", 1, true) ~= nil and synth.get(2, "device") == "umidi1", "in the menu, and umidi1 in the file", shown)
    menu.event("home")
    say("", "")
    synth.set(2, "device", "")
  end

  -- The volume and mute are said; turned up, it is heard
  local volume = synth.master_volume()
  synth.set_master_volume(60)
  actions.run("mute")
  local _, said = menu.message_text()
  check(synth.muted() and said == "Muted", "mute says so", said)
  actions.run("volume:4", -1)
  local _, muted, value = menu.message_text()
  check(synth.muted() and muted == "Muted" and value == "56", "turned down: muted still, and said", value)
  actions.run("volume:4", 1)
  _, muted, value = menu.message_text()
  check(not synth.muted() and muted == "" and value == "60", "turned up: heard", value)
  synth.set_master_volume(volume)

  -- The panel locked: with no button there is nothing to unlock it with
  local controls = config.current.controls
  local cfg = { controls = { encoders = {}, buttons = {}, double_click = 400, long_press = 400, midi_channel = controls.midi_channel,
                             midi_notes = false }, midi = { cc = {} } }
  ui.configure(cfg)
  check(ui.lock() == nil and not ui.locked(), "no button, no lock")
  cfg.controls.buttons = { { pin = 5, click = "volume_up", hold_time = 1 }, { pin = 6, press = "panic" } }
  ui.force(5, 1) ui.force(6, 1)
  ui.configure(cfg)
  local function wait(ms) pump.wait(ms, ui.tick) end
  local function press(pin, ms) ui.force(pin, 0) wait(ms) ui.force(pin, 1) wait(60) end
  synth.set_master_volume(60)
  wait(50)
  press(5, 60)
  local up = synth.master_volume()
  check(up > 60, "a button, before", up)
  actions.run("lock")
  check(ui.locked(), "locked")
  press(5, 60)
  check(synth.master_volume() == up and select(2, menu.message_text()) == "Locked", "a click does nothing, and says why")
  check(select(3, menu.message_text()) == "Hold a button 2s", "and what unlocks it", select(3, menu.message_text()))
  local depth = menu.path()
  ui.menu_event("home") ui.menu_event("select")
  check(menu.path() == depth, "nor the menus")
  play()
  press(6, 60)
  check(held(1) == 0, "panic works still")
  press(5, 1000)
  check(ui.locked(), "held for a second: locked still")
  press(5, ui.UnlockMs + 100)
  check(not ui.locked() and synth.master_volume() == up, "held for two: open, and no more than that", synth.master_volume())
  press(5, 60)
  check(synth.master_volume() > up, "a click again")
  actions.run("lock")
  cfg.controls.buttons = {}
  ui.configure(cfg)
  check(not ui.locked(), "its last button taken out: no longer locked")
  synth.set_master_volume(volume)
  ui.force(5) ui.force(6)
  ui.configure(config.current)

  -- Random numbers: the same from a seed, whoever else draws; and the start's
  local a, b = rng.new(668), rng.new(668)
  local same, within = true, true
  for i = 1, 200 do
    local x = a(3, 9)
    math.random()
    if x ~= b(3, 9) then same = false end
    if x < 3 or x > 9 or x % 1 ~= 0 then within = false end
    if i % 7 == 0 and a() ~= b() then same = false end
  end
  check(same and within, "a seed's numbers")
  check(rng.new(669)(1000000) ~= rng.new(668)(1000000), "another seed's")
  check(rng.seed and rng.seed >= 1 and rng.seed <= rng.MostSeed, "the start's seed", rng.seed)
  local now = rng.seed
  local function first(seed)
    rng.start({ lua = { random_seed = seed } })
    return math.random(1000000)
  end
  check(first(5) == first(5) and first(5) ~= first(6) and first(0) ~= first(0), "the setting's; or new")
  math.randomseed(now)
  rng.seed = now

  -- What the performance has of scripts, from the menus' list
  local list = scripts.library()
  check(type(list) == "table", "the library's scripts")

  os.remove(tuning.Dir .. "/" .. Name)
  os.remove(tuning.Dir .. "/players-test.kbm")
  hooks.run("menu.shown")
  menu.dismiss()
  checkpoint.restore(cp)
  check(settle() and sounding(1) >= 0, "as it was")
  return checks.done()
end

return M
