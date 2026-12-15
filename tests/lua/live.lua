-- Test of live coding (lua/live.lua): files the FTP server announces
-- (md_fs_note, as src/net/ftpworker.cpp calls it; QEMU's network does not
-- receive, so the test announces them itself), and the safe replacement
-- of a script (lua/scripts.lua): a version that does not compile, fails as
-- it loads, or fails soon after leaves the one before running. Run with the
-- console command "test live".
--
-- Each check logs a line only if it fails; the hash covers every check's
-- name and result, so it changes if any check does.

local native = require "native"
local hooks = require "hooks"
local scripts = require "scripts"
local live = require "live"
local hash = require "tests.hash"

local M = {}

local W, D = string.byte("w"), string.byte("d")

function M.run(log)
	local h = hash.new()
	local count, failed = 0, 0
	local function check(name, got, want)
		count = count + 1
		local ok = got == want
		if not ok then
			failed = failed + 1
			log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
		end
		h:add(name):add(tostring(got))
	end

	local saved_dir, saved_show, saved_enabled = scripts.Dir, live.Show, live.enabled
	local saved_probation = scripts.Probation
	scripts.Dir, live.Show, live.enabled = "SD:/lua/testlive", false, true
	hooks.point("t.live")

	-- A script sent: written to the card, then announced as FatFs names it
	local function send(source, name)
		name = name or "t_live"
		assert(scripts.store(name, source))
		native.md_fs_note(W, "SD:lua/testlive/" .. name .. ".lua")
		live.poll()
	end
	local function version(v, extra)
		return ([[
			test_log[#test_log + 1] = "load %s"
			require("hooks").on("t.live", function() %s return "%s" end)
		]]):format(v, extra or "", v)
	end
	_G.test_log = {}

	-- 1. Sent, then sent again: loaded, then replaced
	send(version("v1"))
	check("loaded", hooks.run("t.live"), "v1")
	check("last ok", live.last and live.last.ok, true)
	send(version("v2"))
	check("replaced", hooks.run("t.live"), "v2")
	check("one handler", #hooks.lists["t.live"], 1)

	-- 2. One that does not compile: the one running is left as it was
	test_log = {}
	send("this is not Lua")
	check("syntax error: still running", hooks.run("t.live"), "v2")
	check("syntax error: not unloaded", table.concat(test_log, " "), "")
	check("syntax error: last", live.last and live.last.ok, false)
	check("syntax error: kept", scripts.errors.t_live ~= nil, true)

	-- 3. One that fails as it loads: the one before is loaded again
	send(version("v3") .. " error('v3 fails')")
	check("load error: the one before again", hooks.run("t.live"), "v2")
	check("load error: ran again", table.concat(test_log, " "), "load v3 load v2")
	check("load error: one handler", #hooks.lists["t.live"], 1)
	check("load error: kept", (scripts.errors.t_live or ""):find("v3 fails", 1, true) ~= nil, true)

	-- 4. One whose handler fails soon after: undone at the next poll
	test_log = {}
	send(version("v4", "error('v4 handler')"))
	check("loads", scripts.is_loaded("t_live"), true)
	check("no error kept once loaded", scripts.errors.t_live, nil)
	check("handler fails", hooks.run("t.live"), nil)
	live.poll()
	check("undone", hooks.run("t.live"), "v2")
	check("undone: ran again", table.concat(test_log, " "), "load v4 load v2")
	check("undone: kept", (scripts.errors.t_live or ""):find("v4 handler", 1, true) ~= nil, true)
	-- ... once: the one brought back has no one before it to go back to
	check("no previous after undo", scripts.loaded.t_live.previous, nil)

	-- ... but not once its time is up
	scripts.Probation = 0
	send(version("v5", "error('v5 handler')"))
	check("late failure", hooks.run("t.live"), nil)
	live.poll()
	check("late failure: stays", scripts.is_loaded("t_live"), true)
	check("late failure: handler gone", hooks.lists["t.live"], nil)
	scripts.Probation = saved_probation

	-- 5. Deleted: unloaded. A rename (FTP RNFR/RNTO) is a delete and a write.
	send(version("v6"))
	native.md_fs_note(D, "SD:lua/testlive/t_live.lua")
	live.poll()
	check("delete unloads", scripts.is_loaded("t_live"), false)
	assert(scripts.store("t_live", version("v7")))
	native.md_fs_note(D, "SD:lua/testlive/t_tmp.lua")
	native.md_fs_note(W, "SD:/LUA/TESTLIVE/t_live.LUA")	-- any case
	live.poll()
	check("rename loads", hooks.run("t.live"), "v7")

	-- 6. Other files: not scripts, but on the hook point
	local seen = {}
	hooks.on("file.changed", function(p, op) seen[#seen + 1] = op .. " " .. p end,
		 { owner = "t", name = "watch" })
	native.md_fs_note(W, "SD:performance/x.lua")
	native.md_fs_note(W, "SD:lua/testlive/sub/t_live.lua")	-- not in the directory
	native.md_fs_note(W, "SD:lua/testlive/notes.txt")
	native.md_fs_note(string.byte("?"), "SD:lua/testlive/t_live.lua")	-- no such op
	live.poll()
	check("hook sees them", table.concat(seen, ","),
	      "write SD:/performance/x.lua,write SD:/lua/testlive/sub/t_live.lua,write SD:/lua/testlive/notes.txt")
	check("not reloaded", table.concat(test_log, " "), "load v4 load v2 load v5 load v6 load v7")

	-- ... the queue keeps the last 16; a path too long to keep is not queued
	seen = {}
	for i = 1, 20 do native.md_fs_note(W, "SD:f" .. i) end
	native.md_fs_note(W, "SD:" .. ("x"):rep(200))
	live.poll()
	check("queue keeps 16", #seen, 16)
	check("the last ones", seen[1] .. " " .. seen[16], "write SD:/f5 write SD:/f20")

	-- 7. lua.live_reload off: the hook still runs, nothing reloads
	live.enabled = false
	seen = {}
	send(version("v8"))
	check("off: not reloaded", hooks.run("t.live"), "v7")
	check("off: hook runs", #seen, 1)
	live.enabled = true
	hooks.remove_owner("t")

	-- Clean up
	scripts.unload("t_live")
	scripts.delete("t_live")
	scripts.errors.t_live = nil
	scripts.Dir, live.Show, live.enabled = saved_dir, saved_show, saved_enabled
	_G.test_log = nil

	log(("%d checks, %d failed"):format(count, failed))
	log("hash " .. h:hex())
	return failed == 0
end

return M
