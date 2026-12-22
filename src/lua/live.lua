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
-- In time with the music: live.sync(beats, bpm) (or lua.live_sync) holds
-- each reload until the next bar line, a whole multiple of beats from
-- tempo.lua's beat 0. The script is read and compiled when it comes (an
-- error shows at once, and the one running stays); it loads M.Lead beats
-- before the bar line, so that the tasks it times in beats (tempo.every)
-- start on the downbeat, and the old one's, due on it, never run. A newer
-- version sent before then takes its place. It waits only while the beat
-- moves: the internal clock always (its beat goes on with the transport
-- stopped), the MIDI clock from Start to Stop; else it loads at once. A
-- MIDI System Reset cancels the waits (the scripts load from the card).
--
--   live.sync(beats, bpm)  the master timer: reloads wait for the next
--                    multiple of beats (default 4: a bar of 4/4); bpm, if
--                    given, sets the internal tempo, and the internal
--                    transport starts (beat 0: now). live.sync(0): at once
--   live.sync_beats  beats a reload waits for (0: at once)
--   live.Lead        beats before the bar line it loads (1/32)
--   live.pending     name -> { beat = the bar line, task } waiting
--   live.enabled     lua.live_reload
--   live.Show        false: not on the display
--   live.last        the last reload: { name =, ok =, error = }
--   live.poll()      the main loop

local ffi = require "ffi"
local native = require "native"
local hooks = require "hooks"
local scripts = require "scripts"
local tempo = require "tempo"
local datafile = require "datafile"
local menu = require "menu"
local fault = require "fault"
local config = require "config"
local log = require("util").logger("live")

local M = {}

M.enabled = true
M.Show = true
M.last = nil
M.sync_beats = 0
M.Lead = 1 / 32
M.pending = {}

local Ops = { [string.byte("w")] = "write", [string.byte("d")] = "delete" }
local PathSize = 512                    -- (md_fs_note keeps as long)
local path = ffi.new("char[?]", PathSize)

-- FatFs's "SD:lua/x.lua" as Lua writes paths: "SD:/lua/x.lua"
local function normal(p)
  return (p:gsub("^(%w+):/*", "%1:/"))
end

local function show(name, text)
  if not M.Show then return end
  fault.call("live", menu.message, name, "Script", text)
end

-- The script a path names, if it is one of scripts.Dir's
local function script_of(p)
  local dir, file = p:match("^(.*)/([^/]+)$")
  if not dir or dir:lower() ~= scripts.Dir:lower() then return nil end
  local name = file:match("^(.+)%.[Ll][Uu][Aa]$")
  if not (name and scripts.valid_name(name)) then return nil end
  -- The card's names ignore case, so a script loaded (or waiting) by a
  -- name in other case is this one: "ARP.LUA" uploaded over arp.lua
  -- reloads "arp", and deleting it unloads "arp" (not a second copy).
  local lower = name:lower()
  for other in pairs(scripts.loaded) do
    if other:lower() == lower then return other end
  end
  for other in pairs(M.pending) do
    if other:lower() == lower then return other end
  end
  return name
end

local function reload(name, source)
  local ok, err = scripts.load_file(name, source)
  M.last = { name = name, ok = ok == true, error = not ok and tostring(err) or nil }
  if ok then
    show(name, "loaded")
  else
    log("%s: not loaded%s", name, scripts.is_loaded(name) and "; the previous version runs" or "")
    show(name, scripts.is_loaded(name) and "ERROR: kept" or "ERROR")
  end
end

local function cancel(name)
  local w = M.pending[name]
  if w then
    tempo.cancel(w.task)
    M.pending[name] = nil
  end
end

-- Whether the beat moves on by itself (else a wait might never end)
local function beat_moves()
  return tempo.source() == "internal" or tempo.running()
end

-- Holds a reload until just before the next bar line
local function wait(name, path)
  local source, err = datafile.read(path)
  if source then
    local chunk
    chunk, err = scripts.compile(name, source)
    if chunk then
      cancel(name)
      local beat = tempo.beat()
      local bar = math.ceil((beat + M.Lead) / M.sync_beats + 1e-9) * M.sync_beats
      -- (after, not at: a DAW that loops back before the bar line would
      -- leave it waiting for ever)
      local task = tempo.after(bar - M.Lead - beat, function()
        M.pending[name] = nil
        reload(name, source)
      end)
      M.pending[name] = { beat = bar, source = source, task = task }
      log("%s: loads at beat %g", name, bar)
      show(name, "next bar")
      return
    end
  end
  -- an error now: as at once (scripts.load reports it, the old one stays)
  reload(name, source)
end

local function changed(p, op)
  if not M.enabled then return end
  local name = script_of(p)
  if not name then return end
  if op == "delete" then
    cancel(name)
    scripts.errors[name] = nil          -- (gone with its file)
    if scripts.is_loaded(name) then
      scripts.unload(name)
      show(name, "unloaded")
    end
    return
  end
  if M.sync_beats > 0 and beat_moves() then
    wait(name, p)
  else
    cancel(name)
    reload(name)
  end
end

function M.sync(beats, bpm)
  M.sync_beats = beats or 4
  if bpm then
    tempo.set_bpm(bpm)
    tempo.start()
  end
  return M.sync_beats
end

function M.poll()
  local op = native.md_fs_changed(path, PathSize)
  while op ~= 0 do
    local p, kind = normal(ffi.string(path)), Ops[op]
    if kind then
      changed(p, kind)
      if hooks.lists["file.changed"] then hooks.run("file.changed", p, kind) end
    end
    op = native.md_fs_changed(path, PathSize)
  end
  -- the beat stopped (a MIDI clock that stopped) before a bar line a
  -- reload waits for: at once, not never
  if next(M.pending) ~= nil and not beat_moves() then
    for name, w in pairs(M.pending) do
      cancel(name)
      reload(name, w.source)
    end
  end
end

-- A MIDI System Reset: the reloads waiting go (the scripts are loaded
-- again from the card, as they are now)
local function reset()
  for name in pairs(M.pending) do cancel(name) end
end
hooks.on_release("live", function() end, reset)

function M.configure(cfg)
  M.enabled = cfg.lua.live_reload
  M.sync_beats = cfg.lua.live_sync
end
config.on_change({ "lua.live_reload", "lua.live_sync" }, M.configure)

return M
