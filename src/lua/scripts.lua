-- scripts.lua: user scripts, loaded from the SD card at boot, and from there or over MIDI SysEx
-- (upload.lua) at run time.
--
-- A script is a Lua chunk with a name. It runs once when loaded, and
-- hooks itself in with hooks.on (hooks.lua); every hook it adds while it
-- loads belongs to it. It may return a table with an unload() function.
-- Loading a script with the name of a loaded one replaces it: the old one
-- is unloaded first (its unload() is called and its hooks removed).
--
-- A replacement that fails leaves the old one running, for live coding
-- (live.lua): one that does not compile is refused before the old one is
-- unloaded; one that fails as it runs is unloaded again and the old one
-- loaded back (it runs again from its start). For M.Probation seconds
-- after, if a handler or task of the new one fails (hooks.failed), the old
-- one comes back the same way. Each error lights the fault LED, is logged
-- and is kept in M.errors[name] until the script loads. One that fails later is not
-- replaced: what failed of it is gone, the rest goes on, and the display says so (M.FailedMs) and the
-- console's "script status" (loaded[name].failed).
--
-- The last good version of each script on the card is kept beside it, as
-- NAME.lua.bak: load_file writes it after the script loads (if it is not
-- the same already), and a store over SysEx too. When NAME.lua fails and
-- leaves nothing of that name running (at boot, say, after a broken
-- version was sent), load_file loads the .bak instead: the fault LED and
-- M.errors still tell of the failure. delete removes both.
--
--   -- SD:/lua/scripts/transpose.lua
--   local hooks = require "hooks"
--   hooks.on("midi.note_on", function(ch, note, vel, msg)
--           msg.data[1] = note + 12
--   end)
--   hooks.on("midi.note_off", function(ch, note, vel, msg)
--           msg.data[1] = note + 12
--   end)
--
-- At boot every SD:/lua/scripts/*.lua is loaded, in name order (setting
-- lua.scripts = false turns this off). A script that fails to load is logged and
-- skipped. The console command "script" lists, loads and unloads them.
--
--   scripts.load(name, source)    load (or replace) a script from a string
--   scripts.load_file(name [, source])  ... from M.Dir .. "/" .. name .. ".lua"
--                                 (source: as read from it already)
--   scripts.unload(name)
--   scripts.compile(name, source) the chunk it would run, or nil and the
--                                 error (nothing is loaded)
--   scripts.store(name, source)   write it to M.Dir; scripts.delete(name)
--   scripts.load_all()            every script in M.Dir
--   scripts.reset()               the scripts as at boot: every one
--                                 unloaded, then M.Dir's loaded again if
--                                 the boot loaded them (MIDI System Reset)
--   scripts.list()                the loaded scripts' names, in load order
--   scripts.is_loaded(name)       true if a script of that name is loaded
--   scripts.loaded                name -> { name, from, source, exports,
--                                 since, previous, failed (true: a handler or task
--                                 of it did, and is gone) }
--   scripts.errors                name -> the last error loading it or since
--   scripts.globals               name -> the script's own globals: what it
--                                 sets without local (kept when it is loaded
--                                 again, not by a reset); it reads the
--                                 real ones too
--   A module of the user's own that a script requires is the script's: its own copy,
--   which goes with it (below, at require)
--   scripts.restore_globals()     Lua's own globals and MiniDexed's as the boot
--                                 had them (midi.ResetSteps)
--   scripts.files()               the names of the scripts in M.Dir, sorted
--   scripts.library()             ... of those in M.LibraryDir
--   scripts.valid_name(name)      true if name will do for a script (1-32
--                                 letters, digits, _ and -)
--   scripts.poll()                undoes the replacements that failed (a
--                                 main-loop task: main.tasks)
--   scripts.stopped(name)         the watchdog stopped it in a pass it held
--                                 up (main.interrupted): it is unloaded, or
--                                 the one it replaced comes back
--   scripts.start(cfg)            the boot step: the settings, then M.Dir's
--   scripts.NameMax               the longest script name
--   scripts.keep_good(name, source)   its .bak written, if it still runs after M.Probation s (upload.lua's)
--
-- Scripts a performance needs (its load_scripts, performance.lua), or a
-- setting chooses (screen.dashboard), are kept in M.LibraryDir, which the
-- boot does not load. Each is loaded by name (from there, else M.Dir) in a
-- slot (M.PerformanceSlot, or the setting's name), and unloaded when the
-- slot no longer names it, unless another slot still does; a reset loads
-- them again. A script loaded another way (by hand, at boot from M.Dir) is
-- left as it is: neither loaded again nor unloaded.
--
--   scripts.need(names)           "arpeggio autochord", the performance's:
--                                 what went wrong, a list of text
--   scripts.choose(slot, names)   a setting's: true, or nil and why
--                                 (one is lua.always_load's: those there whatever performance plays)
--   scripts.held                  slot -> { name -> the file it came from }

local ffi = require "ffi"
local card = require "card"
local lfs = require "lfs"
local hooks = require "hooks"
local sched = require "sched"
local datafile = require "datafile"
local display = require "display"
local fault = require "fault"
local files = require "files"
local jobs = require "jobs"
local config = require "config"
local native = require "native"
local util = require "util"
-- Midi, performance and synth are required where used, as they require this
-- module; perfjson and remote too, as the boot does not load them.


local M = {}

M.Dir = "SD:/lua/scripts"               -- (a directory: no "/" at the end, as every Dir)
M.NameMax = 32                  -- a script's name: 1 to this many bytes
M.LibraryDir = "SD:/lua/library"        -- scripts loaded only when a performance needs them
M.Compile = false               -- true: the JIT may compile scripts (then the
        -- watchdog cannot stop one that hangs)

M.Probation = 5                 -- s a replacement may fail in and be undone
M.FailedMs = 5000               -- how long the display says that a script failed

local loaded = {}               -- name -> { name, from, source, exports, since,
        --   previous = { name, from, source } (replaced) }
local order = {}                -- names, in load order
M.loaded = loaded
M.errors = {}                   -- name -> the last error loading it or since
M.globals = {}                  -- name -> its globals (its functions' environment)

local function clock() return tonumber(native.md_clock_us()) end

local log = util.logger("scripts")

-- A module that a script (or its handler) loads first is MiniDexed's, not
-- the script's: what the module registers as it loads (config.on_change,
-- hooks, ...) stays when the script goes. So require loads a module with
-- no owner.
-- A module of the user's own (none of the built-in ones' names) that a script loads is
-- that script's instead, as what it hooks in is: a copy for each script, gone and read again
-- with it. One loaded by nobody's code (startup.lua's, the console's) is everybody's, and stays.
do
  local require_ = require
  local own = {}                -- [script] = { [module] = what it gave }
  local builtin                 -- [module] = true
  local function is_builtin(name)
    if not builtin then
      builtin = {}
      local i = 0
      while true do
        local n = native.md_lua_builtin_name(i)
        if n == nil then break end
        builtin[ffi.string(n)] = true
        i = i + 1
      end
    end
    return builtin[name]
  end
  hooks.on_release("modules", function(owner) own[owner] = nil end)

  _G.require = function(name)
    if package.loaded[name] ~= nil then return require_(name) end
    local current = hooks.current
    if current and not is_builtin(name) then
      local mine = own[current] or {}
      own[current] = mine
      if mine[name] == nil then
        local ok, m = pcall(require_, name)
        package.loaded[name] = nil
        if not ok then error(m, 0) end
        mine[name] = m
      end
      return mine[name]
    end
    hooks.current = nil
    local ok, m = pcall(require_, name)
    hooks.current = current
    if not ok then
      -- (LuaJIT leaves a marker that fails every later require: a
      -- module that failed once, out of memory say, may load later)
      package.loaded[name] = nil
      error(m, 0)
    end
    return m
  end
end

-- The name a script is loaded by, if one is by this name in other case (the card ignores case, so
-- "Transpose" is transpose.lua too); else the name given
function M.known(name)
  if type(name) ~= "string" or M.loaded[name] then return name end
  for other in pairs(M.loaded) do
    if other:lower() == name:lower() then return other end
  end
  return name
end

local function valid_name(name)
  return type(name) == "string" and #name > 0 and #name <= M.NameMax
         and name:match("^[%w_%-]+$") ~= nil
end
M.valid_name = valid_name

function M.list()
  local t = {}
  for i, name in ipairs(order) do t[i] = name end
  return t
end

function M.is_loaded(name)
  return name ~= nil and loaded[M.known(name)] ~= nil
end

-- Everything a script hooked in or started goes with it (each module's
-- release: hooks.on_release)
local release = hooks.release

local undo = {}         -- name -> the error that undoes it at M.poll (see M.load)

function M.unload(name)
  name = M.known(name)
  local s = loaded[name]
  if not s then return nil, "not loaded: " .. tostring(name) end
  if s.unloading then return nil, name .. ": being unloaded" end        -- (by its own unload())
  if not s.stopped and s.exports then
    -- (as the script's, so that what it does there is released with it; the
    -- look for it too: the table's __index may fail)
    hooks.call({ owner = name, timed = false }, "script " .. name .. ": unload", function()
      s.unloading, s.stopped = true, true       -- (run once)
      local unload = s.exports.unload
      if type(unload) == "function" then unload() end
      s.unloading = nil
    end)
  end
  -- (what follows may be stopped by the watchdog, or fail: it can be asked for again, and
  -- is not "being unloaded" for ever)
  s.unloading = nil
  undo[name] = nil              -- (a failure of this version: not of the next)
  release(name)
  loaded[name] = nil
  for i = #order, 1, -1 do
    if order[i] == name then table.remove(order, i) end
  end
  log("unloaded %s", name)
  return true
end

local function compile(name, source)
  -- (a file that could not be read gives nil: refused, not an error of load's)
  if type(source) ~= "string" then return nil, ("%s: no source (%s)"):format(name, type(source)) end
  -- (text only: LuaJIT does not check bytecode, and a corrupt file that
  -- looks like it could crash the Pi)
  local chunk, err = load(source, "@" .. name, "t")
  -- the interpreter runs it, so that the watchdog can stop it if it
  -- hangs (compiled code cannot be stopped)
  if chunk and not M.Compile then jit.off(chunk, true) end
  return chunk, err
end
M.compile = compile

-- Runs a compiled script as its owner: true, or nil and the error (what it
-- hooked in is released)
local function run(name, chunk, source, from)
  -- (a forgotten local, "type = 'saw'", was every module's type too: RT-5)
  local env = M.globals[name] or setmetatable({}, { __index = _G })
  M.globals[name] = env
  setfenv(chunk, env)
  local ok, result = hooks.as(name, chunk, name)   -- (from a handler or task: still its own)
  if not ok then
    release(name)
    return nil, util.error_text(result)
  end
  loaded[name] = { name = name, from = from, source = source, since = clock(),
       exports = type(result) == "table" and result or nil }
  order[#order + 1] = name
  return true
end

-- A script that is there now, and was not when the performance was loaded: it gets what the
-- performance has for it (not in M.reset, after which every script does)
local resetting = false
local function catch_up(name)
  if not resetting then require("performance").script_loaded(name) end
end

-- What the globals, and Lua's libraries, were as the scripts first loaded. A script
-- has globals of its own (run), but the console, a _G.next = 1 or a table.remove = ...
-- can still set these, which every module reads
local Libraries = { "table", "string", "math", "bit", "os", "io", "coroutine", "debug", "package", "ffi" }
local standard = {}             -- [table] = { [name] = value }
local pairs, rawset, real = pairs, rawset, _G
local function keep_globals()
  local function keep(t)
    standard[t] = {}
    for k, v in pairs(t) do standard[t][k] = v end
  end
  keep(real)
  for _, name in ipairs(Libraries) do keep(real[name] or package.loaded[name] or {}) end
end
function M.restore_globals()
  for t, values in pairs(standard) do
    for k, v in pairs(values) do rawset(t, k, v) end
  end
end

local function failure(name, err)
  M.errors[name] = tostring(err)
  fault.signal("script " .. name, err)
end

-- Loads a replaced script (s: { name, source, from }) back
local function restore(s)
  local chunk, err = compile(s.name, s.source)
  local ok
  if chunk then ok, err = run(s.name, chunk, s.source, s.from) end
  if ok then
    log("%s: the previous version is loaded again", s.name)
    catch_up(s.name)
  else
    log.error("%s: the previous version failed too: %s", s.name, tostring(err))
  end
  return ok
end

-- Loads (or replaces) a script. from: where it came from, for the log.
-- Returns true, or nil and the error (a script it was to replace is then
-- still loaded, or loaded again: see the top).
local replaced = {}             -- [name] = what ran, as another is loaded in its place

function M.load(name, source, from)
  if not valid_name(name) then return nil, "bad script name: " .. tostring(name) end
  name = M.known(name)
  if not config.has("scripts") then
    return nil, ("%s: not loaded (boot.mode %s)"):format(name, config.get("boot.mode"))
  end

  local chunk, err = compile(name, source)
  if not chunk then
    failure(name, err)
    log.error("%s: %s%s", name, err, loaded[name] and " (the loaded version stays)" or "")
    return nil, err
  end

  local old = loaded[name]
  local ok = true
  if old then ok, err = M.unload(name) end
  if not ok then return nil, err end
  replaced[name] = old and old.source and old or nil
  ok, err = run(name, chunk, source, from)
  replaced[name] = nil
  if not ok then
    failure(name, err)
    log.error("%s failed: %s", name, tostring(err))
    if old and old.source then restore(old) end
    return nil, err
  end

  M.errors[name] = nil
  if old and old.source then
    loaded[name].previous = { name = name, source = old.source, from = old.from }
  end
  log("loaded %s%s", name, from and (" from " .. from) or "")
  catch_up(name)
  return true
end

-- A handler or task of a script failed (hooks.failed): a replacement
-- loaded less than M.Probation s ago is undone at the next M.poll
local late = {}                 -- the scripts that failed since, for the display to say
hooks.failed = function(owner, err)
  local s = loaded[owner]
  if not s or s.unloading then return end
  if s.previous and clock() - s.since < M.Probation * 1e6 then
    undo[owner] = err
  elseif not s.failed then              -- (the first: the others often come of it)
    s.failed, M.errors[owner] = true, tostring(err)
    late[#late + 1] = owner
  end
end

-- (its unload() is not run: it may be what held the pass up)
function M.stopped(name)
  local s = loaded[name]
  local why = "held up the main loop, and was stopped by the watchdog: unloaded"
  failure(name, why)
  log.error("%s %s", name, why)
  if not s then                         -- (as it loaded: M.load did not go on)
    local old = replaced[name]
    replaced[name] = nil
    release(name)
    if old then restore(old) end
    return
  end
  local previous = s.previous and clock() - s.since < M.Probation * 1e6 and s.previous
  s.unloading, s.stopped = nil, true
  M.unload(name)
  if previous then restore(previous) end
end

function M.poll()
  while late[1] do
    local name = table.remove(late, 1)
    if loaded[name] and M.errors[name] then
      display.message("Script", name, "Failed: " .. M.errors[name]:match("^[^\n]*"), M.FailedMs, true)
    end
  end
  if next(undo) == nil then return end
  local names = {}
  for name in pairs(undo) do names[#names + 1] = name end
  for _, name in ipairs(names) do
    local err = undo[name]
    undo[name] = nil
    local s = loaded[name]
    if s and s.previous then
      failure(name, err)
      log.error("%s failed within %d s of loading: undone", name, M.Probation)
      local previous = s.previous
      M.unload(name)
      restore(previous)
    end
  end
end

local function path_of(name)
  return M.Dir .. "/" .. name .. ".lua"
end

local function bak_of(name)
  return path_of(name) .. ".bak"
end

-- NAME.lua.bak := source, unless it is that already (or the card is read-only: nobody
-- asked for this save, so nothing is said). Once it has run for M.Probation without a failure, as one that loads
-- and then fails is not the last good one. By a job, beside the main loop
local keeping = {}              -- [name] = the source that is to be written
local function write_good(name, source)
  local s = loaded[name]
  if card.locked() or not s or s.source ~= source or s.failed then return end
  keeping[name] = source
  jobs.add { kind = "write", where = "scripts", fn = function()
    if keeping[name] ~= source then return true end     -- (another since, or it was deleted)
    if files.beside(datafile.read, bak_of(name)) ~= source and keeping[name] == source then
      local ok, err = files.beside(datafile.write, bak_of(name), source)
      if not ok then log.warn("%s: %s not written: %s", name, bak_of(name), tostring(err)) end
      if keeping[name] == nil then os.remove(bak_of(name)) end  -- (deleted meanwhile)
    end
    if keeping[name] == source then keeping[name] = nil end
    return true
  end }
end
function M.keep_good(name, source) sched.own.after(M.Probation * 1000, write_good, name, source) end

function M.load_file(name, source)
  if not valid_name(name) then return nil, "bad script name: " .. tostring(name) end
  name = M.known(name)                  -- (loaded as "arp", asked for as "Arp": one file to FAT, one script)
  local path = path_of(name)
  local ok, err
  if source then
    ok, err = M.load(name, source, path)
  else
    source, err = datafile.read(path)
    if not source and lfs.absent(path) then return nil, err end    -- not there
    if source and source ~= "" then
      ok, err = M.load(name, source, path)
    else
      -- there, but it cannot be read, or has 0 bytes (a write cut short:
      -- a card pulled): the last good version is loaded instead (an empty
      -- script sent is loaded: it does nothing)
      if source then err = path .. ": empty (0 bytes)" end
      failure(name, err)
      log.error("%s: %s", name, tostring(err))
    end
  end
  if ok then
    M.keep_good(name, source)
    return true
  end
  if not loaded[name] then
    local good = keeping[name] or datafile.read(bak_of(name))
    if good and good ~= source and M.load(name, good, bak_of(name)) then
      log("%s: the last good version (%s) is loaded instead", name, bak_of(name))
      M.errors[name] = tostring(err)    -- (still: the file is broken)
    end
  end
  return nil, err
end

-- The names of the scripts in M.Dir, sorted; and of the files with a name that no script can have. A script a reset left as its
-- .md-old only (a store cut short: datafile.recover) is put back.
function M.files()
  local names, refused = {}, {}
  if lfs.absent(M.Dir) then return names, refused end
  local ok, err = lfs.each(M.Dir, function(file)
    local base = datafile.recover_old(M.Dir, file)
    if base then
      log.warn("put back %s/%s (a store was cut short)", M.Dir, base)
      file = base
    end
    local name = file:match("^(.+)%.[Ll][Uu][Aa]$")
    if name then
      local list = valid_name(name) and names or refused
      list[#list + 1] = name
    end
  end)
  if not ok then fault.warn("scripts", err) end      -- (those read before it are loaded)
  table.sort(names)
  return names, refused
end

-- The names of those in M.LibraryDir, sorted
function M.library()
  local names = {}
  for _, f in ipairs(require("stick").files("lua/library", ".lua", "scripts", M.LibraryDir)) do
    local name = f.name:sub(1, -5)
    if valid_name(name) and not f.again then names[#names + 1] = name end
  end
  return names
end

function M.load_all()
  local count = 0
  local names, refused = M.files()
  for _, name in ipairs(refused) do
    fault.warn("scripts", ("%s.lua: not loaded: a script's name has letters, digits, - and _ only, %d at most"):format(name, M.NameMax))
  end
  for _, name in ipairs(names) do
    if M.load_file(name) then count = count + 1 end
  end
  return count
end

-- Writes a script to M.Dir (library: to M.LibraryDir)
function M.store(name, source, library)
  if not valid_name(name) then return nil, "bad script name: " .. tostring(name) end
  local dir = library and M.LibraryDir or M.Dir
  local path = dir .. "/" .. name .. ".lua"
  lfs.mkdirs(dir)
  local ok, err = datafile.write(path, source)
  if not ok then return nil, err end
  log("stored %s", path)
  return true
end

-- Removes a script from M.Dir (its .bak too) and M.LibraryDir: true if
-- there was one
-- STEPS: 1 the script, 2 its last good one; cut after 1: none is loaded; retry: again, and what did not go is said
function M.delete(name)
  if not valid_name(name) then return nil, "bad script name: " .. tostring(name) end
  M.errors[name], keeping[name] = nil, nil
  local there = false
  for _, path in ipairs { path_of(name), M.LibraryDir .. "/" .. name .. ".lua", bak_of(name) } do
    os.remove(path .. datafile.Old)             -- (first: it would be put back, datafile.recover)
    local ok, why = os.remove(path)
    if not ok and not lfs.absent(path) then return nil, ("%s: not removed: %s"):format(path, tostring(why)) end
    there = there or ok
  end
  if there then return true end
  return nil, name .. ": no such script"
end

---------------------------------------------------------------------------
-- Scripts held for a performance or a setting

-- Slot -> { name -> the file it was loaded from }: the scripts each slot
-- ("performance", or a setting's name) loaded. One replaced since (another
-- file) is not the slot's; one still held by another slot is not unloaded.
local held = {}
M.held = held
M.PerformanceSlot = "performance"

-- A library script's path and source: from M.LibraryDir, else M.Dir; or
-- nil and why
local function find(name)
  for _, dir in ipairs({ M.LibraryDir, M.Dir }) do
    local path = dir .. "/" .. name .. ".lua"
    local source = datafile.read(path)
    if source then return path, source end
  end
  local path, source = require("stick").script(name)
  if path or source then return path, source end
  return nil, ("%s: not on the card (%s, %s)"):format(name, M.LibraryDir, M.Dir)
end

-- Loads a script by name: the path it came from, or nil and why
local function load_named(name)
  if native.safe then return nil, name .. ": not loaded (safe mode)" end
  local path, source = find(name)
  if not path then return nil, source end
  local ok, err = M.load(name, source, path)
  if not ok then return nil, ("%s: %s"):format(name, tostring(err):match("^[^\n]*")) end
  return path
end

-- One of the library, for who asks for it by hand (the console)
M.load_named = load_named

-- True if a slot holds the script loaded from that file
local function held_by_any(name, from)
  for _, names in pairs(held) do
    if names[name] == from then return true end
  end
  return false
end

-- Names apart by spaces into a list that is also a set (want[name] true),
-- each named once; a bad one is added to problems
local function wanted(names, problems)
  local want, seen = {}, {}
  for name in tostring(names or ""):gmatch("%S+") do
    local lower = name:lower()
    name = M.known(name)
    if not valid_name(name) then
      problems[#problems + 1] = name .. ": not a script name"
    elseif not seen[lower] then
      seen[lower] = true
      want[name] = true
      want[#want + 1] = name
    end
  end
  return want
end

-- The slot holds the scripts in want (wanted's list) and no others: each
-- it held and is not wanted now is unloaded (unless replaced since, or held
-- by another slot); each wanted is loaded if it is not. One already loaded is
-- held too if another slot holds it, else (loaded another way) left alone.
local function hold(slot, want, problems)
  local mine = held[slot] or {}
  held[slot] = mine
  for name, from in pairs(mine) do
    local s = loaded[name]
    if not (s and s.from == from and want[name]) then
      mine[name] = nil
      if s and s.from == from and not held_by_any(name, from) then M.unload(name) end
    end
  end
  for _, name in ipairs(want) do
    local s = loaded[name]
    if s then
      if held_by_any(name, s.from) then mine[name] = s.from end
    else
      local path, why = load_named(name)
      if path then mine[name] = path else problems[#problems + 1] = why end
    end
  end
  if next(mine) == nil then held[slot] = nil end
  return problems
end

-- The scripts a performance needs, by name, apart by spaces ("arpeggio
-- autochord"), in the slot M.PerformanceSlot. Returns what went wrong: a
-- list of text (empty if nothing).
function M.need(names)
  local problems = {}
  return hold(M.PerformanceSlot, wanted(names, problems), problems)
end

-- The script(s) a setting names, in the setting's slot: true, or nil and
-- the first problem
function M.choose(slot, names)
  local problems = {}
  hold(slot, wanted(names, problems), problems)
  if problems[1] then return nil, problems[1] end
  return true
end

---------------------------------------------------------------------------

-- Those that are there whatever performance plays (lua.always_load), in a slot of the setting's
local AlwaysSlot = "lua.always_load"
local function always(cfg)
  if native.safe or not cfg.lua.scripts then return end
  local problems = {}
  for _, why in ipairs(hold(AlwaysSlot, wanted(cfg.lua.always_load, problems), problems)) do fault.warn(AlwaysSlot, why) end
end
config.on_change("lua.always_load", always)

-- At boot (main.lua): the settings, then every script on the SD card
M.boot_loads = false            -- the boot loaded M.Dir's scripts (scripts.reset)

function M.start(cfg)
  require("upload").configure(cfg)
  keep_globals()
  if native.safe then
    log("safe mode: the scripts in %s are not loaded", M.Dir)
  elseif cfg.lua.scripts then
    M.boot_loads = true
    local count = M.load_all()
    if count > 0 then log("%d scripts loaded", count) end
    always(cfg)
  end
end

function M.reset()
  undo = {}
  local again = {}              -- the settings' slots (the performance's: below)
  for slot, names in pairs(held) do
    if slot ~= M.PerformanceSlot then
      local want = {}
      for name in pairs(names) do want[name], want[#want + 1] = true, name end
      again[slot] = want
    end
    held[slot] = nil
  end
  require("upload").reset()
  for i = #order, 1, -1 do M.unload(order[i]) end
  M.globals = {}
  resetting = true
  local _, count = fault.call("scripts", function() return M.boot_loads and M.load_all() or 0 end)
  log("reset: the scripts as at boot (%d loaded)", count or 0)
  for slot, want in pairs(again) do
    local problems = hold(slot, want, {})
    if problems[1] then fault.warn(slot, problems[1]) end
  end
  resetting = false
  -- the performance's own (its load_scripts), and its data for them
  fault.call("performance scripts", require("performance").scripts_again)
end

return M
