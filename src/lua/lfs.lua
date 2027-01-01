-- lfs.lua: the LuaFileSystem API (https://lunarmodules.github.io/luafilesystem/)
-- on top of FatFs, so libraries written for lfs work unchanged. Paths look
-- like "SD:/performance". Implemented: dir, attributes, mkdir, rmdir.
-- os.remove and os.rename work through newlib already.
--
-- os.remove refuses a file over lfs.LargestRemove outside a job: freeing its room would hold the main loop, and the
-- notes, for seconds, and the Pi restarts after 15. jobs.remove_file does it beside the main loop.
--
-- Additions to the lfs API: lfs.entries(path) iterates over names and their
-- attributes in one pass, and attribute tables have the FAT attribute bits
-- (attrib) and the 8.3 name (altname, "" if the same as the name);
-- lfs.each(path, fn [, pause]) calls fn(name, attributes) for each entry, and says if the card failed
-- (pause: called between the parts of a large folder);
-- lfs.absent(path) whether there is nothing there for sure;
-- lfs.mkdirs(path) makes a directory and those above it that are missing;
-- lfs.replace(tmp, path) puts the file tmp in place of path, or of none
-- (datafile.replace), so that a power cut leaves one or the other;
-- lfs.error_text(code) a FatFs error code's (FRESULT's) text;
-- lfs.count_free(volume) has the free room of an exFAT drive counted (md_fs_free_kb then knows it), in a job;
-- lfs.read(path [, most]) and lfs.write(path, tmp, text): a whole file, within files.beside (datafile.lua's are for all).
-- lfs.copy(from, path, tmp): a file of any size, which is never whole in memory; there too.
--
-- Within files.beside (a job's), all of this but io's goes by a task, and the job yields meanwhile: files.lua.
--
-- A card can stall a write for a second: that is not Lua stuck. After each
-- file operation, here and through io and os (which this module wraps as
-- it loads: main.lua loads it first), the watchdog's time starts again
-- (lua.watchdog_stop is for code that computes too long), so a slow card
-- does not stop the code that writes, or code after it.
--
-- A script that forgot to close a file holds it until the garbage collector
-- finds it, and an idle MiniDexed makes hardly any: the file could not be
-- replaced (a save of it failed), and after 20 none opened. An open, rename
-- or remove refused for that (denied, too many open) collects the garbage
-- and tries once more.
--
-- There is no keyboard behind Lua's standard input: io.read(), io.lines()
-- and io.stdin (and loadfile, dofile without a name) say so, as a read of
-- it never came back. os.exit() is an error (it halted the Pi).
--
-- While the SD card is read-only (boot.mode: card.lua), what would write to it
-- here or through io and os fails with that as why, and a file opened to
-- write shows it on the display (C++ would refuse it anyway, as "permission
-- denied"). With the card in RAM (boot.sdram), a file that was left out (sdram.lua) cannot be
-- opened to read, and why says so.

local ffi = require "ffi"
local bit = require "bit"
local real = require "native"

local card = require "card"
local files = require "files"

local kick = real.md_watchdog_kick
local function after(...) kick() return ... end

-- The natives used here, each followed by a watchdog kick
local native = {}
for _, name in ipairs { "md_fs_dir_open", "md_fs_dir_next", "md_fs_dir_close",
      "md_fs_stat", "md_fs_mkdir", "md_fs_unlink", "md_fs_replace" } do
  local fn = real[name]
  native[name] = function(...) return after(fn(...)) end
end

-- fn(...), and again after a collection if it was refused for an open file
local OpenFile = { [13] = true, [23] = true, [24] = true }      -- (EACCES, ENFILE, EMFILE)
local function retried(fn)
  return function(...)
    local ok, err, code = fn(...)
    if not ok and OpenFile[code] then
      collectgarbage()
      ok, err, code = fn(...)
    end
    return ok, err, code
  end
end

-- io and os too
local M = {}
M.LargestRemove = 256e6         -- bytes (815 MB took 11 s, on a slow stick with small clusters)
local beside, size_of           -- (below)
for _, name in ipairs { "remove", "rename" } do
  local fn = retried(os[name])
  os[name] = function(path, ...)
    local why = card.refusal(path)
    if why then return nil, why, 13 end         -- (EACCES)
    if name == "remove" and files.is_beside() then return beside("remove", path) end
    if name == "remove" then
      local size = size_of(path)
      if size > M.LargestRemove then
        return nil, ("%s: %d MB, too large to delete at once: use jobs.remove_file"):format(path, size / 1e6), 27  -- (EFBIG)
      end
    end
    return after(fn(path, ...))
  end
end
do
  local open = retried(io.open)
  io.open = function(path, mode, ...)
    if mode and tostring(mode):find("[wa+]") then
      local why = card.refusal(path, true)
      if why then return nil, why, 13 end
    end
    local f, err, code = open(path, mode, ...)
    if f and card.in_ram() and card.on_card(path) and real.md_sdram_holds(path) == 0 then
      f:close()
      f, err, code = nil, ("not in RAM (boot.sdram): %s"):format(path), 5       -- (EIO)
    end
    kick()
    return f, err, code
  end
end
do
  local file, stdin = getmetatable(io.stdout).__index, io.stdin
  for _, name in ipairs { "write", "close", "flush", "seek" } do
    local fn = file[name]
    file[name] = function(...) return after(fn(...)) end
  end
  local NoInput = "no input here (standard input)"
  local function no_line() return nil end
  local read, lines, io_lines = file.read, file.lines, io.lines
  function file.read(f, ...)
    if f == stdin then return nil, NoInput end
    return after(read(f, ...))
  end
  function file.lines(f, ...)
    if f == stdin then return no_line end
    return lines(f, ...)
  end
  function io.read(...) return io.input():read(...) end
  function io.lines(path, ...)
    if path == nil then return io.input():lines() end
    return io_lines(path, ...)
  end
  for _, name in ipairs { "loadfile", "dofile" } do
    local fn = _G[name]
    _G[name] = function(path, ...)
      if path == nil then error(name .. ": no file named", 2) end
      return fn(path, ...)
    end
  end
  debug.debug = nil             -- (it reads it too)
  os.exit = function() error("os.exit: a script ends by returning", 2) end
end

M.Some = 64                     -- a folder's entries read at once, if a pause is asked for (M.each)

local info = ffi.new("md_fileinfo")

function size_of(path) return native.md_fs_stat(path, info) == 1 and info.size or 0 end

-- FatFs error codes (FRESULT), for error messages
local errors = {
  [1] = "disk error", [2] = "internal error", [3] = "drive not ready",
  [4] = "no such file", [5] = "no such path", [6] = "invalid name",
  [7] = "access denied", [8] = "already exists", [9] = "invalid object",
  [10] = "read-only", [11] = "invalid drive", [12] = "not enabled",
  [13] = "no file system", [15] = "timeout", [16] = "locked",
  [17] = "not enough memory", [18] = "too many open files",
  [19] = "invalid parameter",
}
if files.Full then errors[files.Full], errors[files.Large] = "no space left", "too large" end

-- A FatFs error code's text (as FRESULT: positive)
function M.error_text(code)
  return errors[code] or ("error " .. tostring(code))
end

local function result(code, path)       -- (1, or FatFs's error negated)
  if code == 1 then return true end
  code = -code
  return nil, ("%s: %s"):format(path, M.error_text(code)), code
end

-- By the task (files.lua): true, what was read, or nil, why, code. Refused for a file that is open: once more after
-- a collection, as above
local Open = { [7] = true, [16] = true, [18] = true }   -- (denied, locked, too many)
function beside(work, path, other, data, most)
  local code, got = files.ask(work, path, other, data, most)
  if Open[-code] then
    collectgarbage()
    code, got = files.ask(work, path, other, data, most)
  end
  if code == 1 then return true, got end
  local _, why = result(code, path)
  return nil, why, -code, got
end

-- FAT date and time to seconds since 1970 (local time, no time zone)
local function fat_time(date, time)
  local t = os.time {
    year = 1980 + bit.rshift(date, 9),
    month = bit.band(bit.rshift(date, 5), 15),
    day = bit.band(date, 31),
    hour = bit.rshift(time, 11),
    min = bit.band(bit.rshift(time, 5), 63),
    sec = bit.band(time, 31) * 2,
  }
  return t or 0
end

local function attributes_of(i)
  local dir = bit.band(i.attrib, 0x10) ~= 0
  local t = fat_time(i.date, i.time)
  return {
    mode = dir and "directory" or "file",
    size = dir and 0 or i.size,
    modification = t,
    access = t,
    change = t,
    permissions = bit.band(i.attrib, 1) ~= 0 and "r--r--r--" or "rw-rw-rw-",
    attrib = i.attrib,
    altname = ffi.string(i.altname),
  }
end

-- An iterator over a directory's entries, in directory order (no "." and
-- ".."): what(entry) for each; an error if it cannot be opened (level 2:
-- dir and entries tail-call this). The entries are read at once and the
-- directory closed: a loop left part way (break, an error) keeps no handle
-- (C++ has only a few). If the card fails part way, the loop has the entries
-- read until then, and an error at its end: that they are all there is would
-- not be true.
-- pause: called after every M.Some of them (a coroutine may yield in it)
local function iterate(path, what, pause)
  if files.is_beside() then
    local ok, got, code, part = beside("list", path)
    got = ok and got or part
    if not ok and got == "" then error(("cannot open directory %s"):format(path), 2) end
    local entry, size, at = ffi.new("md_fileinfo"), ffi.sizeof("md_fileinfo"), 0
    return function()
      if at + size <= #got then
        ffi.copy(entry, ffi.cast("const char *", got) + at, size)
        at = at + size
        return what(entry)
      end
      if not ok then error(("%s: not read to its end: %s"):format(path, M.error_text(code)), 0) end
    end
  end
  local handle = native.md_fs_dir_open(path)
  if handle < 0 then
    error(("cannot open directory %s"):format(path), 2)
  end
  local entry = ffi.new("md_fileinfo")
  local list = {}
  local r
  local ok, err = pcall(function()
    r = native.md_fs_dir_next(handle, entry)
    while r == 1 do
      list[#list + 1] = { what(entry) }
      if pause and #list % M.Some == 0 then pause() end
      r = native.md_fs_dir_next(handle, entry)
    end
  end)
  native.md_fs_dir_close(handle)
  if not ok then error(err, 0) end
  local i = 0
  return function()
    i = i + 1
    local e = list[i]
    if e then return e[1], e[2] end
    if r < 0 then error(("%s: not read to its end: %s"):format(path, M.error_text(-r)), 0) end
  end
end

-- lfs.dir(path): iterator over the names in a directory
function M.dir(path)
  return iterate(path, function(e) return ffi.string(e.name) end)
end

-- lfs.entries(path): iterator over name, attributes for each entry
function M.entries(path, pause)
  return iterate(path, function(e) return ffi.string(e.name), attributes_of(e) end, pause)
end

-- lfs.each(path, fn): fn(name, attributes) for each entry; true, or nil and
-- why: a card error, before or after some of them (or fn's own). pause: a large folder's
-- (thousands of files) entries read a part at a time: called between the parts
function M.each(path, fn, pause)
  local ok, err = pcall(function()
    for name, attrs in M.entries(path, pause) do fn(name, attrs) end
  end)
  if not ok then return nil, err end
  return true
end

-- What FatFs says of a path where there is nothing (no file, no path, a name no file has, no drive)
local None = { [4] = true, [5] = true, [6] = true, [11] = true, [12] = true }

-- lfs.attributes(path [, name]): a table, or one field of it, or nil, error and its code. Nil is also what a card
-- that cannot be read has: whoever writes where nothing is asks lfs.absent
function M.attributes(path, name)
  local attrs
  local code = 4
  if path:match("^%w+:/?$") or path == "/" then
    attrs = { mode = "directory", size = 0, modification = 0, access = 0, change = 0 }
  elseif files.is_beside() then
    local ok, got, bad = beside("stat", path)
    if ok then
      ffi.copy(info, got, ffi.sizeof(info))
      attrs = attributes_of(info)
    else
      code = bad
    end
  else
    local r = native.md_fs_stat(path, info)
    if r == 1 then attrs = attributes_of(info) elseif r < 0 then code = -r end
  end
  if attrs == nil then
    if None[code] then return nil, ("cannot obtain information from file '%s'"):format(path), 4 end
    return nil, ("%s: %s"):format(path, M.error_text(code)), code
  end
  if name then return attrs[name] end
  return attrs
end

-- lfs.absent(path): true if there is surely nothing of that name; false if there is, or if it is not known: then why
function M.absent(path)
  local attrs, why, code = M.attributes(path)
  if attrs then return false end
  if code == 4 then return true end
  return false, why
end

function M.mkdir(path)
  local why = card.refusal(path)
  if why then return nil, why, 10 end
  if files.is_beside() then return beside("mkdir", path) end
  return result(native.md_fs_mkdir(path), path)
end

-- FatFs removes empty directories with f_unlink
function M.rmdir(path)
  local why = card.refusal(path)
  if why then return nil, why, 10 end
  return result(native.md_fs_unlink(path), path)
end

function M.count_free(volume)
  if not files.is_beside() then return nil, "only in a job" end
  return beside("space", volume)
end

function M.replace(tmp, path)
  local why = card.refusal(path)
  if why then return nil, why, 10 end
  if files.is_beside() then return beside("replace", path, tmp) end
  return result(native.md_fs_replace(tmp, path), path)
end

M.Largest = 16000000            -- bytes: more than this no text in memory has (the heap's largest block)

function M.read(path, most)
  if card.in_ram() and card.on_card(path) and real.md_sdram_holds(path) == 0 then
    return nil, ("not in RAM (boot.sdram): %s"):format(path), 5
  end
  local ok, got, code = beside("read", path, nil, nil, math.min(most or M.Largest, M.Largest))
  if not ok then return nil, got, code end
  return got
end

function M.write(path, tmp, text)
  local why = card.refusal(path, true)
  if why then return nil, why, 10 end
  return beside("write", path, tmp, text)
end

function M.copy(from, path, tmp)
  local why = card.refusal(path, true)
  if why then return nil, why, 10 end
  return beside("copy", path, tmp, from)
end

-- lfs.mkdirs(path): path and the directories above it that are missing
-- ("SD:/a/b": SD:/a, then SD:/a/b); true, or nil and why
function M.mkdirs(path)
  local dir = path:match("^%w+:/?") or ""       -- (the drive is there)
  for part in path:sub(#dir + 1):gmatch("[^/]+") do
    dir = (dir == "" or dir:sub(-1) == "/") and dir .. part or dir .. "/" .. part
    if M.absent(dir) then
      local ok, err = M.mkdir(dir)
      if not ok then return nil, err end
    end
  end
  return true
end

return M
