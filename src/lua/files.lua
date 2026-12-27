-- files.lua: what a job wants of the card, done beside the main loop.
--
-- A card pauses now and then, for 0.1 s or over 2, in any write. Lua that writes for itself waits for it, and the
-- notes with it. Within a job (jobs.lua) the work can go to a task of C++'s (lua_support/fileapi.cpp), and the job
-- yields until it is done.
--
--   files.beside(fn, ...)     fn(...), in which lfs and datafile do so: they return what they always do, but the
--                             job yields within them ("card"), so what fn relies on may be other after each. A
--                             script's hook that fn comes to run has its files at once, as ever. Outside a
--                             coroutine just fn(...)
--   files.is_beside()         whether that is so here
--   files.ask(work, path, other, data, most)   one piece of work, by its name in native.constants.files:
--                             1, or FatFs's error negated, or -files.Full, -files.Large; and what was read (a
--                             text; of a folder, md_fileinfo's one after another)
--
-- One at a time: the jobs are done one after another, and nobody else asks. Scripts' own files (io, lfs) are read
-- and written at once, as ever.
--
-- Who goes on with a job without leaving the main loop's pass (the start, a test) gets no turn for the task: then the
-- work is waited for.

local ffi = require "ffi"
local hooks = require "hooks"
local native = require "native"

local M = {}

-- (none: the natives of a test or a tool, where fn has its files at once)
local Works = type(native.constants) == "table" and native.constants.files
if type(Works) ~= "table" then Works = {} end
M.Full, M.Large = Works.Full, Works.Large

-- [coroutine] = in beside, as whose (hooks.current; false: MiniDexed's own)
local within = setmetatable({}, { __mode = "k" })
local running, yield = coroutine.running, coroutine.yield

function M.is_beside()
  local co = running()
  return co ~= nil and within[co] == (hooks.current or false)
end

local function out(co, ok, ...)
  within[co] = nil
  if not ok then error((...), 0) end
  return ...
end

function M.beside(fn, ...)
  local co = running()
  if not co or within[co] ~= nil or not Works.write then return fn(...) end
  within[co] = hooks.current or false
  return out(co, pcall(fn, ...))
end

-- Until the function gives something but 0
local function wait(result, ...)
  while true do
    local r = result(...)
    if r ~= 0 then return r end
    local pass = native.md_loop_pass()
    yield "card"
    if native.md_loop_pass() == pass then native.md_file_finish() end
  end
end

function M.ask(work, path, other, data, most)
  local begun = wait(native.md_file_ask, Works[work], path, other, data, data and #data or most or 0)
  if begun < 0 then return begun end
  local r = wait(native.md_file_result)
  local size = native.md_file_size()
  local got = size > 0 and work ~= "write" and ffi.string(native.md_file_data(), size) or ""
  native.md_file_drop()
  return r, got
end

return M
