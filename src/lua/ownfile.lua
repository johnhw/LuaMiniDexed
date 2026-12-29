-- ownfile.lua: the files that MiniDexed writes as it is played and that people edit too: what MIDI learn
-- learnt (learn.lua), the venue EQ (venue.lua), the box as it was left (asleft.lua).
--
--   ownfile.load(path)         the table in it; nil if there is no such file; nil and why if there is one
--                              that cannot be read, or is not Lua
--   ownfile.keep(path)         something in it was left out (an entry that is wrong)
--   ownfile.save(path, text)   writes it whole, in steps (jobs.lua: 20 ms at once held up notes that
--                              were played meanwhile). One that fails is a Problem
--   ownfile.write(path, text)  the same at once, for who has to say what came of it: true, or nil and why
--
-- A bracket left out by hand must not cost the rest of the file: one that load could not read, or with
-- something left out, is not written over by the next save, but put aside first, as PATH.bad (PATH.bad2 ...
-- if there are some), and the user told.

local datafile = require "datafile"
local fault = require "fault"
local hooks = require "hooks"
local jobs = require "jobs"
local lfs = require "lfs"

local M = {}

local aside = {}                -- [path] = true: to be put aside before it is written

function M.keep(path) aside[path] = true end

function M.load(path)
  aside[path] = nil
  local text, why = datafile.read(path)
  if not text then
    if not lfs.attributes(path) then return nil end
    text, why = datafile.read(path)     -- (it is there: once more)
  end
  local t
  if text then t, why = datafile.run(text, path, {}) end
  if type(t) == "table" then return t end
  M.keep(path)
  return nil, why or "cannot be read"
end

local waiting = {}              -- [path] = the text to be written, once its job begins

local function put_aside(path)
  if aside[path] and lfs.attributes(path) then
    local to, n = path .. ".bad", 1
    while lfs.attributes(to) do n = n + 1 to = path .. ".bad" .. n end
    local ok, why = lfs.replace(path, to)
    if not ok then return nil, "not written, as it could not be put aside: " .. tostring(why) end
    fault.warn(path:match("[^/]*$"), "it had a mistake: kept as " .. to:match("[^/]*$") .. ", and a new one begun")
  end
  aside[path] = nil
  return true
end

function M.write(path, text)
  local ok, why = put_aside(path)
  if not ok then return nil, why end
  return datafile.write(path, text)
end

function M.save(path, text)
  local asked = waiting[path]
  waiting[path] = text
  if asked then return end              -- (the job that waits writes this one)
  hooks.as(false, jobs.write_file, path, function()
    local latest = waiting[path]
    waiting[path] = nil
    local ok, why = put_aside(path)
    if not ok then return nil, why end
    return latest
  end)
end

return M
