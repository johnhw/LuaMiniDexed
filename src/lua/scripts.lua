-- scripts.lua: user scripts, loaded from the SD card at boot and over MIDI
-- SysEx at run time.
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
--   scripts.configure(cfg)        the SysEx settings (live)
--   scripts.sysex(device, data, n, cable)  a script SysEx message (midi.lua):
--                                 the status sent back
--   scripts.Header                F0 7D 4D 44, MiniDexed's SysEx (below;
--                                 the operators' extension's too)
--   scripts.put_header(buf)       writes it into buf[0..3]
--   scripts.is_ours(data, n)      true if data begins with it (and has a
--                                 command and F7)
--   scripts.Commands, Texts, Status   the commands', a GET's and the answers' numbers
--                                 by name (the patch editor's schema and
--                                 tools/lua-sysex.py take them from here)
--   scripts.MaxSize, MaxPerfSize  the largest script, performance (bytes)
--   scripts.NameMax, MaxNameLength  the longest script name, performance name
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

-- SysEx upload (lua.script_sysex = false turns it off; from network MIDI,
-- M.NetworkDevices, only with lua.script_sysex_network on). The messages are
-- F0 7D 4D 44 <command> ... F7 (7D: the non-commercial manufacturer ID,
-- 4D 44: "MD"); numbers are 7 bits a byte, least significant first:
--
--   01 BEGIN   flags(1) size(3) name...   flags: 1 store on the SD card
--                                         (in M.Dir; with 2, in M.LibraryDir)
--   02 DATA    seq(2) data...             data packed 7 in 8: a byte with
--                                         the top bits of the next (up to)
--                                         7 bytes, bit 0 for the first
--   03 END     hash(5)                    FNV-1a of the source: load it
--   04 UNLOAD  flags(1) name...           flags: 1 also delete the file
--                                         (from M.Dir and M.LibraryDir)
--   05 RESET   flags(1)                   a full reset; flags: 1 in safe
--                                         mode (C++ takes it, not
--                                         answered: see luaengine.h; as
--                                         REBOOT, with lua.script_sysex
--                                         off too, not from the network
--                                         unless allowed)
--   06 REBOOT                             restart the Pi (not answered;
--                                         works with lua.script_sysex off
--                                         too, but not from the network
--                                         unless allowed, as the others)
--   0A REBOOT  mode(1)                    into a mode, for the next boot only
--                                         (bootmode.h's number; 0 opens a locked
--                                         card). C++ takes it, in a lockdown too
--   07 PERF    flags(1) size(3) name...   BEGIN of a performance, not a
--                                         script (then DATA and END); flags:
--                                         1 save it on the SD card
--   08 GET     what(1)                    the current performance as the
--                                         patch editor's JSON (what: 0),
--                                         answered with
--                                         7E 08 size(3) hash(5); what 1: what
--                                         the synth has, its parameters; what
--                                         2, bank(3): that bank's voices
--                                         (remote.lua; before them only 0, and
--                                         bad_message for the others)
--   09 READ    seq(2)                     its seq'th M.SendChunk bytes,
--                                         answered with 7E 09 seq(2)
--                                         data... (packed 7 in 8, as DATA)
--   0B ASK     number(2) text...          values asked for, set or watched, by
--                                         name (remote.lua): the text is JSON,
--                                         in ASCII; answered with
--                                         7E 0B number(2) text...: number is
--                                         the asker's own, any
--
-- Each message is answered on the device it came from with
-- F0 7D 4D 44 7F <command> <status> seq(2) F7 (status: M.Status), but a
-- GET, READ or ASK that is done with its 7E answer instead (ASK's seq: its
-- number). The reader asks for
-- each piece in turn, so a slow link is not overrun; GET keeps the text
-- until the next GET. tools/lua-sysex.py makes the messages from a file.
--
-- A performance (PERF) is the patch editor's JSON file (perfjson.lua), up
-- to M.MaxPerfSize bytes. At END it is played at once, as the console's "perf
-- import" does, and is called by the "name" in it, which GET gives back (it has none that
-- will do: the message's name, up to 40 printable characters). With flag 1 it is also saved as a new
-- performance of the current bank, in a file of the message's name, and the answer's seq is where:
-- (bank - 1) * 128 + number - 1, both from 1 (0, bank 1's first, is no new one's: a kernel that does
-- not tell). Not a performance file: status bad_file.
-- (The patch editor's "Send to Pi" and tools/lua-sysex.py perf send it.)
-- Commands 0x10-0x13 are the operators' extension's (synth.ExtSysEx), not
-- this module's: midi.lua gives them to the TGs, as a DX7 voice dump.

local ffi = require "ffi"
local bit = require "bit"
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

local band, bor, rshift, lshift = bit.band, bit.bor, bit.rshift, bit.lshift

local M = {}

M.Header = { 0xF0, 0x7D, 0x4D, 0x44 }   -- (7D: non-commercial; 4D 44: "MD")

function M.put_header(buf)
  local h = M.Header
  buf[0], buf[1], buf[2], buf[3] = h[1], h[2], h[3], h[4]
end

function M.is_ours(data, n)
  local h = M.Header
  return n >= 6 and data[0] == h[1] and data[1] == h[2] and data[2] == h[3] and data[3] == h[4]
end

M.Dir = "SD:/lua/scripts"               -- (a directory: no "/" at the end, as every Dir)
M.MaxSize = 65536               -- the largest script accepted over SysEx
M.NameMax = 32                  -- a script's name: 1 to this many bytes
M.MaxNameLength = 40            -- a performance's name sent over SysEx
M.MaxPerfSize = 262144          -- the largest performance file
M.LibraryDir = "SD:/lua/library"        -- scripts loaded only when a performance needs them
M.SendChunk = 256               -- bytes of a READ's answer
M.Fixed = { SendChunk = true }          -- (it sizes send_buf: modules may not set it)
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
local function keep_good(name, source) sched.own.after(M.Probation * 1000, write_good, name, source) end

function M.load_file(name, source)
  if not valid_name(name) then return nil, "bad script name: " .. tostring(name) end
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
    keep_good(name, source)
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
  for _, path in ipairs(require("filelist").read(M.LibraryDir, ".lua", "scripts")) do
    local name = path:sub(1, -5)
    if valid_name(name) then names[#names + 1] = name end
  end
  local stick = require "stick"
  for _, d in ipairs(stick.dirs("lua/library")) do
    for _, path in ipairs(stick.allowed(d.root) and require("filelist").read(d.path, ".lua", "scripts") or {}) do
      local name, there = path:sub(1, -5), false
      for _, n in ipairs(names) do there = there or n == name end
      if valid_name(name) and not there then names[#names + 1] = name end
    end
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
-- SysEx upload

M.Status = {
  ok = 0, bad_message = 1, no_transfer = 2, too_big = 3, bad_data = 4,
  lua_error = 5, store_failed = 6, disabled = 7, bad_name = 8, not_loaded = 9,
  bad_file = 10, busy = 11,
}
local St = M.Status
-- The commands (the byte after the header), by name; the patch editor's
-- schema and tools/lua-sysex.py take them from here (reset and reboot_mode: C++ takes
-- them, mididevice.cpp; 0x10 to 0x13 are the operators' extension's)
M.Commands = { begin = 1, data = 2, ["end"] = 3, unload = 4, reset = 5, reboot = 6, reboot_mode = 0x0A, perf = 7, get = 8,
  read = 9, ask = 0x0B, send = 0x7E, reply = 0x7F }
-- What a GET asks for (its what), by name
M.Texts = { performance = 0, description = 1, bank = 2 }
local C = M.Commands
local Begin, Data, End, Unload, Reboot, Perf, Get, Read, Ask = C.begin, C.data, C["end"], C.unload,
  C.reboot, C.perf, C.get, C.read, C.ask
local Send, Reply = C.send, C.reply

M.sysex_enabled = true
M.sysex_network = false         -- from M.NetworkDevices too
M.NetworkDevices = { rtp = true, udp = true, osc = true, ble = true }   -- (RTP-MIDI, UDP MIDI, OSC's /midi/raw and Bluetooth: anyone on the network, or near)
-- STEPS: 1 begin, 2 data by number, 3 end: all there and its sum right, then loaded and stored; cut before 3: nothing has changed; retry: a new begin drops the old
local transfer = nil    -- { name, size, store, performance, buf, got, seq }

local fnv1a = util.fnv1a         -- (as tools/lua-sysex.py computes it)
-- A number of k 7-bit bytes from data[i]
local function number(data, i, k)
  local v = 0
  for j = k - 1, 0, -1 do v = v * 128 + band(data[i + j], 0x7F) end
  return v
end

local function text(data, i, j)
  local t = {}
  for k = i, j do t[#t + 1] = string.char(band(data[k], 0x7F)) end
  return table.concat(t)
end

local reply = ffi.new("uint8_t[10]")
M.put_header(reply)
reply[4], reply[9] = Reply, 0xF7
local function answer(device, cable, command, status, seq)
  seq = seq or 0
  reply[5], reply[6] = band(command, 0x7F), status
  reply[7], reply[8] = band(seq, 0x7F), band(rshift(seq, 7), 0x7F)
  require("midi").send(device, reply, 10, cable)
  return status
end

local function begin(data, n, performance)
  if n < 11 then return St.bad_message end
  local flags, size = data[5], number(data, 6, 3)
  local name = text(data, 9, n - 2)
  if performance then
    if #name > M.MaxNameLength or name:find("[^\32-\126]") then return St.bad_name end
    if size > M.MaxPerfSize then return St.too_big end
  else
    if not valid_name(name) then return St.bad_name end
    if size > M.MaxSize then return St.too_big end
  end
  transfer = { name = name, size = size, store = band(flags, 1) ~= 0, library = band(flags, 2) ~= 0,
         performance = performance,
         buf = ffi.new("uint8_t[?]", size + 1), got = 0, seq = 0 }
  return St.ok
end

-- Unpacks 7-in-8 data into the transfer buffer
local function data_message(data, n)
  local t = transfer
  if not t then return St.no_transfer end
  if n < 8 then return St.bad_message end
  local seq = number(data, 5, 2)
  if seq ~= t.seq then return St.no_transfer, seq end
  local i, last = 7, n - 2
  while i <= last do
    local high = data[i]
    i = i + 1
    for k = 0, 6 do
      if i > last then break end
      if t.got >= t.size then transfer = nil return St.too_big, seq end
      t.buf[t.got] = bor(band(data[i], 0x7F), lshift(band(rshift(high, k), 1), 7))
      t.got = t.got + 1
      i = i + 1
    end
  end
  t.seq = band(seq + 1, 0x3FFF)
  return St.ok, seq
end

-- What a performance received is called: the name in its file, or else its message's
local function name_of(t, root)
  local name = root.name
  if type(name) == "string" and name ~= "" and #name <= M.MaxNameLength * 4 and not name:find("%c") then return name end
  return t.name                         -- (4 bytes a character at most, in UTF-8)
end

-- A performance file received: played, and saved as a new performance
-- if asked. Nil: it is answered once that is done
local function performance_received(t, text, device, cable)
  local root, err = require("perfjson").read(text, "performance")
  if not root then
    log("performance %s: %s", t.name, err)
    return St.bad_file
  end
  local performance = require "performance"
  -- (one still being applied or saved: this one's sound would go into its
  -- file, or be taken for it)
  if performance.busy() then return St.busy end
  root.name = name_of(t, root)
  performance.apply_table(root)
  log("performance %s received (%d bytes)", t.name, t.size)
  if not t.store then return St.ok end
  if not performance.save_new(t.name, function(saved)
    local seq
    if saved then
      local at = performance.where()
      seq = (at.bank - 1) * 128 + at.id - 1
    end
    answer(device, cable, End, saved and St.ok or St.store_failed, seq)
  end) then return St.store_failed end
end

local function finish(data, n, device, cable)
  local t = transfer
  transfer = nil
  if not t then return St.no_transfer end
  if n < 11 then return St.bad_message end
  local hash = bit.tobit(number(data, 5, 5) % 4294967296)
  if t.got ~= t.size or fnv1a(t.buf, t.size) ~= hash then
    log.warn("%s: wrong size or checksum (%d of %d bytes)", t.name, t.got, t.size)
    return St.bad_data
  end
  local source = ffi.string(t.buf, t.size)
  if t.performance then return performance_received(t, source, device, cable) end
  if not M.load(t.name, source, "SysEx") then return St.lua_error end
  if t.store then
    if not M.store(t.name, source, t.library) then return St.store_failed end
    if not t.library then keep_good(t.name, source) end
  end
  return St.ok
end

local function unload(data, n)
  if n < 8 then return St.bad_message end
  local name = text(data, 6, n - 2)
  if not valid_name(name) then return St.bad_name end
  local was_loaded = M.unload(name)
  if band(data[5], 1) ~= 0 then
    if M.delete(name) then
      log("deleted %s from the card", name)
      return St.ok
    end
  end
  return was_loaded and St.ok or St.not_loaded
end

-- Sending the performance, or another text (GET, then READ for each piece)
local outgoing = nil            -- the text GET made
local send_buf = ffi.new("uint8_t[?]", math.max(15, 12 + math.ceil(M.SendChunk * 8 / 7)))       -- (GET's answer: 15)

local function put_number(buf, i, v, k)
  for j = 0, k - 1 do
    buf[i + j] = v % 128
    v = math.floor(v / 128)
  end
  return i + k
end

local function send_head(command)
  M.put_header(send_buf)
  send_buf[4], send_buf[5] = Send, command
  return 6
end

-- What GET may ask for, by its name: fn(data, how many bytes follow the what, step) gives a
-- text, or nil and a status. It calls step() now and then: a text that takes long (32 TGs'
-- performance: 50 to 100 ms on a Pi 4) is made in several passes of the main loop, the notes
-- played between
local make = {}
function make.performance(_, more, step)
  if more > 0 then return nil end
  local performance = require "performance"
  if performance.busy() then return nil, St.busy end
  return performance.export_text(nil, step)
end
function make.description(_, more, step)
  if more > 0 then return nil end
  return require("json").encode(require("remote").description(step), nil, step)
end
function make.bank(data, more)
  if more ~= 3 and more ~= 4 then return nil end        -- (and which synth's: remote.lua)
  local bank = require("remote").bank(number(data, 6, 3), more == 4 and number(data, 9, 1) or nil)
  if not bank then return nil, St.not_loaded end
  return require("json").encode(bank)
end

local making = nil              -- the work that makes GET's text

-- text made, and said how long it is
local function announce(what, device, cable, text)
  outgoing = text
  local hash = fnv1a(ffi.cast("const uint8_t *", text), #text)
  if hash < 0 then hash = hash + 4294967296 end
  local i = send_head(Get)
  i = put_number(send_buf, i, #text, 3)
  i = put_number(send_buf, i, hash, 5)
  send_buf[i] = 0xF7
  require("midi").send(device, send_buf, i + 1, cable)
  log("%s sent (%d bytes)", what, #text)
end

local function get(device, cable, data, n)
  local what
  for name, k in pairs(M.Texts) do if k == data[5] then what = name end end
  if not what or n < 7 then return St.bad_message end
  if making then making:cancel() end
  outgoing = nil
  local later, status = false, St.ok            -- (later: the answer to this message has gone)
  local performance = what == "performance" and require "performance"
  local gone = false                            -- (another performance: the text would be of two)
  making = select(2, hooks.as(false, sched.work, function(step)
    -- (data is gone after the first pass: only a bank's number is in it, and is read at once)
    return make[what](data, n - 7, function()
      step()
      gone = performance and performance.busy()
      if gone then error("busy", 0) end
    end)
  end, function(ok, text, why)
    making = nil
    if ok and text then
      announce(what, device, cable, text)
      return
    end
    if not ok and not gone then fault.report("GET", text) end
    status = gone and St.busy or ok and why or St.bad_message
    if later then answer(device, cable, Get, status) end
  end))
  making:go()
  later = true
  return status
end

local function read(device, cable, data, n)
  if n ~= 8 then return St.bad_message end
  local seq = number(data, 5, 2)
  local text = outgoing
  local from = seq * M.SendChunk
  if not text or from >= #text then return St.no_transfer, seq end
  local i = send_head(Read)
  i = put_number(send_buf, i, seq, 2)
  local last = math.min(from + M.SendChunk, #text)
  for g = from + 1, last, 7 do
    local high, at = 0, i
    i = i + 1
    for k = 0, math.min(6, last - g) do
      local b = text:byte(g + k)
      high = bor(high, lshift(rshift(b, 7), k))
      send_buf[i] = band(b, 0x7F)
      i = i + 1
    end
    send_buf[at] = high
  end
  send_buf[i] = 0xF7
  require("midi").send(device, send_buf, i + 1, cable)
  return St.ok, seq
end

local function ask(device, cable, data, n)
  if n < 9 then return St.bad_message end
  local seq = number(data, 5, 2)
  local why = require("remote").ask(device, cable, seq, text(data, 7, n - 2))
  return St[why or "ok"], seq
end

-- A script SysEx message (midi.lua passes F0 7D 4D 44 ... here, before
-- the hooks see it). Returns the status sent back (nil: it comes later, or none does).
local network_warned = false
function M.sysex(device, data, n, cable)
  local command = data[4]
  if command == Reply or command == Send then return end        -- our own answer, echoed
  if M.NetworkDevices[device] and not M.sysex_network then
    if not network_warned then
      network_warned = true
      log("script SysEx from %s refused (lua.script_sysex_network)", device)
    end
    return answer(device, cable, command, St.disabled)
  end
  if command == Reboot and n == 6 and data[5] == 0xF7 then
    log("reboot (SysEx)")
    card.reboot()
    return
  end
  if data[n - 1] ~= 0xF7 then
    return answer(device, cable, command, St.bad_message)
  end
  if not M.sysex_enabled then
    return answer(device, cable, command, St.disabled)
  end
  local status, seq
  if command == Begin or command == Perf then
    status = begin(data, n, command == Perf)
  elseif command == Data then
    status, seq = data_message(data, n)
  elseif command == End then
    status = finish(data, n, device, cable)
    if not status then return nil end           -- (answered later)
  elseif command == Unload then
    status = unload(data, n)
  elseif command == Get or command == Read or command == Ask then
    status, seq = (command == Get and get or command == Read and read or ask)(device, cable, data, n)
    if status == St.ok then return status end   -- (answered with the data)
  else
    status = St.bad_message
  end
  return answer(device, cable, command, status, seq)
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

-- The SysEx settings, live
function M.configure(cfg)
  M.sysex_enabled, M.sysex_network = cfg.lua.script_sysex, cfg.lua.script_sysex_network
  native.md_midi_network_reset(M.sysex_network and 1 or 0)    -- (RESET: C++ takes it)
end
config.on_change({ "lua.script_sysex", "lua.script_sysex_network" }, M.configure)

function M.start(cfg)
  M.configure(cfg)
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
  if making then making:cancel() end
  outgoing, transfer, making = nil, nil, nil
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
