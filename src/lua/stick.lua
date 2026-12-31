-- stick.lua: a USB drive with sounds on it, in the card's own folders. Plugged in, they are there at once, and are
-- played from it, with nothing copied; taken out, they are gone and the card is as it was:
--
--   performance/NNN_Name/   its banks come after the card's, from number 129 on, so that a program change to one of the card's is what
--                           it was (performance.lua)
--   sysex/                  every .syx and zip in it, in the Library, in a folder with the drive's name (library.lua)
--   controllers/            its controller files, after the card's for the same device (controllers.lua)
--   lua/library/            its scripts, for the performances that name them: only once somebody has said yes (a script can do
--                           anything here). Asked for each drive each time it is plugged in
--   soundfonts/, tuning/    by Install alone
--
--   stick.drives()          those plugged in that have any of it: { { root = "USB:", title = "GIG" }, ... }
--   stick.dirs(folder)      { { path = "USB:/controllers", title = }, ... }: that folder of each that has it
--   stick.files(folder, suffix, what [, card])   the files of a kind in that folder of the card, then of each drive: { { name = "keys.lua" (its
--                           path in the folder), path = "SD:/controllers/keys.lua", root = the drive's, or nil }, ... }; again: the card, or a drive
--                           before, has one of that name. Scripts of a drive only once they may run. what: filelist.read's; card: the card's
--                           folder, if it is another
--   stick.allow(root, yes)  its scripts may run; stick.allowed(root)
--   stick.script(name)      a script of that name on one: its path and source; nil and why, if it may not run; nil
--   stick.install(root [, done])   copies it to the card, in the background, over nothing that is there. done(ok, why, said):
--                           "12 copied, 3 there"
--
-- Install: a performance bank goes into the card's of the same name, or in its own number, or the first that is free; sysex
-- goes to sysex/library/DRIVE; scripts only if they may run. A file above M.Largest is left out, and said.

local fault = require "fault"
local files = require "files"
local hooks = require "hooks"
local jobs = require "jobs"
local lfs = require "lfs"
local storage = require "storage"

local M = {}

M.Largest = 8000000             -- bytes: a file is in memory while it is copied
M.Folders = { "performance", "sysex", "controllers", "lua/library", "soundfonts", "tuning" }

local allowed = {}              -- [root] = true
local found                     -- drives(), until a drive comes or goes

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

local function copy(from, to, size, count)
  if not beside(lfs.absent, to) then
    count.there = count.there + 1
  elseif size > M.Largest then
    count.large = count.large + 1
    fault.warn("install", ("%s: too large to copy here (%d MB): copy it on a computer"):format(from, size / 1e6))
  else
    local text, why = beside(lfs.read, from)
    local ok
    if text then ok, why = beside(lfs.write, to, to .. ".md-tmp", text) end
    if not ok then return nil, tostring(why) end
    count.copied = count.copied + 1
  end
  coroutine.yield("install")
  return true
end

-- A folder and those in it: every file whose name fits ("%.lua$")
local function copy_dir(from, to, fits, count, depth)
  local list = {}
  local ok, why = beside(lfs.each, from, function(name, a)
    if name:sub(1, 1) ~= "." and (a.attrib or 0) % 8 < 2 then list[#list + 1] = { name, a.mode, a.size or 0 } end
  end)
  if not ok then return nil, why end
  local made = false
  for _, x in ipairs(list) do
    local name, mode, size = unpack(x)
    if mode == "directory" then
      if depth < 8 then
        ok, why = copy_dir(from .. "/" .. name, to .. "/" .. name, fits, count, depth + 1)
        if not ok then return nil, why end
      end
    elseif name:lower():match(fits) then
      if not made then
        ok, why = beside(lfs.mkdirs, to)
        if not ok and beside(lfs.absent, to) then return nil, why end
        made = true
      end
      ok, why = copy(from .. "/" .. name, to .. "/" .. name, size, count)
      if not ok then return nil, why end
    end
  end
  return true
end

-- The card's folder for a bank of performances: the one of its name; its own number; the first free one
local function bank_for(banks, number, title)
  for n, name in pairs(banks.names) do
    if n <= 128 and name:lower() == title:lower() then return banks.dirs[n] end
  end
  if number < 1 or number > 128 or banks.names[number] then
    number = nil
    for n = 1, 128 do if not banks.names[n] then number = n break end end
  end
  if not number then return nil, "every bank of the card is taken" end
  local dir = ("%03d_%s"):format(number, title)
  banks.names[number], banks.dirs[number] = title, dir
  return dir
end

local function install(d)
  local count, perf = { copied = 0, there = 0, large = 0 }, require "perffile"
  local ok, why = true, nil
  local from = d.root .. "/performance"
  if lfs.attributes(from, "mode") == "directory" then
    local banks = beside(perf.list_banks, function() end) or { names = {}, dirs = {} }
    local list = {}
    ok, why = beside(lfs.each, from, function(name, a)
      local number, title = name:match("^(%d+)_(.+)$")
      if a.mode == "directory" and number then list[#list + 1] = { name, tonumber(number), title } end
    end)
    if not ok then return nil, why end
    table.sort(list, function(a, b) return a[1] < b[1] end)
    for _, b in ipairs(list) do
      local dir
      dir, why = bank_for(banks, b[2], b[3])
      if not dir then return nil, why end
      ok, why = copy_dir(from .. "/" .. b[1], perf.Dir .. "/" .. dir, "%.lua$", count, 7)
      if not ok then return nil, why end
    end
  end
  local safe = d.title:gsub("[^%w%-_ ]", "_")
  for _, x in ipairs { { "sysex", "SD:/sysex/library/" .. safe, "%.[sz][yi][xp]$" }, { "sysex", "SD:/sysex/library/" .. safe, "%.ops%.lua$" },
                       { "controllers", "SD:/controllers", "%.lua$" }, { "soundfonts", "SD:/soundfonts", "%.sf2$" },
                       { "tuning", "SD:/tuning", "%.[sk][cb][lm]$" },
                       allowed[d.root] and { "lua/library", "SD:/lua/library", "%.lua$" } or nil } do
    if lfs.attributes(d.root .. "/" .. x[1], "mode") == "directory" then
      ok, why = copy_dir(d.root .. "/" .. x[1], x[2], x[3], count, 1)
      if not ok then return nil, why end
    end
  end
  return true, ("%d copied, %d there"):format(count.copied, count.there) .. (count.large > 0 and (", %d too large"):format(count.large) or "")
end

function M.install(root, done)
  for _, d in ipairs(M.drives()) do
    if d.root == root then
      jobs.add { kind = "install", where = "install", done = function(ok, why)
        -- (what is listed is read again: the card's banks and files are others now)
        hooks.run("file.changed", "SD:/performance/", "write")
        hooks.run("file.changed", "SD:/sysex/library/", "write")
        hooks.run("file.changed", "SD:/controllers/x.lua", "write")
        if done then done(ok, why) end
      end, fn = function()
        storage.hold(root, true)
        local ran, ok, why = pcall(install, d)
        storage.hold(root, false)
        if not ran then return nil, tostring(ok) end
        return ok, why
      end }
      return true
    end
  end
  return nil, "no such drive"
end

return M
