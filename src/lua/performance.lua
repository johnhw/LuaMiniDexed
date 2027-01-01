-- performance.lua: the performances (the banks, the performances of the
-- bank, the current one and its file) and what is done with them: select
-- and load, bank select, save, save as new, delete.
--
-- Requests are jobs (jobs.lua): done later, from M.tick() in the main loop, in the
-- order asked, each in steps (one TG, one directory scan, one piece of a file),
-- so that MIDI is handled between them. A newer request takes the place of one just
-- before it that it makes needless, which is then not done:
--   a load (select)         takes that of the loads and all but the last bank select
--                           before it, back to anything else that was asked for;
--   a bank select, a peek   one of its kind; so do a save and a reload like the one before,
--                           and an apply_table (all of a performance either way).
-- Nothing else passes over a save, a delete or a take: Save, then a load, saves first.
--
-- Every request takes an optional done(ok, why), called once when its work has
-- ended: true, or nil and why not (it failed; or performance.Replaced: another took its
-- place before it began). A failure is also a Problem (fault.warn).
--
-- A file that did not load is not written over: Save refuses, and says so, until it has been
-- loaded (mended, then performance.reload) or is gone. Save as Default puts such a
-- performance.lua aside first (performance.lua.bad).
--
--   performance.select(id [, done [, before [, bank]]])   load performance id (nil: the first) of a
--                                bank (nil: of the one asked for last, else the one listed). before():
--                                run as its turn comes, while all is still as it was (it may
--                                yield): what an undo of the load needs is taken there
--                                (where() and capture()). apply_table takes one too
--   performance.bank_asked()     the bank asked for last, if it waits to be listed; else nil
--   performance.bank_select(b [, done])  list bank b (from 1), with no load; performance.first([done [,
--                                before]]): and then load its first performance
--   performance.reload([done])          load the current one's file again, as saved last
--   performance.save_as(default [, done])   save to the current performance's
--                                file, or as the default performance
--   performance.save_new(name [, done])  save as a new file of the bank; if
--                                it is full, of the next one with room, which
--                                done is told of ("to bank 5 User")
--   performance.delete(id [, bank [, done [, file]]])    file: as listed_file(id) gave it: only that one
--   performance.apply_table(root [, where [, done [, before]]])   a performance file's
--                                table applied, as loading a file does. where
--                                (performance.where's): the current performance
--                                and its file too, for an undone load; nil:
--                                they stay as they are
--   performance.load_tg(tg, path [, done])   a TG file into a TG
--   performance.peek(id [, done])   looks into performance id of the bank listed, which
--                                is not loaded: done(peek): { id, bank, name, path, tgs = { [n] =
--                                { name (its voice's), channel }, ... } }, for performance.take
--   performance.take(peek, list [, done])   some of its TGs into TGs here: list = { { tg = 2, to
--                                = 1 }, ... }. Those play its sound, with all its settings but the MIDI
--                                channel and device, which are its only if the TG here was off;
--                                the others play on. Its effects and modulation are not
--                                taken; the scripts it needs are loaded as well, and saved with the
--                                performance. done(ok, why, was): was, for performance.put_tgs
--   performance.tg_states(tgs)   what TGs { 1, 5 } are now, for performance.put_tgs(states [, done])
--                                (and the scripts the performance needs, load_scripts, put back too)
--   performance.export(path [, tg [, done]])  the performance, or a TG, as the
--                                patch editor's JSON
--   performance.export_current([done])   the same into M.ExportDir; returns the path
--   performance.write_file(path, text [, done])  any file, a sector a pass (jobs.write_file)
--   (The ones that can be refused at once return nil and why, and done is not
--   called; else true.)
--   performance.current(), wanted()      the current performance (the one being
--                                loaded, while one is); the one asked for last,
--                                else the current one: what a step up or down
--                                counts from
--   performance.name([id])       a performance's name; with no id the current one's, which may
--                                be of another bank than the one listed
--   performance.place()          "001:123": its bank and number
--   performance.startup_name()   that of the start-up performance (its file has it: name)
--   performance.where()          where the current performance is: { bank, id, name, title (its
--                                own name, if it has one), path (its file) }, for apply_table
--   performance.capture([step])  the settings now, as a performance file's table. step(): called
--                                often, to yield
--   performance.script_settings(name, rows, apply, changed)   a script's settings, saved
--                                with the performance (scriptdata.lua); menu.settings makes a menu of them
--   performance.set_setting(cfg, key, v)   one set as its menu item would: true, or nil and why
--   performance.setting_range(cfg, key)  a script setting's min, max, default
--
-- Files are read and written with perffile.lua. After any load, if no TG has
-- a MIDI channel, TG 1 is set to omni, so that something plays.

local native = require "native"
local trace = require "trace"
local perf = require "perffile"
local lfs = require "lfs"
local hooks = require "hooks"
local datafile = require "datafile"
local files = require "files"
local jobs = require "jobs"
local ownfile = require "ownfile"
local keep = require "kept"
local cores = require "cores"
local display = require "display"

local fault = require "fault"
local S = require "synth"
local sched = require("sched").own
local scriptdata = require "scriptdata"
local scripts = require "scripts"
local tempo = require "tempo"
local util = require "util"
local ffi = require "ffi"
local config = require "config"
local fx = require "fx"
local mutesolo = require "mutesolo"
local channels = require "channels"
local log = util.logger("performance")
-- Midi is required where used, as it requires this module; modmatrix, for its hooks are to come
-- after the others'; perfjson, as the boot does not load it.
local M = {}

local beside = files.beside             -- (for what a job wants of the card)
local Omni, Disabled = channels.Omni, channels.Disabled

-- The largest performance file read, or written (a bigger one would take the main
-- loop's passes, and Lua's memory, for minutes)
M.MaxFileSize = 1024 * 1024

-- ms after the last file that came over FTP before the bank is listed again
M.ListWaitMs = 500

-- ms the display says that a program change left the changes to a performance as they are
M.KeptMs = 1500

-- ms the output fades out before a performance is applied, and in after
-- (a mirror of performance.fade_ms: M.configure); 0: no fade, and the
-- notes go on
M.fade_ms = config.default("performance.fade_ms")
-- The effects' tails ring on meanwhile (a mirror of performance.tails)
M.tails = config.default("performance.tails")


---------------------------------------------------------------------------
-- State

local st = {
  banks = nil,          -- perf.list_banks(); nil: no performance directory
  bank = 1,             -- the bank listed in perfs (from 1)
  perfs = { names = {}, files = {}, last = 0 }, -- the bank's performances
  -- the current performance: its bank, number, name (title: its own, if that is not its file's) and file (none: it was deleted), set
  -- whole (a later bank change does not move it: Save writes to this file)
  now = { bank = 1, id = 1, name = perf.DefaultName, path = nil },
  -- program changes on it select performances (performance.select_channel)
  select_channel = config.default("performance.select_channel"),
  bank_msb = 0,         -- its bank MSB
  startup = nil,        -- the start-up performance's own name
}
M.state = st

-- The files that a save must not write over: [path] = why (one that did not load)
local unread = {}
local safe_name                 -- (below)
local HalfLoaded = "it did not load to its end"

local function strace(fmt, ...)
  trace.write("synth", fmt, ...)
end


---------------------------------------------------------------------------
-- Queries

-- A performance file "000003_.lua" has the name "": it is valid, and is
-- shown as "Perf000003"
local function valid(id)
  return id >= 1 and id <= perf.PerBank and st.perfs.names[id] ~= nil
end

local function bank_valid(b)
  return st.banks ~= nil and b >= 1 and b <= perf.MostBanks and st.banks.names[b] ~= nil
end

function M.current()
  return st.now.id
end

function M.wanted()
  local asked = jobs.asked("select")
  return asked and asked.arg.id or st.now.id
end

function M.where()
  return util.copy(st.now)
end

function M.last()
  return st.perfs.last
end

function M.valid(id)
  return valid(id)
end

function M.name(id)
  if id == nil then return st.now.title or st.now.name end
  if st.bank == 1 and id == 1 then return M.startup_name() end
  local name = st.perfs.names[id]
  if name == "" then return ("Perf%06d"):format(id) end
  return name or ""
end

-- What Overwrite writes over: the current performance's file, by its name (what plays may be called otherwise: the
-- patch editor sent it)
function M.file_name()
  if st.now.path == perf.DefaultFile then return M.startup_name() end
  return safe_name(st.now.title or "") == st.now.name and st.now.title or st.now.name
end

function M.startup_name() return st.startup or perf.DefaultName end

function M.bank()
  return st.bank
end

-- The bank of the performance loaded last (M.bank: the one listed, which
-- may be another: the menus list a bank before one of its performances is
-- chosen, with performance.select_to_load)
function M.loaded_bank()
  return st.now.bank
end

-- "001:123", the bank and the number of the one that plays, as a program change needs them
function M.place() return ("%03d:%03d"):format(st.now.bank, st.now.id) end

function M.last_bank()
  return st.banks and st.banks.last or 0
end

function M.bank_valid(b)
  return bank_valid(b)
end

function M.bank_name(b)
  return bank_valid(b) and st.banks.names[b] or ""
end

-- The number a new performance gets: after the bank's last, or the first
-- gap if the bank is full to its end; nil if it is full
local function free_number()
  if not st.banks then return nil end
  if st.perfs.last < perf.PerBank then return st.perfs.last + 1 end
  for i = 1, perf.PerBank do
    if not st.perfs.files[i] and not (st.bank == 1 and i == 1) then return i end
  end
end

-- The name offered for a new performance: its own (the patch editor's), or TG 1's voice's, or "Perf000005" if that has none; with a number after it
-- if one in the bank is called that already ("BRASS   1 2")
function M.new_name()
  local own = st.now.title ~= M.startup_name() and st.now.title
  local name = safe_name(own or S.voice_name(1)):match("^%s*(.-)%s*$")
  if name == "" then name = ("Perf%06d"):format(free_number() or st.perfs.last + 1) end
  local there = {}
  for id = 1, perf.PerBank do
    if valid(id) then there[M.name(id):lower()] = true end
  end
  local free, n = name, 1
  while there[free:lower()] do
    n = n + 1
    local number = " " .. n
    free = name:sub(1, M.NameSize - #number):match("^(.-)%s*$") .. number
  end
  return free
end

local startup = false           -- the start-up performance waits to be applied (M.apply_startup)
local booted = false            -- the first performance applied (a boot mark)

-- Something is being done or waits to be, a file's write too (the console holds back its
-- commands meanwhile)
function M.busy() return startup or jobs.busy() end

-- A performance is being loaded, or waits to be: the settings are part the
-- old one's, part the new one's (so not to be kept: M.capture)
function M.loading() return startup or jobs.loading() end

---------------------------------------------------------------------------
-- Requests

M.Replaced = "another was asked for"

local Do                        -- [kind] = fn(arg): what each does (below)

-- The kinds that put a performance, or part of one, into the synthesizer (delete: the
-- bank's first one)
local Loads = { apply = true, reload = true, select = true, delete = true, take = true, put_tgs = true }

-- What a request takes the place of (see the top): the places in jobs.waiting, last first
local Same = { bank = "any", peek = "any", apply = "any", save = "alike", reload = "alike", list = "alike" }
local function replaced(kind, arg)
  local list, out = jobs.waiting, {}
  if kind ~= "select" then
    local top = list[#list]
    if top and top.kind == kind and (Same[kind] == "any" or Same[kind] and top.arg == arg) then out[1] = #list end
    return out
  end
  local bank = false
  for i = #list, 1, -1 do
    local k = list[i].kind
    if k == "bank" and not bank then
      bank = true
    elseif k == "bank" or k == "select" then
      out[#out + 1] = i
    else
      break
    end
  end
  return out
end

local ensure_playable

-- (what M.watch_load gave, told once: also by a load that an error ended)
local watching
local function watch(id) watching = M.watch_load and M.watch_load(id) end
local function watched(ok)
  local ended = watching
  watching = nil
  if ended then ended(ok) end
end

-- What a load, or an undo of one, that failed part way leaves: heard again (the start-up's:
-- every TG was still off)
local function failed()
  startup = false
  watched(false)
  S.set_fade(1, M.fade_ms)
  ensure_playable()
end

local function request(kind, arg, done, before, first)
  local gone = {}
  for _, i in ipairs(first and {} or replaced(kind, arg)) do gone[#gone + 1] = table.remove(jobs.waiting, i) end
  if kind == "apply" and gone[1] and not arg.where then arg.where = gone[1].arg.where end
  jobs.add({ kind = kind, arg = arg, done = done, load = Loads[kind], failed = failed, fn = function()
    if before then before() end
    return Do[kind](arg)
  end }, first)
  for i = #gone, 1, -1 do jobs.tell(gone[i], nil, M.Replaced) end
  return true
end

-- The bank that the latest request for one waits to list, by itself or with its performance; nil: none waits
function M.bank_asked()
  for i = #jobs.waiting, 0, -1 do
    local job = i > 0 and jobs.waiting[i] or jobs.doing
    local bank = job and (job.kind == "bank" and job.arg or job.kind == "select" and job.arg.bank)
    if bank then return bank end
  end
end

-- What the menus do as a performance is loaded that they did not ask for (a button's, MIDI's, a script's):
-- fn(id) runs before anything of it is changed (it may yield), and what it gives, fn(ok), once it is loaded
M.watch_load = nil

function M.select(id, done, before, bank)
  if id then strace("perf_set id=%u", id) end
  return request("select", { id = id, bank = bank or M.bank_asked(), watched = not before }, done, before)
end

function M.bank_select(b, done)
  strace("perf_bank_set id=%u", b)
  request("bank", b, done)
  return true
end

-- Loads the current performance's file again, as it was saved last: true, or
-- nil and why (it has no file)
function M.reload(done)
  if not st.now.path then return nil, "the performance has no file yet" end
  request("reload", true, done)
  return true
end

-- Whether what plays differs from its file: done(true, nil, it does)
function M.ask_edited(done)
  request("edited", true, done)
end

-- Load the bank's first performance after the next bank select: true, or nil
-- and why (none is asked for)
function M.first(done, before)
  if not jobs.asked("bank") then return nil, "no bank asked for" end
  return M.select(nil, done, before)
end

-- Saves the performance: to its file, or as the default performance.
-- True (it is done in the next passes), or nil and why.
local NoBanks = "no performance banks on the card"
function M.save_as(default, done)
  if not st.banks then return nil, NoBanks end
  request("save", default and true or false, done)
  return true
end

-- Saves the performance as a new file of the bank, named name: true,
-- or nil and why
function M.save_new(name, done)
  strace("perf_name name=%s", name)
  if not st.banks then return nil, NoBanks end
  request("save_new", name:match("^(.-) *$"), done)     -- (trailing spaces off: all spaces, "")
  return true
end

-- Deletes performance id of the bank: true, or nil and why
-- (bank: the bank it is in, if not the one listed: refused if another is
-- listed when the job runs, as a bank select may come meanwhile. file: the name of the file that is meant
-- (M.listed_file), if it was asked about: refused if the number has another by now)
function M.delete(id, bank, done, file)
  strace("perf_delete id=%u", id)
  if not st.banks then return nil, NoBanks end
  bank = bank or st.bank
  if bank ~= st.bank or not valid(id) then
    return nil, ("performance %s: not in this bank"):format(tostring(id))
  end
  request("delete", { id = id, bank = bank, file = file }, done)
  return true
end

-- The name of the file of performance id of the bank listed; nil if there is none
function M.listed_file(id) return st.perfs and st.perfs.files[id] end

-- The performance select channel (performance.select_channel): MIDI's
-- program changes on it select performances, and its bank select chooses
-- the bank (MIDI data, from 0: bank MSB * 128 + LSB + 1, program + 1)
function M.select_channel()
  return st.select_channel
end

local clamp = util.clamp

-- What MIDI asked for is not on the card (else nobody knew why the sound was another, or the same)
local function not_there(what)
  log.warn("program change: %s", what)
  display.message("Perf", what, "Not loaded", M.KeptMs, true)
end

-- Chooses a performance bank (from 1), as MIDI or the menus do: the
-- bank is listed (and its first performance loaded, after M.first())
function M.choose_bank(b)
  strace("bank_perf bank=%u", b)
  st.refused_bank = not bank_valid(b) and st.banks and b or nil
  if st.refused_bank then not_there(("No bank %d"):format(b))
  else
    M.bank_select(b)
    S.parameter_changed()
  end
end

-- The bank last chosen: the one listed, once it is
function M.chosen_bank()
  return M.bank_asked() or st.bank
end

function M.bank_msb(v)
  strace("bank_msb_perf msb=%u", v)
  st.bank_msb = clamp(v, 0, 127)
end

function M.bank_lsb(v)
  strace("bank_lsb_perf lsb=%u", v)
  M.choose_bank(st.bank_msb * 128 + clamp(v, 0, 127) + 1)
end

function M.program(pgm)
  strace("program_perf pgm=%u", pgm)
  if st.select_channel ~= Disabled then
    -- (its number is one of a bank that is not there: not the same number of the bank before)
    if st.refused_bank then
      not_there(("No bank %d"):format(st.refused_bank))
    -- (a bank just chosen is listed in a later pass: do_select looks there)
    elseif jobs.asked("list") or M.bank_asked() or valid(pgm + 1) then
      strace("perf_set id=%u", pgm + 1)
      request("select", { id = pgm + 1, bank = M.bank_asked(), keep_edits = true, watched = true })
    else
      not_there(("No number %d"):format(pgm + 1))
    end
    S.parameter_changed()
  end
end

---------------------------------------------------------------------------
-- Doing the requests. Each function runs in a coroutine; yield() ends a
-- step.

local yield = coroutine.yield

-- Performance id of the bank listed is the current one
local function set_performance(id)
  st.now = { bank = st.bank, id = id, name = M.name(id),
             path = perf.performance_path(st.banks, st.perfs, st.bank, id) }
end

-- Selects a bank: only a valid bank is listed
local function set_bank(b)
  if bank_valid(b) then
    local perfs = beside(perf.list_performances, st.banks, b)
    st.bank, st.perfs = b, perfs        -- (both at once: the menus look meanwhile)
    st.refused_bank = nil
  end
end

-- Before a performance is applied. Its TGs change over several main-loop
-- passes, and a voice changed under a sounding note can crack: so the output
-- fades out first, then the notes stop and the effects' tails (of the
-- performance before) are cleared; or, with performance.tails, the notes alone fade, and
-- the tails ring on. Without a fade, the notes go on. Either
-- way the controllers come to rest: a wheel left up does not carry its
-- modulation into the new performance.
local function quiet()
  local ms = booted and M.fade_ms or 0          -- (at the boot nothing sounds yet)
  if ms > 0 then
    local tails = M.tails
    S.set_fade(0, ms, tails)
    -- if the audio is not running, the fade does not move: not for ever
    local now = sched.now
    local limit = now() + (2 * ms + 50) * 1000
    while not S.fade_over() and now() < limit do
      yield("fade out")
    end
    -- (not midi.panic: C++ takes that for the player's, and aborts a
    -- recording's save: record.abort_on_panic)
    for t = 1, native.md_tg_count() do
      native.md_tg_reset_controllers(t)
      S.silence(t)
    end
    if not tails then native.md_fx_clear() end
  else
    for t = 1, native.md_tg_count() do native.md_tg_reset_controllers(t) end
  end
  require("modmatrix").rest()
end

-- What the performance loaded has of its own that is not understood (perf.parse's
-- kept), and its game controller bindings if they are not valid: for a save
local root_kept, refused_pads

-- The performance's own sections, past its TGs, in the order they are
-- applied: { name, apply = fn(value in perf.parse's form), gather = fn()
-- -> that value for saving }. A module or a script may add one (its file
-- form: perf.Tables or perf.extra_schema, or the performance.load and
-- performance.save hooks).
M.Sections = {
  { "name",             -- (that of a file in a bank is its file's: reload)
    apply = function(v) v = v:gsub("%c", " ") st.now.title = v ~= "" and v or nil end,
    gather = function() return st.now.title or "" end },
  { "effects",          -- the settings', with the performance's own values
    apply = function(v)
    for _, name in ipairs(fx.apply(v)) do
      fault.warn("performance", ("effects.%s: not an effect parameter, or not a value of it: ignored"):format(name))
    end
    end,
    gather = function() return fx.saved() end },
  { "midi_thru",                -- MIDI thru route 1: the performance's, else the settings'
    apply = function(thru)
    local midi = require "midi"
    if thru.from == "off" then
      midi.set_thru(1)
    elseif thru.from ~= "" and thru.to ~= "" then
      midi.set_thru(1, thru.from, thru.to)
    else
      midi.set_thru(1, midi.thru_settings[1][1], midi.thru_settings[1][2])
    end
    end,
    gather = function()         -- (if not as the settings have it)
    local midi = require "midi"
    local thru, set = midi.thru[1], midi.thru_settings[1]
    if thru[1] == set[1] and thru[2] == set[2] then return { from = "", to = "" } end
    return { from = thru[1] ~= "" and thru[1] or "off", to = thru[2] }
    end },
  { "tempo",            -- the performance's tempo, else the settings'
    apply = function(v) tempo.apply(v) end,
    gather = function() return tempo.saved() end },
  { "time_signature",   -- the same of its bars
    apply = function(v) tempo.apply_signature(v) end,
    gather = function() return tempo.saved_signature() end },
  { "mod",              -- its modulation (none if it has none)
    apply = function(v) require("modmatrix").set(v) end,
    gather = function() return require("modmatrix").get() end },
  { "gamepad",          -- its game controller bindings, over the settings'
    apply = function(v)
    local ok, why = require("gamepad").set_bindings(v, "performance")
    if not ok then
      require("gamepad").set_bindings(nil, "performance")       -- (not the ones before)
      fault.warn("performance", "gamepad: " .. tostring(why))
    end
    refused_pads = not ok and v or nil
    end,
    gather = function() return require("gamepad").bindings("performance") or refused_pads end },
  { "load_scripts",     -- the scripts it needs: loaded before it is
    apply = function() end,     -- applied (need_scripts), so they see it
    gather = function() return M.load_scripts end },
}

---------------------------------------------------------------------------
-- What scripts keep with a performance (scriptdata.lua)

M.script_settings = scriptdata.settings
M.set_setting = scriptdata.put
M.setting_range = scriptdata.range

-- The scripts the current performance needs (its load_scripts)
M.load_scripts = ""

-- The performance loaded last, as the performance.load hook had it
-- ({ p, root }), for the scripts loaded after it; and whether another is being read
local last_load = nil
local preparing = false

-- Loads the scripts a performance needs (scripts.need), before the
-- performance.load hook, so that they see its data (its scripts table),
-- and unloads those the one before needed and this one does not
local function need_scripts(names)
  M.load_scripts = names
  for _, problem in ipairs(scripts.need(M.load_scripts)) do
    fault.warn("performance", "load_scripts: " .. problem)
  end
end

-- Sets the scripts the current performance needs (saved with it), and
-- loads them as a performance's would be; returns what went wrong
function M.set_load_scripts(names)
  local t = {}
  for name in tostring(names or ""):gmatch("%S+") do t[#t + 1] = name end
  M.load_scripts = table.concat(t, " ")
  return scripts.need(M.load_scripts)
end

-- last_load, with the scripts' data as saved since
local function loaded_again()
  local p, root = last_load[1], last_load[2]
  p.scripts, root.scripts = scriptdata.get(), scriptdata.get()
  return p, root
end

-- After a System Reset (scripts.reset): the scripts the performance needs
-- loaded again, then the performance.load hook run as when it was loaded,
-- so the scripts are as they were then (as at boot)
function M.scripts_again()
  for _, problem in ipairs(scripts.need(M.load_scripts)) do
    fault.warn("performance", "load_scripts: " .. problem)
  end
  if last_load then hooks.run("performance.load", loaded_again()) end
  scriptdata.apply()
end

-- A script was loaded (scripts.lua): its performance.load handlers run, as they would have
-- if it had been there when the performance was (which may have data of its own for it, or
-- one that is being read runs them itself)
function M.script_loaded(name)
  if not last_load or preparing then return end
  for _, e in ipairs(hooks.lists["performance.load"] or {}) do
    if e.owner == name and not hooks.call(e, "performance.load handler " .. hooks.describe(e), e.fn, loaded_again()) then
      hooks.off("performance.load", e.fn, name)
    end
  end
end

-- What a save of TG t is to put back (synth.keep): what perf.parse kept of its file,
-- and each setting the synthesizer took as another value (a bank that is not on the
-- card, a response no script has defined). The voice's own (core.VoiceKeys) are compared
-- only if its file's could not be used, or it is the voice of a bank that is not there:
-- then all are as that file has them, while the voice in its place is not touched
--   others: those settings, { path, the file's value, the one taken } each, or nil
-- Whether TG t plays its bank's voice: tg (perf.parse's form) has none of its own
local function from_bank(t, tg)
  return util.same(tg.voice_data, perf.row(t, "voice_data")[3])
end

-- [tg] = the voice that a load took from the TG's bank, as its file has none: to see later whether it
-- was changed (edited)
local bank_voices = {}
local function voice_now(t)
  local voice = {}
  for name in pairs(cores.of(t).VoiceKeys) do voice[name] = S.get(t, name) end
  return voice
end

local function keep_tg(t, tg, others)
  if not others and not tg.kept and not tg.voice_kept then return S.keep(t) end
  local lists = { settings = util.copy(tg.kept), voice = util.copy(tg.voice_kept) or {} }
  for _, other in ipairs(others or {}) do
    local path, want, got = other[1], other[2], other[3]
    local of_voice = perf.VoicePaths[path]
    local list = of_voice and lists.voice.tg or not of_voice and lists.settings or {}
    local entry
    for _, e in ipairs(list) do if table.concat(e.path, ".") == path then entry = e end end
    if not entry then
      keep.add(list, perf.keys_of(path), want)
      entry = list[#list]
    end
    if entry then entry.used = got end
    if of_voice then lists.voice.tg = list else lists.settings = list end
    if path == "bank" and from_bank(t, tg) and not lists.voice.whole then
      lists.voice.whole = {}
      for name in pairs(cores.of(t).VoiceKeys) do lists.voice.whole[name] = tg[name] end
    end
  end
  if lists.voice.whole then
    lists.voice.whole.was = voice_now(t)
  end
  S.keep(t, lists.settings, next(lists.voice) and lists.voice or nil)
end

-- tg (perf.parse's form) for a TG that plays core now, not its own: now's voice and settings at
-- their defaults, and what the file has of its own synth kept, as that of a synth this kernel
-- has not, so that a save has it
local function on_another(tg, now)
  local own, sound = perf.schemas[cores.of_file(tg)], {}
  local was = perf.whole_voice(tg)
  for _, row in ipairs(own) do
    local v = perf.lookup(was, row[1])
    if own.mine[row[1]] and not util.same(v, row[3]) then perf.put(sound, row[1], v) end
  end
  keep.merge(tg.voice_kept and tg.voice_kept.tg, sound)
  local core, kept = {}, {}             -- (with the sounds of others that it had)
  for _, e in ipairs(tg.kept or {}) do
    if e.path[1] == "core" and type(e.raw) == "table" then core = util.copy(e.raw)
    elseif e.path[1] ~= "synth" then kept[#kept + 1] = util.copy(e) end
  end
  local other = cores.of_file(tg)
  if other.own_table then
    other.own_table(sound)
    for name, t in pairs(sound.core or {}) do core[name] = t end
  else
    core["."] = sound                   -- (the DX7's: beside the host's)
  end
  local out = util.copy(tg)
  out.synth, out.voice_kept = now.Name, nil
  out.kept = keep.add(keep.add(kept, { "core" }, core), { "synth" }, other.Name)
  for _, row in ipairs(perf.schemas[now]) do
    if perf.schemas[now].mine[row[1]] then perf.put(out, row[1], util.copy(row[3])) end
  end
  keep.settle(out.kept, out)
  return out
end

-- A TG's settings (perf.parse's form) into the synthesizer. One that cannot
-- be set is said; a bank not on the card is bank 1 (not the bank of the
-- performance before, so that a file always sounds the same). If the file has the voice itself, it sounds as it
-- was saved: most name a bank of their maker's card. That is no problem, a line of the log (missing: it goes in there)
local function apply_tg(t, tg, missing)
  local playing = t <= native.md_tg_count()
  local others
  -- (the synth first: what the rest are is its)
  if playing then
    local ok, why = S.load_synth(t, tg.synth)
    if not ok then
      fault.warn("performance", why)    -- (no memory: the one it had plays)
      tg = on_another(tg, cores.of(t))
    end
  end
  S.set_all(t, tg, playing and function(path, why)
    if path == "bank" then
      S.bank_select(t, 1)
      why = why .. ": bank 1 is used"
      if not from_bank(t, tg) then
        if missing then missing[#missing + 1] = ("TG%d %s"):format(t, tostring(tg.bank)) end
        return
      end
    end
    fault.warn("performance", ("TG%d: %s"):format(t, why))
  end)
  for _, row in ipairs(perf.schemas[cores.of(t)]) do
    local path = row[1]
    if playing and not cores.of(t).VoiceKeys[path] then       -- (what the synthesizer has now)
      local want, got = perf.lookup(tg, path), S.get(t, path)
      if got ~= want and not util.same(got, want) then
        others = others or {}
        others[#others + 1] = { path, want, got }
      end
    end
  end
  if playing then
    keep_tg(t, tg, others)
    bank_voices[t] = from_bank(t, tg) and voice_now(t) or nil
  end
end

-- A TG's settings from the synthesizer, in perf.parse's form
local function gather_tg(t)
  local tg = {}
  for _, row in ipairs(perf.schemas[cores.of(t)]) do perf.put(tg, row[1], S.get(t, row[1])) end
  tg.kept, tg.voice_kept = S.kept(t)
  return tg
end

-- Applies a performance (perf.parse's form), one TG per step (those past
-- this Pi's count play nothing: a save has them from the file)
local function apply(p)
  quiet()
  mutesolo.clear()              -- (heard as it was saved: a mute is of the one before)
  local missing = {}
  for t = 1, native.md_tg_count() do
    apply_tg(t, p.tg[t], missing)
    yield("apply TG")
  end
  if missing[1] then log("voice banks that are not on the card, the voices from the file: %s", table.concat(missing, ", ")) end

  root_kept = p.kept
  for _, section in ipairs(M.Sections) do
    fault.call("performance: " .. section[1], section.apply, p[section[1]])
  end
  -- back in if faded at all (performance.fade_ms set to 0 while it
  -- loaded left it silent)
  if S.faded() then S.set_fade(1, M.fade_ms) end
  S.display_changed()
  if not booted then
    booted = true
    native.md_boot_mark("performance applied")
  end
  scriptdata.apply()
  hooks.run("performance.applied", p)
end

-- A file's contents, or nil and why (over M.MaxFileSize: not read)
local function read_file(path)
  local text, why, code = beside(datafile.read, path, M.MaxFileSize)
  if text then return text end
  if code == files.Large then return nil, ("is over %d bytes (performance.MaxFileSize)"):format(M.MaxFileSize) end
  return nil, "cannot be read: " .. tostring(why)
end

-- What is in the files, as they were last loaded or saved: [path] = a hash. A file may be sent, renamed or
-- replaced at any time, over FTP too, while its performance plays or is a step to undo; a save looks here first
local on_card = {}
local function hash(text) return util.fnv1a(ffi.cast("const uint8_t *", text), #text) end

-- Whether the file at path is another than it was (one that is there and cannot be read, or is too large, is)
local function is_another(path)
  if not on_card[path] then return false end
  local text = read_file(path)
  if text then return hash(text) ~= on_card[path] end
  return not beside(lfs.absent, path)
end

-- The current performance's file, looked for if it is gone (renamed, or given another number: known by what is in
-- it): where it is, or where it can be written again; or nil and why it is not to be written
local function own_file()
  local now, path = st.now, st.now.path
  if not path or path == perf.DefaultFile or not beside(lfs.absent, path) then
    if path and is_another(path) then
      return nil, path:match("[^/]*$") .. " is another than was loaded: load it, or save as new"
    end
    return path
  end
  if now.bank > perf.Banks and not bank_valid(now.bank) then
    return nil, "the USB drive it is from is not here: save as new"
  end
  local list = beside(perf.list_performances, st.banks, now.bank)
  -- (first those of its number or its name; then every other: both may be new)
  for _, likely in ipairs { true, false } do
    for n in pairs(list.files) do
      if (n == now.id or list.names[n] == now.name) == likely then
        local there = perf.performance_path(st.banks, list, now.bank, n)
        local text = read_file(there)
        if text and on_card[path] == hash(text) then
          on_card[there] = on_card[path]
          now.path, now.id, now.name, now.title = there, n, list.names[n], nil
          S.display_changed()
          return there
        end
        yield("look for its file")
      end
    end
  end
  if list.files[now.id] then return nil, ("%s has its number now: save as new"):format(list.files[now.id]) end
  return path
end

-- A performance file's table parsed (in steps), what was not as given
-- said (where: the file's name), its scripts loaded (first: its voices may
-- name a wave they define) and the performance.load hook run: perf.parse's
-- form, ready to apply. back: a table put back (an undo, a checkpoint), which has what
-- its file had: not said again if it was the last thing said
local last_said = nil
-- STEPS: 1 the scripts it needs, 2 read and checked, 3 the hooks told; cut: none (RAM); retry: a mistake in 2 puts the scripts back
local function prepare(root, where, back)
  local data, names = scriptdata.get(), M.load_scripts
  preparing = true
  scriptdata.set(root.scripts)
  need_scripts(perf.check("load_scripts", root.load_scripts) or "")
  yield("scripts")
  local ok, p, _, warnings = pcall(perf.parse, root, native.md_tg_count(), function() yield("parse TG") end)
  if not ok then                        -- (all is as it was)
    preparing = false
    scriptdata.set(data)
    need_scripts(names)
    error(p, 0)
  end
  if #warnings > 0 then             -- (perffile: one named alone was not valid: its default)
    local text = table.concat(warnings, ", ")
    if not back or text ~= last_said then
      fault.warn(where, ("not as given: %s (one named alone: not valid, its default used; a save keeps what the file had)")
        :format(text))
    end
    last_said = text
  end
  last_load, preparing = { p, root }, false
  hooks.run("performance.load", p, root)
  return p
end

-- perf.load, in steps
local function load_file(path)
  local text, why = read_file(path)
  if not text then return nil, why end
  on_card[path] = hash(text)
  local root, err = perf.run(text, path)
  yield("run")
  if not root then return nil, err end
  require("stick").came_from(path)      -- (its samples are there too)
  local p = prepare(root, path:match("[^/]*$"))
  yield("settings")
  return p
end

-- If no active TG has a MIDI channel, TG 1 goes to omni
function ensure_playable()
  for t = 1, native.md_tg_count() do
    if S.channel(t) ~= Disabled then return end
  end
  S.set(1, "channel", Omni)
end

-- Loads the current performance's file (whatever bank is listed now) and
-- applies it to the TGs. One that cannot be read or parsed is not applied
-- (the settings stay as they were) and is logged: nil, why and true (said) then.
local function reload()
  local path = tostring(st.now.path)
  local file = path:match("[^/]*$")
  local ok, p, err = fault.call("performance: " .. file, load_file, path)
  if p then
    unread[path] = HalfLoaded           -- (an error in apply: what plays is of two performances)
    apply(p)
    if st.now.path == perf.DefaultFile then st.startup = st.now.title
    elseif safe_name(st.now.title or "") ~= st.now.name then st.now.title = nil end     -- (its file was renamed since)
  elseif ok then
    fault.warn(file, err)
  else                                  -- (said; nothing is applied yet)
    p, err = nil, "failed"
  end
  ensure_playable()
  unread[path] = not p and err or nil
  if not p then return nil, err, true end
  return true
end

-- The synthesizer's settings as a performance (perf.parse's form), the
-- scripts' additions (scriptdata.gather), and how many TGs it has: this Pi's,
-- or more if the performance loaded has them, kept as its file had them (one
-- made for 16 TGs, saved on a Pi that plays 8, keeps its 16). step, if given,
-- is called after each TG (to yield).
local function gather(step)
  local p, count = { tg = {} }, native.md_tg_count()
  for t = 1, count do
    p.tg[t] = gather_tg(t)
    if step then step() end
  end
  local file = last_load and type(last_load[2].tg) == "table" and last_load[2].tg or {}
  for t = perf.tg_count(file, count), count + 1, -1 do
    p.tg[t] = last_load[1].tg[t] or {}
  end
  count = #p.tg
  for _, section in ipairs(M.Sections) do p[section[1]] = section.gather() end
  p.kept = root_kept
  return p, scriptdata.gather(p), count
end

-- The synthesizer's settings now as a performance file's text (each
-- voice_data as hex): what saving would write, to keep beside a recording
-- (record.lua) or load again as a performance
function M.text(step)
  local p, extra, count = gather(step)
  return perf.serialize(p, count, extra, step, true)
end

-- The synthesizer's settings now, as a performance file's table (what
-- saving would write, as data, but each voice_data as hex: a voice
-- table for each TG would hold up the main loop): to keep, change,
-- serialize or apply
function M.capture(step)
  local p, extra, count = gather(step)
  return util.copy(perf.table(p, count, extra, "hex", step))
end

M.write_file = jobs.write_file

-- A performance (gather's) as the patch editor's JSON (perfjson.lua)
local function json_text(p, extra, count, name, step)
  local perfjson = require "perfjson"
  return perfjson.text("performance", perfjson.performance(p, extra, count, name, step), step)
end

-- The performance, or TG tg, as the patch editor's JSON (perfjson.lua),
-- each voice a voice table: the text. step, if given, is called often (to yield, if it has
-- taken long enough)
function M.export_text(tg, step)
  if tg then
    local perfjson = require "perfjson"
    return perfjson.text("tg", perfjson.tg(gather_tg(tg)))
  end
  local p, extra, count = gather(step)
  p.effects = fx.whole()                -- (its settings are not the editor's, nor another Pi's)
  return json_text(p, extra, count, M.name(), step)
end

-- Writes M.export_text(tg) to path (as M.write_file: gathered, too, in the
-- next passes)
function M.export(path, tg, done)
  return M.write_file(path, function()
    beside(lfs.mkdirs, path:match("^(.*)/[^/]*$") or "")
    return M.export_text(tg, jobs.pause("export"))
  end, done)
end

-- The characters FAT forbids in a file name (besides control characters),
-- and the most a name typed in the menus has
M.Forbidden = '\\/:*?"<>|'
M.NameSize = 14

-- A name as part of a file name: no characters FAT forbids
function safe_name(name)
  return (tostring(name):gsub("[%c" .. M.Forbidden:gsub("%p", "%%%0") .. "]", "_"))
end

-- The folder the Save menu's Export writes to
M.ExportDir = "SD:/export"

-- Exports the performance to M.ExportDir, as its name .json (the menu's
-- Export). Returns the file's path.
function M.export_current(done)
  -- (the bank and the number too: every bank's "Pad" was the same file)
  local path = ("%s/%03d_%06d_%s.json"):format(M.ExportDir, st.now.bank, st.now.id,
    safe_name(M.name()))
  M.export(path, nil, done)
  return path
end

-- Saves the performance as it is now on a USB drive ("USB:"), as a new file of a bank of its own there: for what the
-- card cannot take (menu/box.lua: before the restart that unlocks it). done as M.save_new's. Returns the file's path,
-- or nil and why (then done is not called)
M.AsideBank = "001_Before Unlock"
function M.save_aside(root, done)
  local dir, name, n = ("%s/performance/%s"):format(root, M.AsideBank), safe_name(M.name()), 1
  local taken = {}
  local read, why = lfs.each(dir, function(file) taken[tonumber(file:match("^(%d+)_")) or 0] = true end)
  if not read and not lfs.absent(dir) then return nil, why end          -- (else a number might only seem free)
  while taken[n] do n = n + 1 end
  local path = ("%s/%06d_%s%s"):format(dir, n, name, perf.Extension)
  M.write_file(path, function()
    beside(lfs.mkdirs, dir)
    return M.text(jobs.pause("save"))
  end, done)
  return path
end

-- Puts a TG file (the editor's JSON: perfjson.lua) into TG t; the others
-- play on. Returns true, or nil and why it was not.
function M.load_tg(t, path, done)
  if not (t >= 1 and t <= native.md_tg_count()) then return nil, "no TG " .. tostring(t) end
  local text, err = datafile.read(path)
  if not text then return nil, err end
  local tg
  tg, err = require("perfjson").read(text, "tg")
  if not tg then return nil, err end
  local p, _, warnings = perf.parse({ tg = { tg } }, 1)
  if #warnings > 0 then
    fault.warn(path:match("[^/]*$"), "not as given: " .. table.concat(warnings, ", "))
  end
  return request("put_tgs", { [t] = p.tg[1], playable = true }, done)
end

-- Looks into a performance without loading it
function M.peek(id, done)
  if not valid(id) then return nil, ("no performance %s in this bank"):format(tostring(id)) end
  request("peek", { id = id, bank = st.bank, name = M.name(id),
                    path = perf.performance_path(st.banks, st.perfs, st.bank, id) }, done)
  return true
end

-- Some of its TGs into TGs here
function M.take(peek, list, done)
  if type(peek) ~= "table" or not peek.p then return nil, "not a performance looked into" end
  local taken = {}
  for _, x in ipairs(list) do
    local why
    if not peek.tgs[x.tg] then why = ("%s has no TG%s"):format(peek.name, tostring(x.tg))
    elseif type(x.to) ~= "number" or x.to < 1 or x.to > native.md_tg_count() or x.to % 1 ~= 0 then
      why = ("no TG %s"):format(tostring(x.to))
    elseif taken[x.to] then why = ("TG%d twice"):format(x.to) end
    if why then return nil, why end
    taken[x.to] = true
  end
  if #list == 0 then return nil, "no TG named" end
  request("take", { peek, util.copy(list) }, done)
  return true
end

function M.tg_states(tgs)
  local states = { load_scripts = M.load_scripts }
  for _, t in ipairs(tgs) do states[t] = gather_tg(t) end
  return states
end

function M.put_tgs(states, done)
  request("put_tgs", states, done)
  return true
end

-- Applies a performance file's table (M.capture's, or one a script made),
-- as loading a file does (the next main-loop passes). The current
-- performance and its file stay as they are, or are put back as they were at
-- where (M.where's: a load undone, so that Save does not write to the other
-- performance's file). Returns true, or nil and why.
function M.apply_table(root, where, done, before)
  if type(root) ~= "table" then return nil, "not a performance table" end
  return request("apply", { root = root, where = where }, done, before)
end

-- A parsed TG's voice's name (a bank's that is not on the card: none)
local function voice_name(tg)
  local core = cores.of_file(tg)
  local voice = core.json_voice(perf.whole_voice(tg))
  local name = voice and voice.name or core.functions.bank_voice_name(tg.bank, tg.voice) or ""
  return (tostring(name):gsub("%s+$", ""))
end

local function do_peek(peek)
  local text, why = read_file(peek.path)
  if not text then return nil, peek.name .. ": " .. why, true end
  local root, err = perf.run(text, peek.path)
  yield("run")
  if not root then return nil, err, true end
  peek.p = perf.parse(root, 1, function() yield("parse TG") end)
  peek.scripts = perf.check("load_scripts", root.load_scripts) or ""
  peek.tgs = {}
  local has = type(root.tg) == "table" and root.tg or {}
  for t, tg in ipairs(peek.p.tg) do
    if type(has[t]) == "table" and next(has[t]) ~= nil then
      local ok, name = fault.call("performance: " .. peek.name, voice_name, tg)
      peek.tgs[t] = { name = ok and name or "?", channel = tg.channel }
      yield("peek TG")
    end
  end
  return peek
end

-- Another's settings into TG t, whose notes end
local function put_tg(t, tg)
  S.silence(t)
  apply_tg(t, tg)
  yield("apply TG")
end

-- STEPS: 1 the scripts, 2 a TG a pass; cut after 2 (an error): the TGs done so far stay, and no undo is given; retry: takes all again
local function do_take(arg)
  local peek, list = arg[1], arg[2]
  local tgs, more = {}, M.load_scripts
  for i, x in ipairs(list) do tgs[i] = x.to end
  for name in peek.scripts:gmatch("%S+") do     -- (its voices may name a wave they define)
    if not (" " .. more .. " "):find(" " .. name .. " ", 1, true) then more = more .. " " .. name end
  end
  local was = M.tg_states(tgs)
  if more ~= M.load_scripts then need_scripts((more:gsub("^ ", ""))) end
  yield("scripts")
  for _, x in ipairs(list) do
    local tg = util.copy(peek.p.tg[x.tg])
    if was[x.to].channel ~= Disabled then
      tg.channel, tg.device = was[x.to].channel, was[x.to].device
    end
    put_tg(x.to, tg)
  end
  -- (a voice that is made of what another TG plays: of those taken with it, at its number here)
  local at = {}
  for _, x in ipairs(list) do at[x.tg] = x.to end
  for _, x in ipairs(list) do
    for _, path in ipairs(cores.of(x.to).OfTG) do
      local to = at[S.voice_number(x.to, path)]
      if to then S.voice_put(x.to, path, to) end
    end
  end
  S.display_changed()
  return true, nil, was
end

-- (as they were, or a TG file's: some TG is then to be heard)
local function do_put_tgs(states)
  if states.load_scripts and states.load_scripts ~= M.load_scripts then need_scripts(states.load_scripts) end
  for t, tg in pairs(states) do
    if type(t) == "number" then put_tg(t, tg) end
  end
  if states.playable then ensure_playable() end
  S.display_changed()
  return true
end

-- The synthesizer's settings into the file path (name: one of its own to go with them)
local function save_to(path, name)
  local p, extra, count = gather(function() yield("gather TG") end)
  p.name = name or ""
  local function step() yield("serialize TG") end
  local text
  if path:lower():match("%.json$") then -- (a file of the editor's: kept so)
    text = json_text(p, extra, count, M.name(), step)
  else
    text = perf.serialize(p, count, extra, step)
  end
  yield("serialize")
  -- (what a load would refuse is not put in the place of what it would take)
  if #text > M.MaxFileSize then
    return nil, ("not saved: over %d bytes with what its scripts keep"):format(M.MaxFileSize)
  end
  if next(extra) ~= nil and not perf.run(text, path) then
    return nil, "not saved: what its scripts keep could not be read again"
  end
  local ok, why = jobs.write_steps(path, text)
  if ok then
    scriptdata.set(util.copy(extra))
    unread[path], on_card[path] = nil, hash(text)
    require("asleft").finish()          -- (the volume too, before the power goes: required here, as it loads later)
  end
  return ok, why
end

-- CRITICAL (transaction): defaults written over a performance that did not load; held by: unread and is_another refuse; the start-up file is put aside first, and back if the write fails
local function do_save(default)
  local path = default and perf.DefaultFile or st.now.path
  if not path then return nil, "no file to save it to" end
  if not default and not unread[path] then
    local why
    path, why = own_file()
    if not path then return nil, why end
  end
  local kept                            -- (what one that is put aside is called)
  if (unread[path] or is_another(path)) and not beside(lfs.absent, path) then
    local file = path:match("[^/]*$")
    if not default then
      return nil, file .. " did not load: it is not written over. Save as new, or mend it and load it again"
    end
    local why
    kept, why = beside(ownfile.bad_name, path)
    if not kept then return nil, why end
    local ok
    ok, why = beside(lfs.replace, path, kept)
    if not ok then return nil, why end
    fault.warn(file, (unread[path] and "did not load" or "another was there") .. ": kept as " .. kept)
  end
  -- (the start-up file's name says nothing: it has the performance's own. Another's says all but what FAT forbids)
  local name = safe_name(st.now.title or "") == st.now.name and st.now.title or nil
  if path == perf.DefaultFile then name = M.name() ~= perf.DefaultName and M.name() or nil end
  local ok, why = save_to(path, name)
  if not ok then
    if kept and beside(lfs.absent, path) then beside(lfs.replace, kept, path) end      -- (as it was)
    return nil, why
  end
  if path == perf.DefaultFile then st.startup = name end
  if default then                       -- SD:/performance.lua, selected if bank 1 is listed
    set_bank(1)
    if st.bank == 1 then set_performance(1) end
  end
  st.now.title = name                   -- (nil: it is called as its file)
  return ok, why
end

-- The banks' folders, those of the drives too; as they were if the card cannot be read
local function list_banks()
  st.banks = beside(perf.list_banks, nil, require("stick").dirs("performance")) or st.banks
  yield("list banks")
end

-- A folder for bank b, listed: true, or nil and why
local function make_bank(b, name)
  local ok, why = beside(lfs.mkdir, ("%s/%03d_%s"):format(perf.Dir, b, name))
  if not ok then return nil, why end
  list_banks()
  return true
end

-- With the bank listed full, lists the next one with room, or a new one
-- (nothing is loaded: what is to be saved plays on): true and what it says,
-- or nil and why
local function bank_with_room()
  local was, listed, found, empty = st.bank, st.perfs, nil, nil
  local from = math.min(was, perf.Banks)        -- (a drive's: the card's first)
  for i = 1, perf.Banks - 1 do
    local b = (from - 1 + i) % perf.Banks + 1
    if st.banks.names[b] then
      set_bank(b)
      if not st.perfs.unread and free_number() then found = b break end
    elseif b > 1 then
      empty = empty or b
    end
  end
  if not found then
    st.bank, st.perfs = was, listed
    if not empty then return nil, "every bank is full" end
    local ok, why = make_bank(empty, "User")
    if not ok then return nil, why end
    set_bank(empty)
  end
  return true, ("to bank %d %s"):format(st.bank, M.bank_name(st.bank))
end

-- A new file for the performance: the current one once it is written. True,
-- and the bank if it is another than the one listed (that is full); or nil
-- and why
-- STEPS: 1 a folder if there is none, 2 the file (write_steps), 3 it is the current one; cut after 1: an empty bank; retry: from 2, with the number that is free
local function do_save_new(name)
  if not st.banks then return nil, NoBanks end
  if not st.banks.names[st.bank] then   -- (no folder for bank 1: files beside the folders are not listed)
    list_banks()                        -- (there now, or missed in a card error?)
    if st.banks.unread then return nil, st.banks.unread end
    if not st.banks.names[st.bank] then
      local ok, why = make_bank(st.bank, "Bank")
      if not ok then return nil, why end
    end
  end
  -- Listed again: a file that came over FTP since is not written over
  local numbered = ("Perf%06d"):format(free_number() or st.perfs.last + 1)
  st.perfs = beside(perf.list_performances, st.banks, st.bank)
  yield("list bank")
  if st.perfs.unread then return nil, st.perfs.unread end
  local other
  if not free_number() then
    local ok, said = bank_with_room()
    if not ok then return nil, said end
    other = said
  end
  local id = free_number()
  if not id then return nil, "the bank is full" end
  local index = ("%06d"):format(id)
  local called = tostring(name)
  name = safe_name(name)
  if name == called then called = nil end       -- (the file's name says it all)
  if name == "" or name == numbered then name = "Perf" .. index end
  local file = index .. "_" .. name .. perf.Extension
  local path = perf.bank_dir(st.banks, st.bank) .. "/" .. file
  local free, why = beside(lfs.absent, path)
  if not free then return nil, why or path .. ": there already" end
  local ok
  ok, why = save_to(path, called)
  if not ok then return nil, why end
  st.perfs.names[id], st.perfs.files[id] = name, file   -- as listing the bank would give it
  st.perfs.last = math.max(st.perfs.last, id)
  set_performance(id)
  st.now.title = called
  return true, other
end

-- The number of the bank's first performance, or nil
local function first_valid()
  for i = 1, perf.PerBank do
    if valid(i) then return i end
  end
end

local function do_bank(id)
  if not bank_valid(id) then
    local why = ("no bank %d"):format(id)
    log.warn("%s", why)
    return nil, why, true
  end
  set_bank(id)
  S.parameter_changed()                 -- (the menus show it)
  return true
end

-- Whether what plays differs from the current performance's file: what a save would write of each is
-- compared, a TG a step. (Asked only when a program change picks the performance that plays, so a
-- load costs nothing more, nor a change.)
-- (true too if it cannot be read, as of a drive that is out, or is in no file: nothing says that it is as it was saved)
local function edited()
  local text = st.now.path and read_file(st.now.path)
  local root = text and perf.run(text, st.now.path)
  yield("run")
  if not root then return true end
  local saved = perf.parse(root, native.md_tg_count(), function() yield("parse TG") end)
  local now, extra, count = gather(function() yield("gather TG") end)
  if #saved.tg > count then return true end
  local heard = false
  for t = 1, native.md_tg_count() do heard = heard or saved.tg[t].channel ~= Disabled end
  if not heard then saved.tg[1].channel = Omni end      -- (as ensure_playable has it)
  for t = 1, count do
    local tg, file = now.tg[t] or {}, saved.tg[t] or {}
    -- (as voice tables if not as hex: that has a byte which says nothing, and old files have any there)
    local function same()
      if util.same(perf.tg_table(tg, "hex"), perf.tg_table(file, "hex")) then return true end
      yield("compare TG")
      local text = perf.tg_table(tg, "text")
      yield("compare TG")
      return util.same(text, perf.tg_table(file, "text"))
    end
    local is = same()
    if not is and bank_voices[t] and from_bank(t, file) then    -- (the bank's voice, written out)
      for name, v in pairs(bank_voices[t]) do file[name] = v end
      is = same()
    end
    if not is then return true end
    yield("compare TG")
  end
  now.tg, saved.tg = {}, {}
  if st.now.path ~= perf.DefaultFile and safe_name(saved.name or "") ~= st.now.name then saved.name = "" end    -- (as reload has it)
  return not util.same(perf.table(now, 0, extra), perf.table(saved, 0, root.scripts))
end

-- arg: M.select's; keep_edits: the performance that plays is not loaded again over what was
-- changed in it (a DAW sends its program change at each Play). A file that does not load leaves the one loaded before as the current
-- one (Save writes there, not over the file that failed)
local function do_select(arg)   -- (a select asked meanwhile is done after)
  if arg.bank then st.refused_bank = nil end    -- (one chosen since a bank that was not there)
  if arg.bank and arg.bank ~= st.bank then
    local ok, why, said = do_bank(arg.bank)
    if not ok then return nil, why, said end
  end
  local id = arg.id
  if id == nil then
    if st.perfs and not first_valid() then return nil, "Empty: Save, New" end    -- (a new folder, to be filled)
    id = first_valid() or 1
    strace("perf_set id=%u", id)
  end
  if type(id) ~= "number" or not valid(id) then
    return nil, ("no performance %s in this bank"):format(tostring(id))
  end
  local was = st.now
  -- (one sent since, over FTP, is loaded: it is what is to be heard, and there is Undo)
  if arg.keep_edits and was.id == id and was.bank == st.bank and not (was.path and is_another(was.path)) and edited() then
    log("program change: %s plays already, and has changes that are not saved: not loaded again", M.name())
    display.message("Perf", "Edits kept", M.name(), M.KeptMs, true)
    return true
  end
  if arg.watched then watch(id) end
  set_performance(id)
  local ok, why, said = reload()
  if not ok then st.now = was end
  watched(ok)
  return ok, why, said
end

-- Deletes a performance's file; if it was the current one, the bank's first
-- performance is loaded
-- STEPS: 1 its .md-old, 2 the file, 3 the lists, 4 another loaded; cut after 1: it is there, whole; retry: from 1
-- CRITICAL (transaction): another file deleted than the one meant; held by: bank, number and file asked for are still so
local function do_delete(arg)
  if not st.banks then return nil, NoBanks end
  if arg.bank ~= st.bank then
    return nil, ("performance %d of bank %d: bank %d is listed now, not deleted")
      :format(arg.id, arg.bank, st.bank)
  end
  local id = arg.id
  if st.bank == 1 and id == 1 then
    return nil, "the default performance cannot be deleted"
  end
  if arg.file and st.perfs.files[id] ~= arg.file then
    return nil, ("%s has the number %d now: not deleted"):format(st.perfs.files[id] or "nothing", id)
  end
  local path = perf.performance_path(st.banks, st.perfs, st.bank, id)
  if beside(lfs.absent, path) then return nil, path .. ": not there" end
  -- (first what a kernel up to December 2026 may have left of it: datafile.recover would put that back)
  for _, p in ipairs { path .. datafile.Old, path } do
    if not beside(lfs.absent, p) then
      local removed, why = beside(os.remove, p)
      if not removed then return nil, why end
    end
  end
  yield("remove file")

  unread[path] = nil
  local current = path == st.now.path
  st.perfs.names[id], st.perfs.files[id] = nil, nil
  if id == st.perfs.last then
    -- the one before it that is there
    local last = 0
    for i = id - 1, 1, -1 do
      if valid(i) then last = i break end
    end
    st.perfs.last = last
  end
  if current then                               -- (else the one playing stays, edits and all)
    -- (no other to load, or it does not load: what plays plays on, with no file)
    st.now.path = nil
    local first = first_valid()
    if first then do_select { id = first } end
  end
  return true
end

local function do_apply(arg)
  local where = arg.where
  require("stick").came_from(where and where.path or st.now.path or "")         -- (an undo goes back to another's samples)
  local p = prepare(arg.root, "performance", true)
  local path = where and where.path or st.now.path
  local was = path and unread[path]
  if path then unread[path] = HalfLoaded end
  if where then                         -- (before apply: its hooks ask which one plays, as after a load)
    if where.bank ~= st.bank then set_bank(where.bank) end
    st.now = { bank = where.bank, id = where.id, name = where.name or M.name(where.id), title = where.title, path = where.path }
  end
  apply(p)
  if path then unread[path] = was end
  if not where then ensure_playable() end               -- (an undo: as it was, even if no TG had a channel)
  if where then S.display_changed() end
  return true
end

-- The banks on the card, and the performances of the one listed
local function do_list()
  st.banks = beside(perf.list_banks, nil, require("stick").dirs("performance"))
  yield("list banks")
  local came = st.refused_bank
  if came and bank_valid(came) then set_bank(came) end  -- (asked for over MIDI before it was there)
  -- (of two drives one was taken out: the other's banks have other numbers)
  local now = st.now
  if now.bank > perf.Banks and now.path and st.banks then
    for b = perf.Banks + 1, st.banks.last do
      if now.path:sub(1, #st.banks.dirs[b] + 1) == st.banks.dirs[b] .. "/" then now.bank = b end
    end
  end
  if st.bank > perf.Banks and not bank_valid(st.bank) then      -- (its drive was taken out)
    for b = 1, perf.Banks do if bank_valid(b) then set_bank(b) break end end
  end
  if bank_valid(st.bank) then
    st.perfs = beside(perf.list_performances, st.banks, st.bank)
    S.parameter_changed()               -- (the menus show their names)
  end
  if st.now.path and st.banks and beside(lfs.absent, st.now.path) then own_file() end    -- (renamed: its name)
  return true
end

Do = {
  list = do_list,
  apply = do_apply,
  peek = do_peek,
  take = do_take,
  put_tgs = do_put_tgs,
  reload = function()
    watch(st.now.id)
    local ok, why, said = reload()
    watched(ok)
    return ok, why, said
  end,
  edited = function() return true, nil, edited() end,
  save = do_save,               -- (true: as the default performance)
  save_new = do_save_new,
  bank = do_bank,
  select = do_select,
  delete = do_delete,
  startup = function()
    local ok, why, said = reload()
    startup = false
    return ok, why, said
  end,
}

-- From main.tick(): one step of the current request, or the start of the next one
M.tick = jobs.tick

---------------------------------------------------------------------------

-- From main.lua's start-up: applies the start-up performance (or sets TG 1
-- to omni if it has no MIDI channel) at once: nothing plays yet that its
-- steps would hold up
function M.apply_startup()
  startup = true
  request("startup", true, nil, nil, true)
  -- (nobody else runs in this loop: a task that is in a transfer with the card is not waited for, as it would not go on)
  local most = jobs.CardWaitUs
  jobs.CardWaitUs = 0
  repeat M.tick() until not startup
  jobs.CardWaitUs = most
  booted = true
end

-- The current performance is the default one (bank 1, performance 1:
-- performance.lua). The banks are listed in the next passes, after the
-- start-up performance (a program change that comes meanwhile waits)
function M.start(cfg)
  if not lfs.attributes(perf.DefaultFile) and lfs.attributes("SD:/performance.ini") then
    fault.warn("performance.ini", "is not read any more: convert it with tools/ini2lua.py")
  end
  st.bank = 1
  set_performance(1)
  request("list", true)
  M.configure(cfg)
  -- What came or went over FTP is listed, once no more of it has come for a moment
  local listing
  hooks.on("file.changed", function(path)
    if path:sub(1, #perf.Dir + 1):lower() ~= perf.Dir:lower() .. "/" then return end
    if listing then listing:cancel() end
    listing = sched.after(M.ListWaitMs, function() listing = nil request("list", true) end)
  end, { name = "performance", owner = false })
  hooks.on("storage.changed", function() request("list", true) end, { name = "performance", owner = false })
end

-- The settings this module reads (again when they change: config.set)
function M.configure(cfg)
  M.fade_ms, M.tails = cfg.performance.fade_ms, cfg.performance.tails
  st.select_channel = cfg.performance.select_channel
end
config.on_change({ "performance.select_channel", "performance.fade_ms", "performance.tails" }, M.configure)

return M
