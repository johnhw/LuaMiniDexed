-- perfs.lua: performances loaded, saved, undone and taken from, over world.lua. Usage: luajit
-- perfs.lua REPO OUT [broken|few|two|small|kept|drive]: the most of it; a card whose performance.lua cannot
-- be read; a Pi that plays one TG; two synths in the kernel; and smaller things.

local repo, out, part = arg[1], arg[2], arg[3] or ""
local exit = os.exit                    -- (the Lua here has another)
local new_world = dofile(repo .. "/tests/host/perfs/world.lua")

local count, failed = 0, 0
local function check(name, got, ...)     -- (what is wanted: true if it is not said)
  count = count + 1
  local want = ...
  if select("#", ...) == 0 then want = true end
  if got ~= want then
    failed = failed + 1
    print(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
  end
end

local Bank = "SD:/performance/001_Main/"
local function tgs(volume, more) return ("return { tg = { { channel = 1, volume = %d } }%s }"):format(volume, more or "") end
local Broken = "return { tg = { oops "
local files = {
  ["SD:/performance.lua"] = part == "broken" and Broken or tgs(77),
  [Bank .. "000002_Two.lua"] = tgs(20),
  [Bank .. "000003_Three.lua"] = tgs(30),
  [Bank .. "000004_Four.lua"] = tgs(40),
  [Bank .. "000005_Broken.lua"] = Broken,
  [Bank .. "000006_Scripts.lua"] = tgs(60, ', load_scripts = "keeper", scripts = { keeper = { n = 6 } }'),
  [Bank .. "000007_Data.lua"] = tgs(70, ", scripts = { later = { n = 7 }, bad = { n = 8 }, opts = { rate = 3, old = 9 } }"),
  [Bank .. "000008_Six.lua"] = [[return { tg = { { channel = 1, volume = 11 }, { channel = 2 }, { channel = 3 }, { channel = 4 },
    { channel = 5, volume = 55 }, { channel = 6, volume = 66 } } }]],
  [Bank .. "000009_Other.lua"] = tgs(90, ', load_scripts = "other"'),
  ["SD:/performance/002_Live/000001_Opener.lua"] = Broken,
  ["SD:/performance/002_Live/000002_Second.lua"] = tgs(22),
  ["SD:/lua/library/keeper.lua"] = [[
    local hooks = require "hooks"
    local n
    hooks.on("performance.load", function(_, data) n = data.scripts and data.scripts.keeper and data.scripts.keeper.n end)
    hooks.on("performance.save", function(_, extra) if n then extra.keeper = { n = n } end end)]],
  ["SD:/lua/library/other.lua"] = "return {}",
}
if part == "two" then
  files[Bank .. "000011_Odd.lua"] = 'return { tg = { { synth = "sid", channel = 1, core = { sid = 5 } } } }'
  files[Bank .. "000010_Pad.lua"] = [[return { tg = { { channel = 1 },
    { channel = 2, synth = "pad", volume = 66, core = { pad = { voice_data = { name = "My Pad", cutoff = 55 } } } } } }]]
end
local world = new_world(repo, out, files, part == "two" and { "dexed", "pad", "sid" } or nil, part == "drive")
if part == "few" then world.tgs = 1 end

local S = require "synth"
local datafile = require "datafile"
local hooks = require "hooks"
local jobs = require "jobs"
local menu = require "menu"
local perf = require "performance"
local perffile = require "perffile"
local scripts = require "scripts"
local upload = require "upload"
local settle, read = world.settle, world.read

local function load(n) perf.select(n) settle() check("loaded " .. n, perf.current(), n) end
local function volume() return S.get(1, "volume") end
local function file(name) return assert(perffile.run(read(name), name)) end
local told
local function done(ok, why) told = ok and "done" or tostring(why) end
local function save() told = nil perf.save_as(false, done) settle() return told end
local function key(...) for _, e in ipairs { ... } do menu.event(e) end end
-- All of the performance, and where it is
local function whole()
  local w = perf.where()
  return ("%s%d:%d %s %s"):format(perf.text(), w.bank, w.id, w.name, tostring(w.path))
end

if part == "drive" then
  -- an Install from a drive goes on through a System Reset; and a pack's performance 1 is listed in the card's bank 1
  local stick, Drive = require "stick", "SD:/drive"
  stick.roots = function() return { { root = Drive, title = "GIG" } } end
  for n = 1, 4 do world.write(("%s/performance/001_Main/%06d_Gig%d.lua"):format(Drive, n, n), tgs(60 + n)) end
  stick.changed(Drive)
  local installed
  assert(stick.install(Drive, function(ok, why) installed = tostring(ok) .. " " .. tostring(why) end))
  for _ = 1, 400 do
    if installed then break end
    require("sched").reset()
    world.wait(1)
  end
  settle()
  check("an Install through resets", installed, "true 4 new, 0 kept, 4 renumbered")
  perf.bank_select(1)
  settle()
  local listed = {}
  for n = 1, 128 do
    local name = perf.valid(n) and perf.name(n)
    if name and name:find("^Gig") then listed[#listed + 1] = name end
  end
  check("a pack's performances are all listed", table.concat(listed, " "), "Gig1 Gig2 Gig3 Gig4")
  os.exit = exit
  print(("%d checks, %d failed (drive)"):format(count, failed))
  exit(failed == 0 and 0 or 1)
end

if part == "broken" then                -- the start-up performance, with a bracket missing
  told = nil
  check("broken: Save refuses", save():find("performance.lua did not load", 1, true) ~= nil)
  check("broken: the file as it was", read("SD:/performance.lua"), Broken)
  told = nil
  perf.save_new("Kept", done)
  settle()
  check("broken: saved as new", told, "done")
  world.write("SD:/performance.lua", tgs(78))
  perf.select(1)
  settle()
  check("broken: mended, it loads", volume(), 78)
  check("broken: and is saved to", save(), "done")
  world.write("SD:/performance.lua", Broken)
  check("broken: a reload that fails", perf.reload(done) and (settle() or volume()), 78)
  told = nil
  perf.save_as(true, done)
  settle()
  check("broken: as the default", told, "done")
  check("broken: put aside", read("SD:/performance.lua.bad"), Broken)
elseif part == "few" then               -- a Pi 1 or Zero plays one TG
  load(8)
  S.set(1, "volume", 12)
  check("few: saved", save(), "done")
  local tg = file(Bank .. "000008_Six.lua").tg
  check("few: its TG", tg[1].volume, 12)
  check("few: the TGs it does not play", #tg == 6 and tg[5].volume == 55 and tg[6].volume, 66)
elseif part == "two" then
  load(11)
  check("a synth's own table that is none: saved", save(), "done")
  -- No memory for a TG's synth: another plays, and a save has the file's sound
  world.no_memory = true
  load(10)
  check("no memory: the DX7", S.synth(2), "dexed")
  check("no memory: the rest is the file's", S.get(2, "volume"), 66)
  save()
  local tg = file(Bank .. "000010_Pad.lua").tg[2]
  local pad = tg.core and tg.core.pad and tg.core.pad.voice_data or {}
  check("no memory, saved: its synth", tg.synth, "pad")
  check("no memory, saved: its voice", tostring(pad.name) .. " " .. tostring(pad.cutoff), "My Pad 55")
  world.no_memory = false
  load(2)
  load(10)
  check("with memory again", S.synth(2) == "pad" and S.voice_name(2):match("^My Pad"), "My Pad")
  -- (the other way: the TG has the pad, and the DX7 is refused)
  perf.apply_table { tg = { { channel = 1, synth = "pad" } } }
  settle()
  world.no_memory = true
  perf.apply_table { tg = { { channel = 1, cutoff = 40, voice_data = { name = "FM", algorithm = 7 } } } }
  settle()
  check("the DX7 refused", S.synth(1), "pad")
  tg = perf.capture().tg[1]
  world.no_memory = false
  perf.apply_table { tg = { tg } }
  settle()
  check("the DX7 refused, saved: its voice", S.synth(1) == "dexed" and S.voice_name(1):match("^FM"), "FM")
  check("the DX7 refused, saved: its settings", S.get(1, "cutoff"), 40)

  -- A synth's own setting is not the performance's before
  perf.apply_table { tg = { {}, { channel = 2, synth = "sid", core = { sid = { chip = "8580" } } } } }
  settle()
  check("the chip", S.get(2, "sid.chip"), "8580")
  load(2)
  S.play_synth(2, "sid")
  check("the chip of another performance", S.get(2, "sid.chip"), "6581")
  check("nor its filter", S.get(2, "cutoff") .. " " .. S.get(2, "overdrive"), "99 0")
  perf.apply_table { tg = { {}, { channel = 2, cutoff = 3, overdrive = 40 } } }
  settle()
  check("the DX7's", S.get(2, "cutoff") .. " " .. S.get(2, "overdrive"), "3 40")
  perf.apply_table { tg = { {}, { channel = 2, synth = "sid" } } }
  settle()
  S.play_synth(2, "dexed")
  check("the DX7's of another performance", S.get(2, "cutoff") .. " " .. S.get(2, "overdrive"), "99 0")

  S.play_synth(2, "sid")
  local got, why = require("patch").get(2)
  check("the DX7's voice of a TG that is none", got == nil and type(why) == "string")
elseif part == "small" then
  local fx = require "fx"
  -- Effects: what the file has that is no value stays until a value is set; the editor's file has all
  perf.apply_table { tg = { { channel = 1 } }, effects = { reverb = "big", delay = { level = 0.4, woosh = 3 } } }
  settle()
  local saved = perf.capture().effects
  check("effects: kept", saved.reverb == "big" and saved.delay.woosh == 3 and saved.delay.level, 0.4)
  fx.set("reverb", "size", 0.2)
  check("effects: one set where the file had none", type(perf.capture().effects.reverb) == "table"
        and perf.capture().effects.reverb.size, 0.2)
  load(2)
  check("effects: as the settings have them, not saved", perf.capture().effects, nil)
  local sent = require("perfjson").read(perf.export_text(), "performance")
  check("effects: all of them for the editor", type(sent.effects.reverb.size) == "number"
        and type(sent.effects.compressor.enabled), "boolean")
  perf.apply_table(sent)
  settle()
  check("effects: back from the editor", perf.capture().effects, nil)

  -- What is gathered in steps is the settings, though the matrix runs on between them
  local modmatrix = require "modmatrix"
  perf.apply_table { tg = { { channel = 1 }, {}, {}, { channel = 4, note_shift = 3 } }, effects = { delay = { sync_left = "1/8" } },
    mod = { lfos = { { rate = 9, shape = "square" } }, routes = {
      { source = "lfo1", target = "tg4.note_shift", depth = 90 }, { source = "lfo1", target = "delay.sync_left", depth = 90 } } } }
  settle()
  local moved, later, wrong = {}, 0, nil
  for _ = 1, 40 do
    world.wait(7)
    local text = perf.export_text(nil, function()
      later = later + 7000
      modmatrix.run(tonumber(world.native.md_clock_us()) + later)
      moved[S.applied(4, "note_shift")] = true
    end)
    local t = require("perfjson").read(text, "performance")
    if t.tg[4].note_shift ~= 3 or t.effects.delay.sync_left ~= "1/8" then
      wrong = wrong or ("%s %s"):format(tostring(t.tg[4].note_shift), tostring(t.effects.delay.sync_left))
    end
  end
  check("a matrix that runs on: the settings", wrong or "all", "all")
  check("a matrix that runs on: it did", next(moved, next(moved)) ~= nil)
  perf.apply_table { tg = { { channel = 1 } } }
  settle()

  -- Files that come over FTP are listed; one by its short name; what a cut save left goes
  world.write(Bank .. "000020_Ftp.lua", tgs(20))
  world.write(Bank .. "000021~1.LUA", tgs(21))
  world.write(Bank .. "000022_Cut.lua.md-tmp", "half")
  world.write(Bank .. "000023_Same.lua", tgs(23))
  hooks.run("file.changed", Bank .. "000020_Ftp.lua", "write")
  world.wait(700)
  settle()
  check("over FTP: listed", perf.name(20), "Ftp")
  check("a short name: listed", perf.name(21), "Perf000021")
  load(21)
  check("a cut save's rest", world.exists(Bank .. "000022_Cut.lua.md-tmp"), false)

  -- A script's name in other case is the same script
  scripts.load("arp", "return {}")
  perf.apply_table { tg = { { channel = 1 } }, load_scripts = "Arp" }
  settle()
  check("a script in other case", table.concat(scripts.list(), " "), "arp")
  scripts.load("ARP", "return {}")
  check("a script in other case, sent", table.concat(scripts.list(), " "), "arp")
  scripts.unload("Arp")
  check("a script in other case, unloaded", #scripts.list(), 0)

  -- With select_to_load, a bank that has not the number that plays shows its first
  local config = require "config"
  load(6)
  config.set("performance.select_to_load", true)
  menu.go("/Performance/Load")
  key "press_up"
  settle()
  check("another bank: its first", table.concat({ menu.shown_text() }, "|"):match("%d+:%d+"), "002:001")
  config.set("performance.select_to_load", nil)
  menu.event("home")
  perf.bank_select(1)
  settle()

  -- A checkpoint, asked back as it is still being made; a file that is none, mended
  local checkpoint = require "checkpoint"
  load(2)
  S.set(1, "volume", 44)
  checkpoint.save("t")
  checkpoint.load("t")
  settle()
  check("a checkpoint at once", volume(), 44)
  world.write("SD:/checkpoints/u.lua", "return { nothing = true }")
  check("no checkpoint", (checkpoint.load("u")), nil)
  world.write("SD:/checkpoints/u.lua", checkpoint.text(checkpoint.take()))
  check("mended", checkpoint.load("u"), true)
  settle()

  -- A performance sent over SysEx to be kept is answered once it is on the card
  local midi, answers = require "midi", {}
  local ffi = require "ffi"
  local send = midi.send
  midi.send = function(_, data) answers[#answers + 1] = data[6] return true end
  local function message(...)
    local t = { 0xF0, 0x7D, 0x4D, 0x44, ... }
    t[#t + 1] = 0xF7
    return upload.sysex("umidi1", ffi.new("uint8_t[?]", #t, t), #t, 0)
  end
  local function num(v, k)
    local t = {}
    for i = 1, k do t[i], v = v % 128, math.floor(v / 128) end
    return unpack(t)
  end
  local function store()
    local text = '{"format":"minidexed","kind":"performance","version":1}'
    local size = { num(#text, 3) }
    message(7, 1, size[1], size[2], size[3], ("Sent"):byte(1, -1))
    for i = 1, #text, 7 do message(2, math.floor(i / 7), 0, 0, text:byte(i, i + 6)) end
    local h = 2166136261
    for i = 1, #text do
      h = require("bit").bxor(h, text:byte(i)) % 4294967296
      h = (h * 403 + (h % 256) * 16777216) % 4294967296
    end
    answers = {}
    message(3, num(h, 5))
    return #answers
  end
  check("sent, to be kept: not answered yet", store(), 0)
  settle()
  check("sent, and kept: answered", answers[1] == upload.Status.ok and #answers, 1)
  world.fail = function(path) return path:find("SD:/performance/", 1, true) end
  store()
  settle()
  check("sent, and not kept: said", answers[1], upload.Status.store_failed)
  world.fail = nil
  midi.send = send

  -- Store Voice cut between its two files does not give the new voice the old one's operators
  local patch = require "patch"
  S.set(1, "bank", 1)
  patch.set(1, { name = "WAVY", ops = { { level = 90, wave = "W5" } } })
  check("stored", S.store_voice(1, 5, 3), true)
  local side = "SD:/sysex/voice/000005_user.ops.lua"
  check("its operators beside it", read(side):find("W5", 1, true) ~= nil)
  patch.set(1, { name = "PLAIN", ops = { { level = 90 } } })
  local replace = datafile.replace
  datafile.replace = function(tmp, path)        -- (the power goes as the bank is in its place)
    local ok, err = replace(tmp, path)
    if path:find("%.syx$") then
      world.cut = read(side)
      world.bank = read(path)
    end
    return ok, err
  end
  S.store_voice(1, 5, 3)
  datafile.replace = replace
  check("cut between the two", world.bank:find("PLAIN", 1, true) ~= nil and (world.cut or ""):find("W5", 1, true), nil)

  -- Stored and kept by a job: told when it is so; the voice is the one of when it was asked; the TG has the place,
  -- unless it has gone to another voice since; and one at once meanwhile comes after it, and both are there
  local said = {}
  local function done(...) said[#said + 1] = { ... } end
  patch.set(1, { name = "LATER" })
  check("by a job: taken", S.store_voice(1, 5, 4, done), true)
  patch.set(1, { name = "EDITED" })
  check("not said yet", #said, 0)
  settle()
  check("said", said[1] and said[1][1], true)
  check("as it was when asked", S.bank_voice_name(5, 4):match("%S+"), "LATER")
  check("the TG has the place", S.get(1, "voice"), 4)
  patch.set(1, { name = "FIRST" })
  S.store_voice(1, 5, 6, done)
  S.set(1, "bank", 1)
  settle()
  check("gone to another meanwhile", S.get(1, "bank"), 1)
  patch.set(1, { name = "KEPT1" })
  S.keep_voice(1, done)
  jobs.tick()
  patch.set(1, { name = "KEPT2" })
  local bank, place = S.keep_voice(1)
  settle()
  check("two at a time: each its place", said[3] and said[3][1] == bank and place - said[3][2], 1)
  check("the first", S.bank_voice_name(bank, place - 1):match("%S+"), "KEPT1")
  check("the second", S.bank_voice_name(bank, place):match("%S+"), "KEPT2")
elseif part == "" then
  -- What is asked for is done in the order asked
  do
    load(2)
    jobs.write_file("SD:/busy.txt", ("x"):rep(20000))
    world.pass()
    S.set(1, "volume", 99)
    perf.save_as(false)
    perf.reload()
    settle()
    check("Save, then Reload", volume() == 99 and file(Bank .. "000002_Two.lua").tg[1].volume, 99)
  end

  -- What a request takes the place of changes nothing in the end: every list of up to five, against
  -- each done by itself
  do
    local waiting = {}
    local Kinds = { { "bank", 1 }, { "bank", 2 }, { "first" }, { "select", 2 }, { "select", 3 }, { "save" } }
    local function ask(k)
      if k[1] == "bank" then perf.bank_select(k[2])
      elseif k[1] == "first" then perf.first()
      elseif k[1] == "select" then perf.select(k[2])
      else perf.save_as(false) end
    end
    local function ends(list)           -- { the bank listed, what is loaded, what was saved }
      local listed, at, saves = 0, "none", {}
      for _, k in ipairs(list) do
        if k[1] == "bank" then listed = k[2]
        elseif k[1] == "first" then at = listed .. ":first"
        elseif k[1] == "select" and type(k[2]) == "table" then       -- (as it waits)
          listed = k[2].bank or listed
          at = listed .. ":" .. (k[2].id or "first")
        elseif k[1] == "select" then at = listed .. ":" .. k[2]
        else saves[#saves + 1] = at end
      end
      return listed .. " " .. at .. " " .. table.concat(saves, ",")
    end
    local lists, wrong = 0, nil
    local function try(list, n, banked)
      if #list > 0 then
        lists = lists + 1
        for i = #jobs.waiting, 1, -1 do jobs.waiting[i] = nil end
        for _, k in ipairs(list) do ask(k) end
        waiting = {}
        for i, job in ipairs(jobs.waiting) do waiting[i] = { job.kind, job.arg } end
        -- (saves alike, one after the other, are one)
        local want, got = ends(list), ends(waiting)
        local function once(t)
          local before
          repeat before = t t = t:gsub("([^ ,]+),%1$", "%1"):gsub("([^ ,]+),%1,", "%1,") until t == before
          return t
        end
        if once(want) ~= once(got) then wrong = wrong or (want .. " <> " .. got) end
      end
      if n == 0 then return end
      for _, k in ipairs(Kinds) do
        if k[1] ~= "first" or banked then
          list[#list + 1] = k
          -- (first is refused if no bank select waits any more)
          try(list, n - 1, banked or k[1] == "bank")
          list[#list] = nil
        end
      end
    end
    try({}, 5, false)
    for i = #jobs.waiting, 1, -1 do jobs.waiting[i] = nil end
    check("the order: " .. lists .. " lists", wrong or true)
  end

  -- A load undone, and saved: all it had is there
  do
    for _, other in ipairs { 2, 9 } do
      load(6)
      S.set(1, "volume", 61)
      local before = whole()
      menu.undo_clear()
      menu.go("/Performance/Load")
      menu.choices().choose(({ [2] = 2, [9] = 9 })[other])
      settle()
      check("another loaded", perf.current(), other)
      check("undone", menu.undo())
      settle()
      check("undo of a load: scripts and all", whole() == before)
      check("undo of a load: the script", scripts.is_loaded("keeper") and not scripts.is_loaded("other"))
      save()
      local f = file(Bank .. "000006_Scripts.lua")
      check("undo of a load, saved: its scripts", f.load_scripts, "keeper")
      check("undo of a load, saved: their data", f.scripts and f.scripts.keeper.n, 6)
    end
    -- more TGs than play here
    load(8)
    menu.undo_clear()
    menu.go("/Performance/Load")
    key "down"
    settle()
    menu.undo()
    settle()
    save()
    local tg = file(Bank .. "000008_Six.lua").tg
    check("undo of a load, saved: the TGs past this Pi's", tg[6] and tg[6].volume, 66)
  end

  -- What a step of a load has is of one moment, whatever is asked meanwhile
  do
    load(3)
    menu.undo_clear()
    S.set(1, "volume", 55)
    menu.go("/Performance/Load")
    key "up" world.wait(300) key "up" settle()  -- (4, then 5, which does not load)
    check("one that does not load: 4 plays", perf.current() == 4 and volume(), 40)
    check("one that does not load: said", select(2, menu.message_text()), "Not loaded")
    menu.undo()
    settle()
    check("undo past it", perf.current() == 3 and volume(), 55)

    menu.undo_clear()
    menu.event("up")
    settle()
    for _, gap in ipairs { 1, 3, 10, 30, 100 } do
      load(2)
      S.set(1, "volume", 56)
      menu.undo_clear()
      menu.go("/Performance/Load")
      key "up" settle()
      menu.undo()
      world.wait(gap)
      key "up"                          -- (the knob again, as the undone one comes back)
      settle()
      while menu.undo_count() > 0 do menu.undo() settle() end
      check("undo, and the knob after " .. gap .. " ms", volume() .. " " .. perf.where().path, "56 " .. Bank .. "000002_Two.lua")
    end

    load(2)
    S.set(1, "volume", 57)
    menu.undo_clear()
    menu.go("/Performance/Load")
    perf.select(3)                      -- (a program change, still loading)
    world.wait(2)
    key "up"
    settle()
    menu.undo()
    settle()
    check("a program change, then the knob: undone to it", volume() .. " " .. perf.where().path, "30 " .. Bank .. "000003_Three.lua")

    -- a value changed while the load waits
    load(2)
    menu.undo_clear()
    menu.go("/TG1/Volume")
    jobs.write_file("SD:/busy.txt", ("x"):rep(20000))
    world.pass()
    menu.go("/Performance/Load")
    key "up"
    menu.go("/TG1/Volume")
    local was = volume()
    key "up"
    local changed = volume()
    settle()
    menu.undo() settle()
    check("a change as the load waited: the load undone", perf.current() == 2 and volume(), changed)
    menu.undo()
    check("then the change", changed ~= was and volume(), was)
  end

  -- What the menus show is what Delete deletes
  do
    load(3)
    menu.go("/Performance/Delete")
    key "press_up"
    settle()
    world.wait(3000)
    menu.dismiss()
    check("a bank whose first does not load", table.concat({ menu.shown_text() }, "|"):match("%d+:%d+"), "002:001")
    menu.event("home")
    perf.bank_select(1)
    settle()
  end

  -- What was asked about one performance is not done to another that comes before the answer, or before the
  -- answer's work (LB, then Overwrite's Yes)
  do
    local function text(n) return read(Bank .. n) end
    local function shown() return table.concat({ menu.shown_text() }, "|") end
    local function answer(path, late)   -- Yes; late: once the load is over, with other work still to do
      load(2)
      S.set(1, "volume", 21)
      menu.go(path)
      check(path .. ": asks", shown():find("?", 1, true) ~= nil)
      key "up"
      perf.select(3)
      if late then
        jobs.write_file("SD:/busy.txt", ("x"):rep(20000))
        local passes = 0
        while perf.loading() and passes < 5000 do world.pass() passes = passes + 1 end
        check(path .. ": loaded, and busy still", perf.busy())
      end
      key "select"
      check(path .. ": said", select(2, menu.message_text()), "Not done")
      settle()
      menu.dismiss()
    end
    for _, late in ipairs { false, true } do
      local start, two, three = read("SD:/performance.lua"), text "000002_Two.lua", text "000003_Three.lua"
      world.write(Bank .. "000003_Three.lua", three .. "-- by hand")
      answer("/Performance/Save/Overwrite", late)
      check("overwrite, another loaded: that one's file", text "000003_Three.lua", three .. "-- by hand")
      check("overwrite, another loaded: its own", text "000002_Two.lua", two)
      answer("/Performance/Save/Use at start", late)
      check("use at start, another loaded", read("SD:/performance.lua"), start)
      check("the other is the one playing", perf.current(), 3)
    end
    -- (a new name typed: not given to the next one)
    load(2)
    menu.go("/Performance/Save/New")
    menu.set_text("Mine")
    local last = perf.last()
    perf.select(3)
    key "select"
    settle()
    check("save as new, another loaded", perf.last(), last)
    -- (a voice stored: not the next one's)
    local store, name, stored = S.store_voice, S.bank_voice_name, 0
    S.store_voice = function() stored = stored + 1 return true end
    S.bank_voice_name = function() return "MARIMBA" end
    load(2)
    menu.go("/TG1/Edit Voice/Store")
    key "select"
    check("store: asks", shown():find("Replace it?", 1, true) ~= nil)
    key "up"
    perf.select(3)
    key "select"
    settle()
    S.store_voice, S.bank_voice_name = store, name
    check("store, another loaded", stored, 0)
    -- (and with other work to do, it is done)
    load(2)
    S.set(1, "volume", 22)
    menu.go("/Performance/Save/Overwrite")
    jobs.write_file("SD:/busy.txt", ("x"):rep(20000))
    key("up", "select")
    settle()
    check("overwrite, a file being written", file(Bank .. "000002_Two.lua").tg[1].volume, 22)
    menu.dismiss()
    menu.event "home"
  end

  -- What a script keeps, loaded after the performance; one whose handler fails
  do
    load(7)
    scripts.load("later", files["SD:/lua/library/keeper.lua"]:gsub("keeper", "later"))
    scripts.load("bad", [[require("hooks").on("performance.save", function(_, extra)
      extra.bad = { half = true }
      error("meant", 0)
    end)]])
    scripts.load("opts", [[cfg = require("performance").script_settings("opts", { rate = { 1, 0, 9 } })]])
    check("a script loaded after it has its data", perf.capture().scripts.later.n, 7)
    for i = 1, 2 do                     -- (the handler is gone by the second)
      save()
      local kept = file(Bank .. "000007_Data.lua").scripts
      check("save " .. i .. ": loaded after", kept.later and kept.later.n, 7)
      check("save " .. i .. ": its handler failed", kept.bad and kept.bad.n == 8 and not kept.bad.half)
      check("save " .. i .. ": a setting it does not know", kept.opts and kept.opts.old, 9)
      check("save " .. i .. ": its settings", kept.opts and kept.opts.rate, 3)
    end
    for _, name in ipairs { "later", "bad", "opts" } do scripts.unload(name) end
  end

  -- What could not be read again is not saved in the place of what could
  do
    load(4)
    S.set(1, "volume", 41)
    local text = read(Bank .. "000004_Four.lua")
    local big = hooks.on("performance.save", function(_, extra)
      extra.big = {}
      for i = 1, 15000 do extra.big[i] = { time = i * 1000.5, note = 60, velocity = 100, more = "0123456789" } end
    end)
    check("too much: refused", save():find("1048576", 1, true) ~= nil)
    hooks.off("performance.save", big)
    local deep = hooks.on("performance.save", function(_, extra)
      local t = {}
      extra.deep = t
      for _ = 1, 250 do t.t = {} t = t.t end
    end)
    check("too deep: refused", save() ~= "done")
    hooks.off("performance.save", deep)
    check("the file as it was", read(Bank .. "000004_Four.lua"), text)
    check("without it, saved", save(), "done")
    perf.apply_table { tg = { { channel = 1 } }, scripts = { mine = { curve = math.sin }, fine = { n = 1 } } }
    settle()
    check("data that cannot be written, of a script that is not here", save(), "done")
    check("the rest kept", file(Bank .. "000004_Four.lua").scripts.fine.n, 1)
  end

  -- Taken TGs, undone: twice in one pass, and with the scripts they brought
  do
    local peek
    perf.peek(9, function(p) peek = p end)
    settle()
    load(8)
    local before = whole()
    local was
    perf.take(peek, { { tg = 1, to = 2 } }, function(_, _, w) was = w end)
    settle()
    check("taken, with its scripts", perf.load_scripts, "other")
    perf.put_tgs(was)
    settle()
    check("put back, the scripts too", whole() == before and not scripts.is_loaded("other"))
    menu.undo_clear()
    menu.go("/TG1/Volume")
    key "up"
    menu.go("/Performance/Take TGs/From")
    settle()
    for _ = 1, 20 do
      if table.concat({ menu.shown_text() }, "|"):find("001:002", 1, true) then break end
      key "up"
      settle()
    end
    key "back"
    menu.go("Take")
    settle()
    check("taken from the menus", volume(), file(Bank .. "000002_Two.lua").tg[1].volume)
    menu.undo()
    menu.undo()
    settle()
    while menu.undo_count() > 0 do menu.undo() settle() end
    check("two undos in a pass", whole() == before)
  end

  -- A TG file into a TG: the others play on
  do
    load(2)
    told = nil
    world.write("SD:/one.json", require("perfjson").text("tg", { volume = 33, channel = 2 }))
    world.keys[1] = { [60] = 100 }
    perf.load_tg(2, "SD:/one.json", done)
    settle()
    check("a TG file", told == "done" and S.get(2, "volume"), 33)
    check("a TG file: the note elsewhere", world.keys[1][60], 100)
  end

  -- Its name is its own, whatever bank is listed
  do
    load(2)
    perf.bank_select(2)
    settle()
    check("the current one's name", perf.name(), "Two")
    check("the bank listed is the bank chosen", perf.chosen_bank(), 2)
    check("the export's name", perf.export_current():match("[^/]*$"), "001_000002_Two.json")
    settle()
    perf.bank_select(1)
    settle()
  end

  -- The current one deleted, and the first there is does not load: Save has no file
  do
    os.remove(Bank .. "000002_Two.lua")
    os.remove(Bank .. "000003_Three.lua")
    perf.bank_select(2)
    perf.select(2)
    settle()
    perf.delete(2)
    settle()
    check("the first broken: nothing saved over it", save(), "no file to save it to")
    check("the first broken: as it was", read("SD:/performance/002_Live/000001_Opener.lua"), Broken)
  end
end

-- A performance whose file has its own name is not edited as it is loaded; Save New on a card with no folder for its bank keeps
-- the drives' banks; and full everywhere, leaves the bank that was listed
if part == "" then
  local function edited()
    local is
    perf.ask_edited(function(_, _, e) is = e end)
    settle()
    return is
  end
  perf.bank_select(1)
  settle()
  perf.save_new("A/B")
  settle()
  check("a name that a file cannot have: kept", perf.name(), "A/B")
  check("not edited just after the save", edited(), false)
  S.set(1, "volume", 11)
  check("edited once something is", edited(), true)
  perf.delete(perf.current())
  settle()
end

-- The SD card in another task's hands (FTP, in a write that the card pauses): a load keeps off it,
-- 3 s at most, as the main loop would wait there, and the notes with it
if part == "" then
  local N, jobs = world.native, require "jobs"
  local was = N.md_clock_us
  local clock = was()
  perf.bank_select(1)
  settle()
  load(9)
  N.md_clock_us = function() clock = clock + 1 return clock end
  N.md_card_busy = function() return 1 end
  perf.select(7)
  for _ = 1, 20 do jobs.tick() clock = clock + 100000 end
  check("a load waits for the card", perf.current(), 9)
  N.md_card_busy = function() return 0 end
  settle()
  check("and goes on when it is free", perf.current(), 7)
  N.md_card_busy = function() return 1 end
  perf.select(9)
  for _ = 1, 40 do jobs.tick() clock = clock + 100000 end
  check("not for ever", jobs.doing ~= nil or perf.current() == 9)
  N.md_card_busy, N.md_clock_us = function() return 0 end, was
  settle()
end

-- What must be kept: what a file holds that is no performance's, a tuning, a script's settings, the files there
if part == "kept" then
  local menu, tuning, stick, datafile = require "menu", require "tuning", require "stick", require "datafile"
  local scriptdata, scripts = require "scriptdata", require "scripts"
  perf.bank_select(1)
  settle()

  -- contents of the wrong kind: it loads, is saved, and the menus' loads (which note an undo) leave it
  for i, text in ipairs {
    'return { tg = { { synth = "dexed", channel = 1, core = { dexed = 5, sid = 5 } } } }',
    'return { tg = { { channel = 1 } }, mod = { routes = { 5, { source = "lfo1", target = "tg1.cutoff", depth = -9 } } } }',
    'return { tg = { { channel = 1, voice_data = { name = "X", [true] = 1 } } } }' } do
    world.write(Bank .. ("%06d_Odd.lua"):format(20 + i), text)
    perf.bank_select(1)
    settle()
    load(2)
    load(20 + i)
    check("odd " .. i .. ": saved", save(), "done")
    world.write(Bank .. ("%06d_Odd.lua"):format(20 + i), text)
    load(2)
    load(20 + i)
    menu.go "/Performance/Load"
    key "down"
    settle()
    world.wait(900)
    settle()
    check("odd " .. i .. ": the menus leave it", perf.current() ~= 20 + i)
  end

  -- a tuning that came while a performance played is no load's to undo
  local function later() world.wait(900) end   -- (two loads at once are one step)
  load(2)
  menu.undo_clear() later()
  load(3) later()
  local t = tuning.equal()
  for n = 0, 127 do t[n] = t[n] * 432 / 440 end
  tuning.set("all", t)
  load(4) later()
  menu.undo() settle() menu.undo() settle()
  check("two loads undone", perf.current(), 2)
  check("the tuning stays", math.floor(tuning.get(1)[69] + 0.5), 432)
  tuning.clear("all")

  -- an undo goes back to the samples of where the performance came from
  local from
  local real = stick.came_from
  stick.came_from = function(path) from = path return real(path) end
  load(3) later()
  load(4) later()
  menu.undo() settle()
  stick.came_from = real
  check("its samples' place", from, Bank .. "000003_Three.lua")

  -- and to no TG with a channel, if it was so
  load(3) later()
  for tg = 1, 4 do S.set(tg, "channel", require("channels").Disabled) end
  load(4) later()
  menu.undo() settle()
  check("every channel off, undone: off", S.channel(1), require("channels").Disabled)

  -- one whose file is gone: whether it was changed cannot be told, so it is not said that it was not
  local is
  load(3)
  os.remove(Bank .. "000003_Three.lua")
  perf.ask_edited(function(_, _, e) is = e end)
  settle()
  check("no file to compare with: edited", is, true)

  -- a script's settings for the box, and a reset before they are written
  world.write("SD:/lua/library/boxed.lua", [[require("performance").script_settings("boxed",
    { box = true, { "vol", "number", 50, min = 0, max = 100 } })]])
  perf.set_load_scripts("boxed")
  check("a script with settings", scripts.is_loaded("boxed"))
  perf.set_setting(scriptdata.find "boxed", "vol", 77)
  check("set", scriptdata.find("boxed").vol, 77)
  scripts.reset()
  check("loaded again at once", scripts.is_loaded("boxed"))
  check("its settings", scriptdata.find("boxed").vol, 77)
  settle()
  world.wait(3000)
  settle()
  check("and on the card", read("SD:/scripts/boxed.lua"):find("vol = 77", 1, true) ~= nil)

  -- Use at start on a card that fails: a performance.lua that did not load is put back
  world.write("SD:/performance.lua", Broken)
  perf.select(1)
  settle()
  load(4)
  local write = datafile.write
  datafile.write = function() return nil, "the card failed" end
  told = nil
  perf.save_as(true, done)
  settle()
  datafile.write = write
  check("not saved", told ~= "done")
  check("performance.lua is as it was", read("SD:/performance.lua"), Broken)

  -- Add to Setlist with a list that cannot be read: it is not written over
  local List = 'return { { bank = 1, perf = 2 }, { bank = 1, perf = 4 } }\n'
  world.write("SD:/setlist.lua", List)
  local f = assert(io.open(repo .. "/examples/scripts/setlist.lua", "rb"))
  world.write("SD:/lua/library/setlist.lua", f:read "*a")
  f:close()
  perf.set_load_scripts("setlist")
  check("the set list", scripts.is_loaded("setlist"))
  local read_it = datafile.read
  datafile.read = function(path, ...) if path == "SD:/setlist.lua" then return nil, "a read error" end return read_it(path, ...) end
  require("actions").run("song_add")
  settle()
  datafile.read = read_it
  check("it is as it was", read("SD:/setlist.lua"), List)
end

print(("%d checks, %d failed (%s)"):format(count, failed, part == "" and "all" or part))
exit(failed == 0)
