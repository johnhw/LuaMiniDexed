-- Test of live coding (lua/live.lua): files the FTP server announces
-- (md_fs_note, as src/net/ftpworker.cpp calls it; QEMU's network does not
-- receive, so the test announces them itself), and the safe replacement
-- of a script (lua/scripts.lua): a version that does not compile, fails as
-- it loads, or fails soon after leaves the one before running. Run with the
-- console command "test live".
--
-- Each check logs a line only if it fails; the hash covers every check's
-- name and result, so it changes if any check does.
-- lualint: globals test_log (its scripts set them)

local native = require "native"
local hooks = require "hooks"
local scripts = require "scripts"
local live = require "live"
local tempo = require "tempo"
local datafile = require "datafile"
local lfs = require "lfs"

local M = {}

local W, D = string.byte("w"), string.byte("d")

function M.run(log)
  local check = require("tests.check").new(log)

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

  -- 4. One whose handler fails soon after: undone at the next poll (main.tasks)
  test_log = {}
  send(version("v4", "error('v4 handler')"))
  check("loads", scripts.is_loaded("t_live"), true)
  check("no error kept once loaded", scripts.errors.t_live, nil)
  check("handler fails", hooks.run("t.live"), nil)
  scripts.poll()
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
  native.md_fs_note(W, "SD:/LUA/TESTLIVE/t_live.LUA")   -- any case
  live.poll()
  check("rename loads", hooks.run("t.live"), "v7")

  -- 6. Other files: not scripts, but on the hook point
  local seen = {}
  hooks.on("file.changed", function(p, op) seen[#seen + 1] = op .. " " .. p end,
     { owner = "t", name = "watch" })
  native.md_fs_note(W, "SD:performance/x.lua")
  native.md_fs_note(W, "SD:lua/testlive/sub/t_live.lua")        -- not in the directory
  native.md_fs_note(W, "SD:lua/testlive/notes.txt")
  native.md_fs_note(string.byte("?"), "SD:lua/testlive/t_live.lua")     -- no such op
  live.poll()
  check("hook sees them", table.concat(seen, ","),
        "write SD:/performance/x.lua,write SD:/lua/testlive/sub/t_live.lua,write SD:/lua/testlive/notes.txt")
  check("not reloaded", table.concat(test_log, " "), "load v4 load v2 load v5 load v6 load v7")

  -- ... the queue keeps the last 16; a path too long to keep is not queued
  seen = {}
  for i = 1, 20 do native.md_fs_note(W, "SD:f" .. i) end
  native.md_fs_note(W, "SD:" .. ("x"):rep(600))
  live.poll()
  check("queue keeps 16", #seen, 16)
  check("the last ones", seen[1] .. " " .. seen[16], "write SD:/f5 write SD:/f20")

  -- 6b. The card's names ignore case: "T_LIVE.LUA" written over t_live.lua
  -- replaces "t_live" (not a second copy), and deleting it by another case
  -- unloads "t_live"
  assert(scripts.store("t_live", version("c1")))
  native.md_fs_note(W, "SD:lua/testlive/T_LIVE.LUA")
  live.poll()
  check("case: replaced", hooks.run("t.live"), "c1")
  check("case: one copy", scripts.known("T_LIVE"), "t_live")
  check("case: one handler", #hooks.lists["t.live"], 1)
  native.md_fs_note(D, "SD:lua/testlive/T_Live.lua")
  live.poll()
  check("case: delete unloads", scripts.is_loaded("t_live"), false)
  send(version("v7"))

  -- 7. lua.live_reload off: the hook still runs, nothing reloads
  live.enabled = false
  seen = {}
  send(version("v8"))
  check("off: not reloaded", hooks.run("t.live"), "v7")
  check("off: hook runs", #seen, 1)
  live.enabled = true
  hooks.remove_owner("t")

  -- 8. In time: a reload waits for the bar line, on a tempo of the
  -- test's own (120 bpm: a beat is 0.5 s of its clock)
  local now = 0
  local t = tempo.new(function() return now end)
  local saved_tempo = {}
  for _, k in ipairs { "beat", "at", "after", "cancel", "source", "moving" } do
    saved_tempo[k] = tempo[k]
    tempo[k] = function(...) return t[k](t, ...) end
  end
  local function at_beat(b) now = b * 0.5e6; t:run() end
  check("sync", live.sync(4), 4)
  at_beat(1)
  send(version("v8"))
  check("sync: waits", hooks.run("t.live"), "v7")
  check("sync: for the bar", live.pending.t_live and live.pending.t_live.beat, 4)
  at_beat(2)
  send(version("v9"))                   -- a newer one takes its place
  at_beat(3.9)
  check("sync: not yet", hooks.run("t.live"), "v7")
  at_beat(3.97)                         -- (it loads M.Lead before the bar line)
  check("sync: at the bar", hooks.run("t.live"), "v9")
  check("sync: one waiting at a time", table.concat(test_log, " "):find("load v8", 1, true), nil)
  check("sync: none waiting", next(live.pending), nil)
  at_beat(4.5)
  send("this is not Lua")                       -- an error: at once, nothing waits
  check("sync: error at once", live.last and live.last.ok, false)
  check("sync: error keeps the one running", hooks.run("t.live"), "v9")
  check("sync: error does not wait", next(live.pending), nil)
  at_beat(5)
  send(version("v10"))
  native.md_fs_note(D, "SD:lua/testlive/t_live.lua")    -- deleted: no wait
  live.poll()
  at_beat(8)
  check("sync: delete cancels", scripts.is_loaded("t_live"), false)
  check("sync: v10 never ran", table.concat(test_log, " "):find("load v10", 1, true), nil)
  send(version("v12"))
  check("sync: v12 waits", live.pending.t_live ~= nil, true)
  for _, r in ipairs(hooks.resets()) do         -- a System Reset's, live's only
    if r[1] == "live" then r[2]() end
  end
  check("sync: System Reset cancels", next(live.pending), nil)
  at_beat(12)
  check("sync: v12 never ran", table.concat(test_log, " "):find("load v12", 1, true), nil)
  tempo.moving = function() return false end    -- the MIDI clock, stopped:
  send(version("v11"))                          -- the beat stands still
  check("sync: no beat, at once", hooks.run("t.live"), "v11")
  for k, f in pairs(saved_tempo) do tempo[k] = f end
  check("sync off", live.sync(0), 0)

  -- 9. The last good version, kept as NAME.lua.bak
  local bak = scripts.Dir .. "/t_live.lua.bak"
  local pump = require "tests.pump"
  local write, probation, sched = require "tests.written", scripts.Probation, require "sched"
  scripts.Probation = 0.05
  local function written() pump.wait(80, sched.run) write() end
  scripts.unload("t_live")
  os.remove(bak)
  send('error("at once")')
  written()
  check(".bak: not one that does not load", lfs.attributes(bak), nil)
  send('require("sched").after(10, function() error("soon") end)')
  written()
  check(".bak: nor one that fails soon after", lfs.attributes(bak), nil)
  send(version("v11"))
  written()
  check(".bak: the last good one", datafile.read(bak), version("v11"))
  send("this is not Lua")
  written()
  check(".bak: not a broken one", datafile.read(bak), version("v11"))
  scripts.unload("t_live")                      -- as at boot: none running
  check(".bak: broken file", scripts.load_file("t_live"), nil)
  check(".bak: loaded instead", hooks.run("t.live"), "v11")
  check(".bak: the error kept", scripts.errors.t_live ~= nil, true)
  check(".bak: not a script", table.concat(scripts.files(), " "), "t_live")
  scripts.Probation = probation
  datafile.write(scripts.Dir .. "/t live - Copy.lua", "")
  local fault = require "fault"
  scripts.unload("t_live")
  scripts.load_all()
  os.remove(scripts.Dir .. "/t live - Copy.lua")
  local said = 0
  for _, p in ipairs(fault.problems) do said = said + (p.text:match("^t live %- Copy%.lua: not loaded") and 1 or 0) end
  check("a name that is none: a problem", said, 1)

  -- 10. One that fails later, with nothing to come back to: it is there still, and says so once
  local display = require "display"
  scripts.unload("t_live")
  scripts.load("t_live", 'require("hooks").on("t.live", function() error("late") end)')
  scripts.poll()
  display.dismiss()
  check("late: no failure yet", scripts.errors.t_live, nil)
  hooks.run("t.live")
  scripts.poll()
  local menu, name, text = display.message_text()
  check("late: the display says it", ("%s %s %s"):format(menu, name, text), "Script t_live Failed: t_live:1: late")
  check("late: loaded, and failed", scripts.loaded.t_live and scripts.loaded.t_live.failed, true)
  check("late: why, for script status", scripts.errors.t_live and scripts.errors.t_live:find("late", 1, true) ~= nil, true)
  display.dismiss()
  scripts.poll()
  check("late: once", display.message_text(), nil)
  scripts.load("t_live", "")
  check("late: loaded again, all is well", tostring(scripts.errors.t_live) .. tostring(scripts.loaded.t_live.failed), "nilnil")

  -- Clean up
  scripts.unload("t_live")
  scripts.delete("t_live")
  check("delete: .bak too", lfs.attributes(bak), nil)
  scripts.errors.t_live = nil
  scripts.Dir, live.Show, live.enabled = saved_dir, saved_show, saved_enabled
  _G.test_log = nil

  return check.done()
end

return M
