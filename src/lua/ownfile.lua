-- ownfile.lua: the files that MiniDexed writes as it is played and that people edit too: what MIDI learn
-- learnt (learn.lua), the venue EQ (venue.lua), the box as it was left (asleft.lua).
--
--   ownfile.load(path [, again])   the table in it, or in what save has still to write; nil if there is no such file; nil and why if there is one
--                              that cannot be read, or is not Lua. again(): what loads it anew, as one comes over FTP
--   ownfile.keep(path)         something in it was left out (an entry that is wrong)
--   ownfile.save(path, text)   writes it whole, in steps (jobs.lua: 20 ms at once held up notes that
--                              were played meanwhile). One that fails is a Problem, and is kept for again
--   ownfile.again([now])       saves again what failed M.RetryMs ago, or more (twice as long after each
--                              failure; now: all). asleft.lua asks, as nothing sounds and before a reboot
--   ownfile.write(path, text)  the same at once, for who has to say what came of it: true, or nil and why
--
-- A bracket left out by hand must not cost the rest of the file: one that load could not read, or with
-- something left out, is not written over by the next save, but put aside first, as PATH.bad (PATH.bad2 ...
-- if there are some), and the user told. So is one that came over FTP since it was loaded, if it is not loaded anew:
-- the next save would lose all that is in it.

local datafile = require "datafile"
local fault = require "fault"
local files = require "files"
local hooks = require "hooks"
local jobs = require "jobs"
local lfs = require "lfs"
local sched = require "sched"

local M = {}

M.RetryMs = 60000

local aside = {}                -- [path] = why it is to be put aside before it is written
local loaded = {}               -- [path] = its again, or false

function M.keep(path) aside[path] = "it had a mistake" end

local waiting = {}              -- [path] = the text to be written, once its job begins
local failed = {}               -- [path] = { text, wait (ms), at (us: when it is due again) }
local writing = {}              -- [path] = the text that a job writes now

function M.load(path, again)
  -- (what is given to save and is not on the card yet: a script that is loaded again at once has its settings)
  local later = waiting[path] or writing[path] or failed[path] and failed[path].text
  if later then
    loaded[path] = again or false
    return (datafile.run(later, path, {}))
  end
  aside[path], loaded[path] = nil, again or false
  local text, why = datafile.read(path)
  if not text then
    if lfs.absent(path) then return nil end
    text, why = datafile.read(path)     -- (it is there, or the card does not say: once more)
  end
  local t
  if text then t, why = datafile.run(text, path, {}) end
  if type(t) == "table" then return t end
  M.keep(path)
  return nil, why or "cannot be read"
end

-- The name that a file is to be put aside by, one that no other has: PATH.bad, PATH.bad2 ...; or nil and why
function M.bad_name(path)
  local to, n = path .. ".bad", 1
  while true do
    local free, unread = lfs.absent(to)
    if free then return to end
    if unread then return nil, "not written, as it could not be put aside: " .. unread end
    n = n + 1
    to = path .. ".bad" .. n
  end
end

local function put_aside(path)
  if aside[path] and not lfs.absent(path) then
    local to, unread = M.bad_name(path)
    if not to then return nil, unread end
    local ok, why = lfs.replace(path, to)
    if not ok then return nil, "not written, as it could not be put aside: " .. tostring(why) end
    fault.warn(path:match("[^/]*$"), aside[path] .. ": kept as " .. to:match("[^/]*$") .. ", and a new one begun")
  end
  aside[path] = nil
  return true
end

function M.write(path, text)
  local ok, why = put_aside(path)
  if not ok then return nil, why end
  return datafile.write(path, text)
end

-- STEPS: 1 (one with a mistake) put aside as PATH.bad, 2 the new one written; cut after 1: none, and PATH.bad has it all; retry: from 2
-- CRITICAL (transaction): what was learnt is lost behind a mistake in its file; held by: put aside as .bad first; a write that failed is asked for again
function M.save(path, text)
  local asked, last = waiting[path], failed[path]
  waiting[path], failed[path] = text, nil
  if asked then return end              -- (the job that waits writes this one)
  hooks.as(false, jobs.write_file, path, function()
    text, waiting[path] = waiting[path], nil
    writing[path] = text
    local ok, why = files.beside(put_aside, path)
    if not ok then return nil, why end
    return text
  end, function(ok)
    writing[path] = nil
    if ok or waiting[path] then return end      -- (a later one comes)
    local wait = last and last.wait * 2 or M.RetryMs
    failed[path] = { text = text, wait = wait, at = sched.now() + wait * 1000 }
  end)
end

function M.again(now)
  for path, f in pairs(failed) do
    if now or sched.now() >= f.at then M.save(path, f.text) end
  end
end

hooks.on("file.changed", function(path, op)
  if op ~= "write" then return end
  for own, again in pairs(loaded) do
    if own:lower() == path:lower() then         -- (FAT's names)
      failed[own], writing[own] = nil, nil
      aside[own] = "another was sent"           -- (a save that waits puts it aside too)
      if again and not waiting[own] then again() end
      return
    end
  end
end, { name = "ownfile", owner = false })

return M
