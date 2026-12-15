-- live.lua: live coding over the network. Edit a user script on a
-- computer, send it to the SD card over FTP (any FTP client, or
-- tools/live.py, which also watches the file and shows the outcome), and
-- it runs at once.
--
-- C++ (the FTP server) tells Lua of each file written or deleted from
-- outside (md_fs_changed); M.poll, every main-loop pass, runs the hook
-- point file.changed (path, op) for each: op "write" or "delete", path
-- as "SD:/lua/scripts/arp.lua". Scripts may watch it too (a performance
-- or a wave table uploaded, say).
--
-- Unless lua.live_reload is off, a user script written to scripts.Dir
-- (SD:/lua/scripts/NAME.lua) is loaded, replacing the one of its name,
-- and one deleted is unloaded. A script that does not compile, or fails
-- as it loads, leaves the one running as it was; one whose handlers or
-- tasks fail in its first scripts.Probation seconds is undone (see
-- scripts.lua). Each outcome is logged (the console: serial, telnet) and
-- shown on the display for a moment; an error lights the fault LED.
--
--   live.enabled     lua.live_reload
--   live.Show        false: not on the display
--   live.last        the last reload: { name =, ok =, error = }
--   live.poll()      the main loop

local ffi = require "ffi"
local native = require "native"
local hooks = require "hooks"
local scripts = require "scripts"

local M = {}

M.enabled = true
M.Show = true
M.last = nil

local log = require("util").logger("live")

local Ops = { [string.byte("w")] = "write", [string.byte("d")] = "delete" }
local path = ffi.new("char[256]")

-- FatFs's "SD:lua/x.lua" as Lua writes paths: "SD:/lua/x.lua"
local function normal(p)
	return (p:gsub("^(%w+):/*", "%1:/"))
end
M.normal = normal

local function show(name, text)
	if not M.Show then return end
	pcall(function() require("menu").message(name, "Script", text) end)
end

-- The script a path names, if it is one of scripts.Dir's
local function script_of(p)
	local dir, file = p:match("^(.*)/([^/]+)$")
	if not dir or dir:lower() ~= scripts.Dir:lower() then return nil end
	local name = file:match("^(.+)%.[Ll][Uu][Aa]$")
	return name and scripts.valid_name(name) and name or nil
end

local function changed(p, op)
	if not M.enabled then return end
	local name = script_of(p)
	if not name then return end
	if op == "delete" then
		scripts.errors[name] = nil		-- (gone with its file)
		if scripts.is_loaded(name) then
			scripts.unload(name)
			show(name, "unloaded")
		end
		return
	end
	local ok, err = scripts.load_file(name)
	M.last = { name = name, ok = ok == true, error = not ok and tostring(err) or nil }
	if ok then
		show(name, "loaded")
	else
		log("%s: not loaded%s", name, scripts.is_loaded(name) and "; the previous version runs" or "")
		show(name, scripts.is_loaded(name) and "ERROR: kept" or "ERROR")
	end
end
M.changed = changed

function M.poll()
	local op = native.md_fs_changed(path, 256)
	while op ~= 0 do
		local p, kind = normal(ffi.string(path)), Ops[op]
		if kind then
			changed(p, kind)
			if hooks.lists["file.changed"] then hooks.run("file.changed", p, kind) end
		end
		op = native.md_fs_changed(path, 256)
	end
	scripts.poll()
end

function M.configure(cfg)
	M.enabled = cfg.lua.live_reload
end
require("config").on_change("lua.live_reload", M.configure)

return M
