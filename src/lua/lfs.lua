-- lfs.lua: the LuaFileSystem API (https://lunarmodules.github.io/luafilesystem/)
-- on top of FatFs, so libraries written for lfs work unchanged. Paths look
-- like "SD:/performance". Implemented: dir, attributes, mkdir, rmdir.
-- os.remove and os.rename work through newlib already.
--
-- Additions to the lfs API: lfs.entries(path) iterates over names and their
-- attributes in one pass, and attribute tables have the FAT attribute bits
-- (attrib) and the 8.3 name (altname, "" if the same as the name);
-- lfs.each(path, fn [, pause]) calls fn(name, attributes) for each entry, and says if the card failed
-- (pause: called between the parts of a large folder);
-- lfs.mkdirs(path) makes a directory and those above it that are missing;
-- lfs.replace(tmp, path) puts the file tmp in place of path, or of none
-- (datafile.replace), so that a power cut leaves one or the other;
-- lfs.error_text(code) a FatFs error code's (FRESULT's) text.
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
for _, name in ipairs { "remove", "rename" } do
  local fn = retried(os[name])
  os[name] = function(path, ...)
    local why = card.refusal(path)
    if why then return nil, why, 13 end         -- (EACCES)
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

local M = {}

M.Some = 64                     -- a folder's entries read at once, if a pause is asked for (M.each)

local info = ffi.new("md_fileinfo")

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

-- A FatFs error code's text (as FRESULT: positive)
function M.error_text(code)
  return errors[code] or ("error " .. tostring(code))
end

local function result(code, path)       -- (1, or FatFs's error negated)
  if code == 1 then return true end
  code = -code
  return nil, ("%s: %s"):format(path, M.error_text(code)), code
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

-- lfs.attributes(path [, name]): a table, or one field of it, or nil, error
function M.attributes(path, name)
  local attrs
  if path:match("^%w+:/?$") or path == "/" then
    attrs = { mode = "directory", size = 0, modification = 0, access = 0, change = 0 }
  elseif native.md_fs_stat(path, info) ~= 0 then
    attrs = attributes_of(info)
  else
    return nil, ("cannot obtain information from file '%s'"):format(path)
  end
  if name then return attrs[name] end
  return attrs
end

function M.mkdir(path)
  local why = card.refusal(path)
  if why then return nil, why, 10 end
  return result(native.md_fs_mkdir(path), path)
end

-- FatFs removes empty directories with f_unlink
function M.rmdir(path)
  local why = card.refusal(path)
  if why then return nil, why, 10 end
  return result(native.md_fs_unlink(path), path)
end

function M.replace(tmp, path)
  local why = card.refusal(path)
  if why then return nil, why, 10 end
  return result(native.md_fs_replace(tmp, path), path)
end

-- lfs.mkdirs(path): path and the directories above it that are missing
-- ("SD:/a/b": SD:/a, then SD:/a/b); true, or nil and why
function M.mkdirs(path)
  local dir = path:match("^%w+:/?") or ""       -- (the drive is there)
  for part in path:sub(#dir + 1):gmatch("[^/]+") do
    dir = (dir == "" or dir:sub(-1) == "/") and dir .. part or dir .. "/" .. part
    if not M.attributes(dir) then
      local ok, err = M.mkdir(dir)
      if not ok then return nil, err end
    end
  end
  return true
end

return M
