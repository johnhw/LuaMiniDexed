-- stick.lua: a USB drive with sounds on it, in the card's own folders. Plugged in, they are there at once, and are
-- played from it, with nothing copied; taken out, they are gone and the card is as it was:
--
--   performance/NNN_Name/   its banks come after the card's, from number 129 on, so that a program change to one of the card's is what
--                           it was (performance.lua)
--   sysex/                  every .syx and zip in it, in the Library, in a folder with the drive's name (library.lua)
--   controllers/            its controller files, after the card's for the same device (controllers.lua)
--   lua/library/            its scripts, for the performances that name them: only once somebody has said yes (a script can do
--                           anything here). Asked for each drive each time it is plugged in
--   samples/, soundfonts/   what the voices of its performances name is played from it (M.where). In the lists of files and
--                           banks only once it is installed
--   tuning/                 by Install alone
--
--   stick.drives()          those plugged in that have any of it: { { root = "USB:", title = "GIG" }, ... }
--   stick.dirs(folder)      { { path = "USB:/controllers", title = }, ... }: that folder of each that has it
--   stick.files(folder, suffix, what [, card])   the files of a kind in that folder of the card, then of each drive: { { name = "keys.lua" (its
--                           path in the folder), path = "SD:/controllers/keys.lua", root = the drive's, or nil }, ... }; again: the card, or a drive
--                           before, has one of that name. Scripts of a drive only once they may run. what: filelist.read's; card: the card's
--                           folder, if it is another
--   stick.allow(root, yes)  its scripts may run; stick.allowed(root)
--   stick.script(name)      a script of that name on one: its path and source; nil and why, if it may not run; nil
--   stick.where(path)       a file of the card's ("SD:/samples/clap.wav"), or a folder, as it is to be read: on the drive that the
--                           performance came from, if it is there; else on the card; else on another drive; else as given. The
--                           same answer till the next performance: a drive taken out does not change what plays
--   stick.came_from(path)   a performance is being loaded from there
--   stick.install(root [, done])   copies it to the card, in the background, over nothing that is there. done(ok, why, said):
--                           "12 new, 3 kept, 1 left out" (of no kind that is used here: in the log)
--
-- Install: a performance bank goes into the card's of the same name, or in its own number, or the first that is free; sysex
-- goes to sysex/library/DRIVE; scripts only if they may run.

local datafile = require "datafile"
local fault = require "fault"
local files = require "files"
local hooks = require "hooks"
local jobs = require "jobs"
local lfs = require "lfs"
local log = require("util").logger("stick")
local sched = require("sched").own      -- (an Install goes on through a System Reset)
local storage = require "storage"

local M = {}

M.Folders = { "performance", "sysex", "controllers", "lua/library", "samples", "soundfonts", "tuning" }

local allowed = {}              -- [root] = true
local found                     -- drives(), until a drive comes or goes
local from                      -- the performance's drive, or nil: the card
local places = {}               -- [path] = where() of it, until the next performance

-- (the tests' is a folder of the card)
function M.roots()
  local list = {}
  for _, d in ipairs(storage.Drives) do
    if storage.mounted(d.volume) then list[#list + 1] = { root = d.volume, title = storage.label(d.volume) or "USB drive" } end
  end
  return list
end

function M.drives()
  if found then return found end
  found = {}
  for _, d in ipairs(M.roots()) do
    for _, folder in ipairs(M.Folders) do
      if lfs.attributes(d.root .. "/" .. folder, "mode") == "directory" then
        found[#found + 1] = d
        break
      end
    end
  end
  return found
end

function M.dirs(folder)
  local list = {}
  for _, d in ipairs(M.drives()) do
    local path = d.root .. "/" .. folder
    if lfs.attributes(path, "mode") == "directory" then list[#list + 1] = { path = path, title = d.title, root = d.root } end
  end
  return list
end

function M.files(folder, suffix, what, card)
  local filelist, list, seen = require "filelist", {}, {}
  local function add(dir, root)
    for _, name in ipairs(filelist.read(dir, suffix, what)) do
      local key = name:lower()
      list[#list + 1] = { name = name, path = dir .. "/" .. name, root = root, again = seen[key] }
      seen[key] = true
    end
  end
  add(card or "SD:/" .. folder)
  for _, d in ipairs(M.dirs(folder)) do
    if folder ~= "lua/library" or allowed[d.root] then add(d.path, d.root) end
  end
  return list
end

function M.changed(root)
  found, allowed[root] = nil, nil
end

function M.came_from(path)
  from, places = nil, {}
  for _, d in ipairs(M.drives()) do
    if path:sub(1, #d.root + 1) == d.root .. "/" then from = d.root end
  end
end

function M.where(path)
  if places[path] then return places[path] end
  local rest = path:match("^SD:(/.+)$")
  if not rest then return path end
  local roots = { "SD:" }
  for _, d in ipairs(M.drives()) do table.insert(roots, d.root == from and 1 or #roots + 1, d.root) end
  if #roots == 1 then return path end
  for _, root in ipairs(roots) do
    if lfs.attributes(root .. rest:gsub("/$", ""), "mode") then
      places[path] = root .. rest
      return places[path]
    end
  end
  return path
end

function M.allow(root, yes) allowed[root] = yes and true or nil end
function M.allowed(root) return allowed[root] == true end

function M.script(name)
  for _, d in ipairs(M.dirs("lua/library")) do
    local path = d.path .. "/" .. name .. ".lua"
    if lfs.attributes(path, "mode") == "file" then
      if not allowed[d.root] then
        return nil, ("%s: it is on %s, whose scripts may not run (Performance > USB Drive > Scripts)"):format(name, d.title)
      end
      return path, require("datafile").read(path)
    end
  end
end

---------------------------------------------------------------------------
-- Install (within a job)

local beside = files.beside

local function one_of(name, ends)
  for e in ends:gmatch("%S+") do if name:sub(-#e):lower() == e then return true end end
end

local function copy(source, to, count)
  if not beside(lfs.absent, to) then
    count.there = count.there + 1
  else
    local ok, why = beside(lfs.copy, source, to, to .. ".md-tmp")
    if not ok then return nil, tostring(why) end
    count.copied = count.copied + 1
  end
  coroutine.yield("install")
  return true
end

-- A performance into a bank's folder that is there. Its number may be another's by now: then it gets the next free one, as of
-- two with one number only the first is listed, which may not be the user's own
local function copy_performance(source, to, name, count)
  local number, title = name:match("^(%d+)_(.*)$")
  local taken, there, same = {}, false, {}
  local ok, why = beside(lfs.each, to, function(other)
    local n, of = other:match("^(%d+)_(.*)$")
    if n then taken[tonumber(n)] = true end
    if other:lower() == name:lower() then there = true
    elseif number and of and of:lower() == title:lower() then same[#same + 1] = other end
  end)
  if not ok then return nil, why end
  if to:match("/0*1_[^/]*$") then taken[1] = true end   -- (bank 1's first is performance.lua)
  number = tonumber(number)
  if there or not number or not taken[number] then return copy(source, to .. "/" .. name, count) end
  local text = beside(datafile.read, source)
  for _, other in ipairs(same) do       -- (installed before, at another number)
    if text and beside(datafile.read, to .. "/" .. other) == text then
      count.there = count.there + 1
      return true
    end
  end
  for n = 1, 128 do
    if not taken[n] then
      log("%s: its number is another's: now %d", source, n)
      count.moved = count.moved + 1
      return copy(source, ("%s/%06d_%s"):format(to, n, title), count)
    end
  end
  log("left out: %s: the bank is full", source)
  count.out = count.out + 1
  return true
end

-- The card's folder of samples has WAVs of its own that the pack's has not: the pack's others would move the keys of that
-- kit, which go by the order of the names (wavfont.lua). Or nil and why
local function is_own_kit(to, list)
  local theirs, own, new = {}, false, false
  for _, x in ipairs(list) do if one_of(x[1], ".wav") then theirs[x[1]:lower()] = true end end
  if not next(theirs) or lfs.attributes(to, "mode") ~= "directory" then return false end
  local ok, why = beside(lfs.each, to, function(name)
    local key = name:lower()
    if theirs[key] then theirs[key] = nil elseif one_of(name, ".wav") and name:sub(1, 1) ~= "." then own = true end
  end)
  new = next(theirs) ~= nil
  if not ok then return nil, why end
  return own and new
end

-- A folder and those in it: every file whose name ends in one of fits (".lua .json")
local function copy_dir(source, to, fits, count, depth)
  local list = {}
  local ok, why = beside(lfs.each, source, function(name, a)
    if name:sub(1, 1) ~= "." and (a.attrib or 0) % 8 < 2 then list[#list + 1] = { name, a.mode } end
  end)
  if not ok then return nil, why end
  table.sort(list, function(a, b) return a[1] < b[1] end)
  local own_kit = false
  if to:sub(1, 12) == "SD:/samples/" then
    own_kit, why = is_own_kit(to, list)
    if own_kit == nil then return nil, why end
  end
  if own_kit then                       -- (its folders may be other kits)
    fault.warn(to:match("[^/]*$"), "the drive's kit of this name was left out: the card's has sounds of its own")
    count.kits = count.kits + 1
  end
  local made = false
  for _, x in ipairs(list) do
    local name, mode = unpack(x)
    if mode == "directory" then
      if depth < 8 then
        ok, why = copy_dir(source .. "/" .. name, to .. "/" .. name, fits, count, depth + 1)
        if not ok then return nil, why end
      end
    elseif own_kit and one_of(name, ".wav") then
      log("left out: %s/%s", source, name)
    elseif not one_of(name, fits) then
      count.out = count.out + 1
      log("left out: %s/%s", source, name)
    else
      if not made then
        ok, why = beside(lfs.mkdirs, to)
        if not ok and beside(lfs.absent, to) then return nil, why end
        made = true
      end
      if to:sub(1, 16) == "SD:/performance/" then
        ok, why = copy_performance(source .. "/" .. name, to, name, count)
      else
        ok, why = copy(source .. "/" .. name, to .. "/" .. name, count)
      end
      if not ok then return nil, why end
    end
  end
  return true
end

-- The card's folder for a bank of performances: the one of its name (of several that of its number; each for one of the drive's
-- only: two of one name there do not run into one); its own number; the first free one
local function bank_for(banks, number, title, used)
  local at
  for n = 128, 1, -1 do
    local name = banks.names[n]
    if name and not used[n] and name:lower() == title:lower() and (at ~= number or not at) then at = n end
  end
  if at then
    used[at] = true
    return banks.dirs[at]
  end
  if number < 1 or number > 128 or banks.names[number] then
    number = nil
    for n = 1, 128 do if not banks.names[n] then number = n break end end
  end
  if not number then return nil, "every bank of the card is taken" end
  local dir = ("%03d_%s"):format(number, title)
  banks.names[number], banks.dirs[number], used[number] = title, dir, true
  return dir
end

-- CRITICAL (transaction): half a pack, or files of the player's own lost; held by: each file whole by itself, none that is there replaced but a pack's own
local function install(d)
  local count, perf = { copied = 0, there = 0, out = 0, moved = 0, kits = 0 }, require "perffile"
  local ok, why = true, nil
  local source = d.root .. "/performance"
  if lfs.attributes(source, "mode") == "directory" then
    local banks = beside(perf.list_banks, function() end) or { names = {}, dirs = {} }
    local list = {}
    ok, why = beside(lfs.each, source, function(name, a)
      local number, title = name:match("^(%d+)_(.+)$")
      if a.mode == "directory" and number then list[#list + 1] = { name, tonumber(number), title } end
    end)
    if not ok then return nil, why end
    table.sort(list, function(a, b) return a[1] < b[1] end)
    local used = {}
    for _, b in ipairs(list) do
      local dir
      dir, why = bank_for(banks, b[2], b[3], used)
      if not dir then return nil, why end
      ok, why = copy_dir(source .. "/" .. b[1], perf.Dir .. "/" .. dir, ".lua .json", count, 7)
      if not ok then return nil, why end
    end
  end
  local safe = d.title:gsub("[^%w%-_ ]", "_")
  for _, x in ipairs { { "sysex", "SD:/sysex/library/" .. safe, ".syx .zip .ops.lua" }, { "controllers", "SD:/controllers", ".lua" },
                       { "samples", "SD:/samples", ".wav .sfz" }, { "soundfonts", "SD:/soundfonts", ".sf2 .sfz .wav" },
                       { "tuning", "SD:/tuning", ".scl .kbm" },
                       allowed[d.root] and { "lua/library", "SD:/lua/library", ".lua" } or nil } do
    if lfs.attributes(d.root .. "/" .. x[1], "mode") == "directory" then
      ok, why = copy_dir(d.root .. "/" .. x[1], x[2], x[3], count, 1)
      if not ok then return nil, why end
    end
  end
  local said = ("%d new, %d kept"):format(count.copied, count.there)
  for _, x in ipairs { { "out", "left out" }, { "moved", "renumbered" }, { "kits", "own kits kept" } } do
    if count[x[1]] > 0 then said = ("%s, %d %s"):format(said, count[x[1]], x[2]) end
  end
  return true, said
end

-- A job for each file, the next asked for in the pass after: a performance asked for meanwhile, the menus and the network
-- have their turn between two
local installing, More = false, "(more)"
local function next_file(work, done)
  jobs.add { kind = "install", where = "install", done = function(ok, why)
    if why == More then return sched.after(1, next_file, work, done) end
    installing = false
    done(ok, why)
  end, fn = function()
    while true do
      local ran, ok, why = coroutine.resume(work)
      if not ran then return nil, tostring(ok) end
      if coroutine.status(work) == "dead" then return ok, why end
      if ok == "install" then return true, More end
      coroutine.yield(ok)
    end
  end }
end

function M.install(root, done)
  if installing then return nil, "an install is running" end
  for _, d in ipairs(M.drives()) do
    if d.root == root then
      installing = true
      hooks.as(false, next_file, coroutine.create(function()
        storage.hold(root, true, "install")
        local ran, ok, why = pcall(install, d)
        storage.hold(root, false, "install")
        if not ran then return nil, tostring(ok) end
        return ok, why
      end), function(ok, why)
        -- (what is listed is read again: the card's banks and files are others now)
        hooks.run("file.changed", "SD:/performance/", "write")
        hooks.run("file.changed", "SD:/sysex/library/", "write")
        hooks.run("file.changed", "SD:/controllers/x.lua", "write")
        if done then done(ok, why) end
      end)
      return true
    end
  end
  return nil, "it was taken out"
end

return M
