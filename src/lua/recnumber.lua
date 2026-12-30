-- recnumber.lua: the highest number that a recording has in any session's folder (record.naming = "auto"), so
-- that the next counts on from there: files of two sessions copied into one folder keep their names apart.
--
--   recnumber.top(dir)      the highest NNNN of a recording (0001.wav, .mid, .lua) in the folder and in those in
--                           it, as far as is known; the first time it is asked, a look is begun. 0: none
--   recnumber.look(dir)     begins a look, unless there was one
--   recnumber.looking()     one goes on
--   recnumber.forget(volume)  the folders there are looked at anew when they are asked for (a drive that came, or went)
--   recnumber.of(name)      a recording's file's number, or nil
--
-- A card may have thousands of sessions, and a folder takes some ms to read. So a look is done
-- beside the main loop (files.lua), by jobs of M.SliceUs, with M.GapMs between them for other
-- jobs: nobody waits for it. A recording that starts meanwhile takes what is known so far; that
-- no file is written over is record.lua's look at the name itself.

local native = require "native"
local files = require "files"
local jobs = require "jobs"
local lfs = require "lfs"
local sched = require("sched").own
local util = require "util"
local log = util.logger("record")

local M = {}

M.SliceUs = 100000
M.GapMs = 20

local Extensions = { wav = true, mid = true, lua = true }
local looks = {}                -- [dir] = { top, folders = { name, ... } (nil: not listed yet), at }

function M.of(name)
  local prefix = require("record").Prefix       -- (it requires this module)
  if name:sub(1, #prefix) ~= prefix then return nil end
  local digits, ext = name:sub(#prefix + 1):match("^(%d+)%.(%a+)$")
  -- (longer: not one of ours; a double loses count. Its -end.lua has the number of its others)
  if digits and #digits <= 9 and Extensions[ext:lower()] then return tonumber(digits) end
end

-- One slice of a look: true once it is done
local function slice(dir, look)
  local step = jobs.pause("recordings")
  local till = tonumber(native.md_clock_us()) + M.SliceUs
  local function each(path, folders)
    -- (one that is not there, or not read to its end: what is known of it counts)
    local ok, why = lfs.each(path, function(name, attrs)
      if attrs.mode == "directory" then
        if folders then folders[#folders + 1] = name end
      else
        look.top = math.max(look.top, M.of(name) or 0)
      end
      step()
    end)
    if not ok then log("%s", why) end
  end
  if not look.folders then
    local folders = {}
    if not lfs.absent(dir) then each(dir, folders) end
    look.folders = folders
  end
  while look.folders[look.at] do
    if tonumber(native.md_clock_us()) > till then return false end
    each(dir .. "/" .. look.folders[look.at])
    look.at = look.at + 1
  end
  return true
end

local function go_on(dir, look)
  if looks[dir] ~= look then return end         -- (forgotten)
  jobs.add { kind = "recordings", where = "record", fn = function()
    look.done = files.beside(slice, dir, look)
    return true
  end, done = function()
    if look.done then look.folders = {} else sched.after(M.GapMs, go_on, dir, look) end
  end, failed = function() look.done = true end }
end

function M.look(dir)
  if looks[dir] then return end
  looks[dir] = { top = 0, at = 1 }
  sched.after(0, go_on, dir, looks[dir])        -- (not as the script's that may have asked)
end

function M.top(dir)
  M.look(dir)
  return looks[dir].top
end

function M.looking()
  for _, look in pairs(looks) do if not look.done then return true end end
  return false
end

function M.forget(volume)
  for dir in pairs(looks) do
    if dir:sub(1, #volume) == volume then looks[dir] = nil end
  end
end

return M
