-- Test of stick.lua, a USB drive with sounds on it: run with the console command "test stick". The drive is a folder of the card.
--
--   its banks are after the card's, load, and are gone with it; its controller files are used, the card's first
--   a script on it runs only once that is allowed, and that is forgotten when it is taken out
--   Install copies over nothing that is there, and the same again copies nothing; a performance whose number another has
--     gets one of its own, and a kit that is the user's keeps its keys
--
-- Leaves nothing behind.

local controllers = require "controllers"
local datafile = require "datafile"
local hooks = require "hooks"
local lfs = require "lfs"
local menu = require "menu"
local perf = require "perffile"
local performance = require "performance"
local pump = require "tests.pump"
local sched = require "sched"
local scripts = require "scripts"
local stick = require "stick"
local synth = require "synth"

local M = {}

local Root, Out = "SD:/stick-test", "SD:/stick-test-out"

local function gone(path)
  local mode = lfs.attributes(path, "mode")
  if mode == "directory" then
    local names = {}
    lfs.each(path, function(name) names[#names + 1] = name end)
    for _, name in ipairs(names) do gone(path .. "/" .. name) end
    lfs.rmdir(path)
  elseif mode then
    os.remove(path)
  end
end

function M.run(log)
  local check = require("tests.check").new(log)
  local function settle()
    pump.wait(30, function() sched.run() performance.tick() end)
    pump.settle(sched.run)
  end
  local function put(path, text)
    lfs.mkdirs(path:match("^(.*)/"))
    assert(datafile.write(path, text))
  end

  local before, where = performance.capture(), performance.where()
  local bank, roots = performance.bank(), stick.roots
  local made = { Root, Out }                 -- what is on the card for this test
  local there = true
  stick.roots = function() return there and { { root = Root, title = "GIG" } } or {} end
  local function plugged(on)
    if not on then assert(os.rename(Root, Out)) end     -- (its files are gone too)
    there = on
    stick.changed(Root)
    hooks.run("storage.changed", Root, on or nil)
    settle()
  end

  local ok, err = pcall(function()
    gone(Root)
    gone(Out)
    put(Root .. "/performance/007_ZZ Gig/000001_One.lua", 'return { name = "One", tg = { { channel = 1, volume = 33 } }, load_scripts = "zzstick" }')
    put(Root .. "/performance/007_ZZ Gig/000002_Two.lua", 'return { name = "Two", tg = { { channel = 1, volume = 44 } } }')
    put(Root .. "/controllers/zzstick.lua", 'return { usb = "7777:0001", controls = { knob1 = { cc = 20 } } }')
    put(Root .. "/lua/library/zzstick.lua", 'return {}')
    put(Root .. "/performance/007_ZZ Gig/000003_Three.json", '{ "name": "Three" }')
    put(Root .. "/samples/zzstick/Clap.WAV", ("RIFF"):rep(20000))
    put(Root .. "/soundfonts/zzstick.sfz", "<region> sample=x.wav")
    put(Root .. "/samples/zzstick/read me.txt", "by me")

    plugged(true)
    local n = perf.Banks + 1
    check("its bank, after the card's", performance.bank_name(n), "ZZ Gig")
    check("its controller file", controllers.of_usb(1, 20, "7777:0001") ~= nil, true)
    performance.select(1, nil, nil, n)
    settle()
    check("a performance of it", performance.name() .. " " .. synth.get(1, "volume"), "One 33")
    -- what its voices name: on the drive that the performance came from, then on the card
    local clap = "samples/zzstick/Clap.WAV"
    check("its samples", stick.where("SD:/" .. clap), Root .. "/" .. clap)
    check("a folder of them", stick.where("SD:/samples/zzstick/"), Root .. "/samples/zzstick/")
    check("one that is nowhere", stick.where("SD:/samples/zznone.wav"), "SD:/samples/zznone.wav")
    check("its script has not run", scripts.is_loaded("zzstick"), false)
    check("why", (select(2, stick.script("zzstick")) or ""):find("may not run", 1, true) ~= nil, true)
    stick.allow(Root, true)
    performance.set_load_scripts(performance.load_scripts)
    check("allowed: it runs", scripts.is_loaded("zzstick"), true)

    -- Install
    local said
    local function install()
      said = nil
      assert(stick.install(Root, function(done, why) said = tostring(done) .. " " .. tostring(why) end))
      for _ = 1, 20000 do                      -- (a job for each file)
        if said then break end
        pump.wait(1, function() sched.run() performance.tick() end)
      end
      settle()
      return said
    end
    check("installed", install(), "true 7 new, 0 kept, 1 left out")
    local dir
    lfs.each(perf.Dir, function(name) if name:find("ZZ Gig", 1, true) then dir = perf.Dir .. "/" .. name end end)
    made[#made + 1] = dir
    made[#made + 1] = "SD:/controllers/zzstick.lua"
    made[#made + 1] = "SD:/lua/library/zzstick.lua"
    made[#made + 1] = "SD:/samples/zzstick"
    made[#made + 1] = "SD:/soundfonts/zzstick.sfz"
    check("its samples on the card", datafile.read("SD:/" .. clap) == ("RIFF"):rep(20000), true)
    check("a performance as JSON", dir and lfs.attributes(dir .. "/000003_Three.json", "mode"), "file")
    check("no other file", lfs.attributes("SD:/samples/zzstick/read me.txt", "mode"), nil)
    check("the drive's own are played still", stick.where("SD:/" .. clap), Root .. "/" .. clap)
    check("its bank on the card", dir and lfs.attributes(dir .. "/000002_Two.lua", "mode"), "file")
    assert(datafile.write(dir .. "/000002_Two.lua", "return { mine = true }"))
    check("again", install(), "true 0 new, 7 kept, 1 left out")
    check("nothing written over", datafile.read(dir .. "/000002_Two.lua"), "return { mine = true }")
    -- another drive, whose bank has the same name, and whose kit has: nothing of the user's is hidden or moved
    put(Root .. "/performance/007_ZZ Gig/000002_Theirs.lua", 'return { name = "Theirs", tg = { { channel = 1, volume = 52 } } }')
    os.remove(Root .. "/performance/007_ZZ Gig/000002_Two.lua")
    put(Root .. "/samples/zzstick/Bell.wav", "RIFF")
    put("SD:/samples/zzstick/Mine.wav", "RIFF")
    put(Root .. "/samples/zzstick/more/Tom.wav", "RIFF")
    check("a number that is another's, a kit of one's own", install(), "true 2 new, 5 kept, 1 left out, 1 renumbered, 1 own kits kept")
    check("another kit in that one's folder", lfs.attributes("SD:/samples/zzstick/more/Tom.wav", "mode"), "file")
    check("the next free number", lfs.attributes(dir .. "/000004_Theirs.lua", "mode"), "file")
    check("beside the user's", lfs.attributes(dir .. "/000002_Theirs.lua", "mode"), nil)
    check("the kit is as it was", lfs.attributes("SD:/samples/zzstick/Bell.wav", "mode"), nil)
    check("and again", install(), "true 0 new, 7 kept, 1 left out, 1 own kits kept")
    -- while it runs, what is asked for has its turn
    put(Root .. "/performance/007_ZZ Gig/000005_Five.lua", 'return { name = "Five", tg = { { channel = 1, volume = 55 } } }')
    local over, when = false, nil
    assert(stick.install(Root, function() over = true end))
    check("one at a time", (stick.install(Root)), nil)
    performance.select(1, function() when = over end, nil, n)
    for _ = 1, 20000 do
      if over and when ~= nil then break end
      pump.wait(1, function() sched.run() performance.tick() end)
    end
    settle()
    check("a performance asked for meanwhile does not wait for its end", when, false)
    check("its samples are the drive's", stick.where("SD:/" .. clap), Root .. "/" .. clap)

    -- the menu
    check("its menu", menu.go("/Performance/USB Drive/Install") and menu.go("/Performance/USB Drive/Scripts"), true)
    menu.event("home")

    -- taken out while one of its performances plays: that plays on
    plugged(false)
    check("the display says so", table.concat({ require("display").message_text() }, " ", 1, 3), "USB Drive GIG Taken out")
    check("gone: its bank", performance.bank_valid(n), false)
    check("a bank of the card is listed", performance.bank() <= perf.Banks, true)
    check("what plays, plays on", synth.get(1, "volume"), 33)
    check("its samples too", stick.where("SD:/" .. clap), Root .. "/" .. clap)
    stick.came_from("SD:/performance/001_Main/000001_x.lua")
    check("and then the card's", stick.where("SD:/" .. clap), "SD:/" .. clap)
    local saved
    performance.save_as(false, function(done) saved = done end)
    settle()
    check("no save to a drive that is gone", saved, nil)
    check("its scripts are asked for again", stick.allowed(Root), false)
  end)
  if not ok then check("no error", err, nil) end
  stick.roots = roots
  for _, path in ipairs(made) do gone(path) end
  stick.changed(Root)
  scripts.unload("zzstick")
  hooks.run("storage.changed", Root, nil)
  settle()
  performance.apply_table(before, where)
  settle()
  if performance.bank() ~= bank then performance.bank_select(bank) settle() end
  menu.event("home")
  return check.done()
end

return M
