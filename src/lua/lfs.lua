-- lfs.lua: the LuaFileSystem API (https://lunarmodules.github.io/luafilesystem/)
-- on top of FatFs, so libraries written for lfs work unchanged. Paths look
-- like "SD:/performance". Implemented: dir, attributes, mkdir, rmdir.
-- os.remove and os.rename work through newlib already.
--
-- Additions to the lfs API: lfs.entries(path) iterates over names and their
-- attributes in one pass, and attribute tables have the FAT attribute bits
-- (attrib) and the 8.3 name (altname, "" if the same as the name).

local ffi = require "ffi"
-- the natives, each followed by a watchdog kick: a card can stall for a
-- second, which is not Lua stuck (main.lua does the same for io)
local native
do
	local N = require "native"
	local kick = N.md_watchdog_kick
	local function after(...) kick() return ... end
	native = setmetatable({}, { __index = function(t, k)
		local fn = N[k]
		local wrapped = function(...) return after(fn(...)) end
		rawset(t, k, wrapped)
		return wrapped
	end })
end
local bit = require "bit"

local M = {}

local info = ffi.new("md_fileinfo")

-- FatFs error codes (FRESULT), for error messages
local errors = {
	[1] = "disk error", [2] = "internal error", [3] = "drive not ready",
	[4] = "no such file", [5] = "no such path", [6] = "invalid name",
	[7] = "access denied", [8] = "already exists", [9] = "invalid object",
	[10] = "write protected", [11] = "invalid drive", [12] = "not enabled",
	[13] = "no file system", [15] = "timeout", [16] = "locked",
	[17] = "not enough memory", [18] = "too many open files",
	[19] = "invalid parameter",
}

local function result(code, path)
	if code == 0 then return true end
	return nil, ("%s: %s"):format(path, errors[code] or ("error " .. code)), code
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
		size = dir and 0 or tonumber(i.size),
		modification = t,
		access = t,
		change = t,
		permissions = bit.band(i.attrib, 1) ~= 0 and "r--r--r--" or "rw-rw-rw-",
		attrib = i.attrib,
		altname = ffi.string(i.altname),
	}
end

-- lfs.dir(path): iterator over the names in a directory (without "." and "..")
function M.dir(path)
	local handle = native.md_fs_dir_open(path)
	if handle < 0 then
		error(("cannot open directory %s"):format(path), 2)
	end
	local entry = ffi.new("md_fileinfo")
	local function next_name()
		if handle >= 0 and native.md_fs_dir_next(handle, entry) ~= 0 then
			return ffi.string(entry.name)
		end
		if handle >= 0 then
			native.md_fs_dir_close(handle)
			handle = -1
		end
		return nil
	end
	return next_name
end

-- lfs.entries(path): iterator over name, attributes for each entry of a
-- directory, in directory order (no "." and ".."); error if it cannot be
-- opened
function M.entries(path)
	local handle = native.md_fs_dir_open(path)
	if handle < 0 then
		error(("cannot open directory %s"):format(path), 2)
	end
	local entry = ffi.new("md_fileinfo")
	return function()
		if handle >= 0 and native.md_fs_dir_next(handle, entry) ~= 0 then
			return ffi.string(entry.name), attributes_of(entry)
		end
		if handle >= 0 then
			native.md_fs_dir_close(handle)
			handle = -1
		end
		return nil
	end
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
	return result(native.md_fs_mkdir(path), path)
end

-- FatFs removes empty directories with f_unlink
function M.rmdir(path)
	return result(native.md_fs_unlink(path), path)
end

return M
