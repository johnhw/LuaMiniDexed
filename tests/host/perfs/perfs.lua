-- perfs.lua: performances loaded, saved, undone and taken from, over world.lua. Usage: luajit
-- perfs.lua REPO OUT [broken|few]: the most of it; a card whose performance.lua cannot be read;
-- a Pi that plays one TG.

local repo, out, part = arg[1], arg[2], arg[3] or ""
local exit = os.exit                    -- (the Lua here has another)
local new_world = dofile(repo .. "/tests/host/perfs/world.lua")

local count, failed = 0, 0
local function check(name, got, want)
  count = count + 1
  if want == nil then want = true end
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
local world = new_world(repo, out, files)
if part == "few" then world.tgs = 1 end

local S = require "synth"
local datafile = require "datafile"
local hooks = require "hooks"
local jobs = require "jobs"
local menu = require "menu"
local perf = require "performance"
local perffile = require "perffile"
local scripts = require "scripts"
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
else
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

print(("%d checks, %d failed (%s)"):format(count, failed, part == "" and "all" or part))
exit(failed == 0)
