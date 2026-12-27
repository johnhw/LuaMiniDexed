-- performance.lua: the performances (the banks, the performances of the
-- bank, the current one and its file) and what is done with them: select
-- and load, bank select, save, save as new, delete.
--
-- Requests are done later, from M.tick() in the main loop, first come
-- these: save, save as new, bank select (then the first performance
-- of the bank, if asked for), performance select, delete. Each runs as a
-- coroutine that does one step per main-loop pass (one TG, one directory
-- scan, one piece of a file), so MIDI is handled between the steps
-- (events.drain() comes first in main.tick()).
--
-- Every request takes an optional done(ok, why), called once when its work has
-- ended: true, or nil and why not (it failed, or a later request of its kind
-- replaced it before it began). A failure is also a Problem (fault.warn).
--
--   performance.select(id [, done])      load performance id of the bank listed
--   performance.bank_select(b [, done])  list bank b (from 1); performance.first([done]):
--                                and then load its first performance
--   performance.reload([done])          load the current one's file again, as saved last
--   performance.save_as(default [, done])   save to the current performance's
--                                file, or as the default performance
--   performance.save_new(name [, done])  save as a new file of the bank; if
--                                it is full, of the next one with room, which
--                                done is told of ("to bank 5 User")
--   performance.delete(id [, bank [, done]])
--   performance.apply_table(root [, where [, done]])   a performance file's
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
--   performance.export(path [, tg [, done]])  the performance, or a TG, as the
--                                patch editor's JSON
--   performance.export_current([done])   the same into M.ExportDir; returns the path
--   performance.write_file(path, text [, done])  any file, a sector a pass
--   (The ones that can be refused at once return nil and why, and done is not
--   called; else true.)
--   performance.current(), wanted()      the current performance (the one being
--                                loaded, while one is); the one asked for last,
--                                else the current one: what a step up or down
--                                counts from
--   performance.where()          where the current performance is: its bank, number
--                                and file, for apply_table
--   performance.capture()        the settings now, as a performance file's table
--   performance.script_settings(name, spec, apply)   a script's settings, saved
--                                with the performance (below)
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
local keep = require "kept"
local cores = require "cores"

local fault = require "fault"
local S = require "synth"
local sched = require "sched"
local scripts = require "scripts"
local tempo = require "tempo"
local util = require "util"
local config = require "config"
local fx = require "fx"
local channels = require "channels"
local log = util.logger("performance")
-- Midi and modmatrix are required where used, as they require this module;
-- perfjson too, as the boot does not load it.
local M = {}

local Omni, Disabled = channels.Omni, channels.Disabled

-- Bytes read or written per main-loop pass (one SD card sector)
M.ReadChunk = 512
M.WriteChunk = 512
-- The largest performance file read (a bigger one would take the main
-- loop's passes, and Lua's memory, for minutes)
M.MaxFileSize = 1024 * 1024

-- ms the output fades out before a performance is applied, and in after
-- (a mirror of performance.fade_ms: M.configure); 0: no fade, and the
-- notes go on
M.fade_ms = config.default("performance.fade_ms")


---------------------------------------------------------------------------
-- State

local st = {
  banks = nil,          -- perf.list_banks(); nil: no performance directory
  bank = 1,             -- the bank listed in perfs (from 1)
  loaded_bank = 1,      -- the bank of the performance loaded last
  perfs = { names = {}, files = {}, last = 0 }, -- the bank's performances
  actual = 1,           -- the current performance (from 1)
  path = nil,           -- its file, set when selected
  -- program changes on it select performances (performance.select_channel)
  select_channel = config.default("performance.select_channel"),
  bank_msb = 0,         -- its bank MSB
  chosen_bank = 1,      -- the bank chosen with it, or in the menus
}
M.state = st

-- Requests waiting for M.tick(): [kind] = { arg, done, owner, where }, the
-- latest one (a second request of a kind replaces the first), but writes, a
-- list of them done in turn (M.write_file). where: what a failure is said of.
-- M.Requests: the kinds, in the order they are done.
local pending = { write = {} }

local job = nil                 -- the coroutine of the request being done
local doing = nil               -- and the request

-- Tells whoever asked (its done, once, as its owner's)
local function finish(req, ok, why, more)
  local done = req.done
  if not done then return end
  req.done = nil
  hooks.call({ owner = req.owner, timed = false }, "performance: a request's done", done, ok, why, more)
end

local function request(kind, arg, done)
  local was = pending[kind]
  pending[kind] = { kind = kind, arg = arg, done = done, owner = hooks.owner_now() }
  if was then finish(was, nil, "another was asked for") end
end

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
  return st.banks ~= nil and b >= 1 and b <= perf.Banks and st.banks.names[b] ~= nil
end

function M.current()
  return st.actual
end

function M.wanted()
  return pending.select and pending.select.arg or st.actual
end

function M.where()
  return { bank = st.loaded_bank, id = st.actual, path = st.path }
end

function M.last()
  return st.perfs.last
end

function M.valid(id)
  return valid(id)
end

function M.name(id)
  if st.bank == 1 and id == 1 then return perf.DefaultName end
  local name = st.perfs.names[id]
  if name == "" then return ("Perf%06d"):format(id) end
  return name or ""
end

function M.bank()
  return st.bank
end

-- The bank of the performance loaded last (M.bank: the one listed, which
-- may be another: the menus list a bank before one of its performances is
-- chosen, with performance.select_to_load)
function M.loaded_bank()
  return st.loaded_bank
end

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

-- "Perf000005": the default name for a new performance
function M.new_name()
  return ("Perf%06d"):format(free_number() or st.perfs.last + 1)
end

local startup = false           -- the start-up performance waits to be applied (M.apply_startup)
local booted = false            -- the first performance applied (a boot mark)

-- Something is being done or waits to be (the console holds back its
-- commands meanwhile)
function M.busy()
  if job or startup then return true end
  if #pending.write > 0 then return true end
  for kind in pairs(pending) do
    if kind ~= "write" then return true end
  end
  return false
end

-- A performance is being loaded, or waits to be: the settings are part the
-- old one's, part the new one's (so not to be kept: M.capture)
local Loads = { apply = true, reload = true, first = true, select = true, delete = true, take = true, put_tgs = true }      -- (delete: the first one)
function M.loading()
  if startup or doing and Loads[doing.kind] then return true end
  for kind in pairs(Loads) do
    if pending[kind] then return true end
  end
  return false
end

---------------------------------------------------------------------------
-- Requests

function M.select(id, done)
  strace("perf_set id=%u", id)
  request("select", id, done)
  return true
end

function M.bank_select(b, done)
  strace("perf_bank_set id=%u", b)
  request("bank", b, done)
  return true
end

-- Loads the current performance's file again, as it was saved last: true, or
-- nil and why (it has no file)
function M.reload(done)
  if not st.path then return nil, "the performance has no file yet" end
  request("reload", true, done)
  return true
end

-- Load the bank's first performance after the next bank select: true, or nil
-- and why (none is asked for)
function M.first(done)
  if not pending.bank then return nil, "no bank asked for" end
  request("first", true, done)
  return true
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
-- listed when the job runs, as a bank select may come meanwhile)
function M.delete(id, bank, done)
  strace("perf_delete id=%u", id)
  if not st.banks then return nil, NoBanks end
  bank = bank or st.bank
  if bank ~= st.bank or not valid(id) then
    return nil, ("performance %s: not in this bank"):format(tostring(id))
  end
  request("delete", { id = id, bank = bank }, done)
  return true
end

-- The performance select channel (performance.select_channel): MIDI's
-- program changes on it select performances, and its bank select chooses
-- the bank (MIDI data, from 0: bank MSB * 128 + LSB + 1, program + 1)
function M.select_channel()
  return st.select_channel
end

local clamp = util.clamp

-- Chooses a performance bank (from 1), as MIDI or the menus do: the
-- bank is listed (and its first performance loaded, after M.first())
function M.choose_bank(b)
  strace("bank_perf bank=%u", b)
  if bank_valid(b) then
    st.chosen_bank = b
    M.bank_select(b)
    S.parameter_changed()
  end
end

-- The bank last chosen
function M.chosen_bank()
  return st.chosen_bank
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
    -- (a bank just chosen is listed in a later pass: do_select looks there)
    if pending.list or pending.bank or valid(pgm + 1) then M.select(pgm + 1) end
    S.parameter_changed()
  end
end

---------------------------------------------------------------------------
-- Doing the requests. Each function runs in a coroutine; yield() ends a
-- step.

local yield = coroutine.yield

-- Selects a performance: the file is fixed here, from the
-- bank listed now (a later bank change does not move it: Save then writes
-- to this file)
local function set_performance(id)
  st.actual = id
  st.path = perf.performance_path(st.banks, st.perfs, st.bank, id)
end

-- Selects a bank: only a valid bank is listed
local function set_bank(b)
  if bank_valid(b) then
    st.bank = b
    st.perfs = perf.list_performances(st.banks, b)
    yield("list bank")
  end
end

-- Before a performance is applied. Its TGs change over several main-loop
-- passes, and a voice changed under a sounding note can crack: so the output
-- fades out first, then the notes stop and the effects' tails (of the
-- performance before) are cleared. Without a fade, the notes go on. Either
-- way the controllers come to rest: a wheel left up does not carry its
-- modulation into the new performance.
local function quiet()
  local ms = booted and M.fade_ms or 0          -- (at the boot nothing sounds yet)
  if ms > 0 then
    native.md_fade_set(0, ms)
    -- if the audio is not running, the fade does not move: not for ever
    local now = sched.now
    local limit = now() + (2 * ms + 50) * 1000
    while native.md_fade_get() > 0 and now() < limit do
      yield("fade out")
    end
    -- (not midi.panic: C++ takes that for the player's, and aborts a
    -- recording's save: record.abort_on_panic)
    for t = 1, native.md_tg_count() do
      native.md_tg_reset_controllers(t)
      S.silence(t)
    end
    native.md_fx_clear()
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
-- What scripts keep with a performance

-- What scripts saved with the current performance (its file's scripts table,
-- or as saved since)
local script_data = {}

-- A script's settings that go with the performance:
--
--   local cfg = performance.script_settings("spread", {
--     copies = { 0, 0, 63 }, width = { 80, 0, 127 },      -- { default, min, max }
--   }, apply)
--
-- cfg.copies, cfg.width: their values, for the script (its menu, an action) to
-- read and set. When a performance is applied, each is what the performance
-- has for it (scripts.spread.width), held to its range, else its default; then
-- apply(cfg), if given, is run (before the performance.applied hook), as after
-- a System Reset. A save writes those that differ from their defaults, beside
-- anything the script's own performance.save handler puts in extra.spread.
-- A default, min and max that are all whole: whole numbers only (rounded). A
-- default of true or false: a switch, { false }. As the script loads, cfg has
-- the current performance's values; apply is not run then.
-- It goes when the script is unloaded.
local settings = {}             -- { name, spec, cfg, apply, owner } each
local spec_of = setmetatable({}, { __mode = "k" })      -- [cfg] = its spec

-- A value of a setting (row: { default, min, max }) from v, or its default
local function setting_value(row, v)
  if type(v) ~= type(row[1]) or v ~= v then return row[1] end
  if type(v) ~= "number" then return v end
  v = util.clamp(v, row[2], row[3])
  if row[1] % 1 == 0 and row[2] % 1 == 0 and row[3] % 1 == 0 then v = util.round(v) end
  return v
end

local function read_settings(s)
  local saved = type(script_data[s.name]) == "table" and script_data[s.name] or {}
  for key, row in pairs(s.spec) do s.cfg[key] = setting_value(row, saved[key]) end
end

local function apply_settings()
  local list = {}
  for i, s in ipairs(settings) do list[i] = s end       -- (an apply may load a script)
  for _, s in ipairs(list) do read_settings(s) end
  for _, s in ipairs(list) do
    if s.apply and not hooks.call(s, "settings of " .. s.name, s.apply, s.cfg) then
      s.apply = nil                     -- (failed: not run again)
    end
  end
end

function M.script_settings(name, spec, apply)
  assert(type(name) == "string" and type(spec) == "table", "script_settings (name, { key = row }, apply)")
  assert(apply == nil or type(apply) == "function", "script_settings: apply must be a function")
  for key, row in pairs(spec) do
    assert(type(key) == "string" and type(row) == "table" and (type(row[1]) == "boolean"
      or (type(row[1]) == "number" and type(row[2]) == "number" and type(row[3]) == "number")),
      ("script_settings: %s: { default, min, max } or { true or false }"):format(tostring(key)))
  end
  local s = { name = name, spec = spec, cfg = {}, apply = apply, owner = hooks.owner_now(), timed = false }
  for i = #settings, 1, -1 do           -- (set again: the new ones)
    if settings[i].name == name and settings[i].owner == s.owner then table.remove(settings, i) end
  end
  settings[#settings + 1] = s
  spec_of[s.cfg] = spec
  read_settings(s)
  return s.cfg
end

function M.setting_range(cfg, key)
  local row = spec_of[cfg] and spec_of[cfg][key]
  if not row then return nil, tostring(key) .. ": not a script's setting" end
  return row[2], row[3], row[1]
end

-- What the scripts save with the performance p: what their performance.save
-- handlers give, their settings (above) that are not the default, and the
-- file's data for scripts that are not loaded here (safe mode, a card without
-- them). Data that cannot be written is dropped, and said once.
local dropped = {}
local function gather_scripts(p)
  local extra = {}
  hooks.run("performance.save", p, extra)
  for _, s in ipairs(settings) do
    for key, row in pairs(s.spec) do
      if s.cfg[key] ~= row[1] then
        local own = extra[s.name]
        local out = {}                  -- (not into the script's own table)
        for k, v in pairs(type(own) == "table" and own or {}) do out[k] = v end
        for k, r in pairs(s.spec) do
          if s.cfg[k] ~= r[1] then out[k] = s.cfg[k] end
        end
        extra[s.name] = out
        break
      end
    end
  end
  for name, data in pairs(extra) do
    local ok, err = pcall(datafile.serialize, { [name] = data })
    if ok then
      dropped[name] = nil
    else
      extra[name] = nil
      if dropped[name] ~= err then
        dropped[name] = err
        fault.warn("performance.save", ("%s: %s: its data is not saved"):format(tostring(name), tostring(err)))
      end
    end
  end
  for name, data in pairs(script_data) do
    if extra[name] == nil and not scripts.is_loaded(name) then extra[name] = data end
  end
  return extra
end

hooks.on_release("performance", function(owner)
  for i = #settings, 1, -1 do
    if settings[i].owner == owner then table.remove(settings, i) end
  end
  if doing and doing.owner == owner then doing.done = nil end   -- (nobody left to tell)
  for kind, req in pairs(pending) do
    for _, q in ipairs(kind == "write" and req or { req }) do
      if q.owner == owner then q.done = nil end
    end
  end
end)

-- The scripts the current performance needs (its load_scripts)
M.load_scripts = ""

-- The performance loaded last, as the performance.load hook had it
-- ({ p, root }), for M.scripts_again
local last_load = nil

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

-- After a System Reset (scripts.reset): the scripts the performance needs
-- loaded again, then the performance.load hook run as when it was loaded,
-- so the scripts are as they were then (as at boot)
function M.scripts_again()
  for _, problem in ipairs(scripts.need(M.load_scripts)) do
    fault.warn("performance", "load_scripts: " .. problem)
  end
  if last_load then
    local p, root = last_load[1], last_load[2]
    p.scripts, root.scripts = script_data, script_data          -- (as saved since)
    hooks.run("performance.load", p, root)
  end
  apply_settings()
end

-- What a save of TG t is to put back (synth.keep): what perf.parse kept of its file,
-- and each setting the synthesizer took as another value (a bank that is not on the
-- card, a response no script has defined). The voice's own (core.VoiceKeys) are compared
-- only if its file's could not be used, or it is the voice of a bank that is not there:
-- then all are as that file has them, while the voice in its place is not touched
--   others: those settings, { path, the file's value, the one taken } each, or nil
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
    if path == "bank" and util.same(tg.voice_data, perf.row(t, "voice_data")[3]) and not lists.voice.whole then
      lists.voice.whole = {}
      for name in pairs(cores.of(t).VoiceKeys) do lists.voice.whole[name] = tg[name] end
    end
  end
  if lists.voice.whole then
    local was = {}
    for name in pairs(cores.of(t).VoiceKeys) do was[name] = S.get(t, name) end
    lists.voice.whole.was = was
  end
  S.keep(t, lists.settings, next(lists.voice) and lists.voice or nil)
end

-- A TG's settings (perf.parse's form) into the synthesizer. One that cannot
-- be set is said; a bank not on the card is bank 1 (not the bank of the
-- performance before, so that a file always sounds the same)
local function apply_tg(t, tg)
  local playing = t <= native.md_tg_count()
  local s, others = S.tg_state(t), nil
  -- (the synth first: what the rest are is its)
  if playing then
    local ok, why = S.load_synth(t, tg.synth)
    if not ok then                      -- (no memory: the one it had, every setting of it at its default)
      fault.warn("performance", why)
      tg = setmetatable({}, { __index = tg })
      for _, row in ipairs(perf.schemas[cores.of(t)]) do
        if perf.lookup(tg, row[1]) == nil then perf.put(tg, row[1], row[3]) end
      end
    end
  end
  for _, b in ipairs(S.bindings(t)) do
    local values = {}
    for i, path in ipairs(b) do values[i] = perf.lookup(tg, path) end
    -- (one that fails is said, and does not stop the rest: half a performance)
    local _, _, why = fault.call("performance: " .. b[1], b.set, t, unpack(values, 1, #b))
    if why and playing then
      if b[1] == "bank" then
        S.bank_select(t, 1)
        why = why .. ": bank 1 is used"
      end
      fault.warn("performance", ("TG%d: %s"):format(t, why))
    end
    if playing and not cores.of(t).VoiceKeys[b[1]] then       -- (what the synthesizer has now)
      local got = { b.get(t, s) }
      for i, path in ipairs(b) do
        if got[i] ~= values[i] and not util.same(got[i], values[i]) then
          others = others or {}
          others[#others + 1] = { path, values[i], got[i] }
        end
      end
    end
  end
  if playing then keep_tg(t, tg, others) end
end

-- A TG's settings from the synthesizer, in perf.parse's form
local function gather_tg(t)
  -- (its settings, not the modulated values: again for each, as the matrix runs on between
  -- the steps of an export)
  require("modmatrix").settle(t)
  local s = S.tg_state(t)
  local tg = {}
  for _, b in ipairs(S.bindings(t)) do
    local values = { b.get(t, s) }
    for i, path in ipairs(b) do perf.put(tg, path, values[i]) end
  end
  tg.kept, tg.voice_kept = S.kept(t)
  return tg
end

-- Applies a performance (perf.parse's form), one TG per step (those past
-- this Pi's count play nothing: a save has them from the file)
local function apply(p)
  quiet()
  for t = 1, native.md_tg_count() do
    apply_tg(t, p.tg[t])
    yield("apply TG")
  end

  root_kept = p.kept
  for _, section in ipairs(M.Sections) do
    fault.call("performance: " .. section[1], section.apply, p[section[1]])
  end
  -- back in if faded at all (performance.fade_ms set to 0 while it
  -- loaded left it silent)
  if native.md_fade_get() < 1 then native.md_fade_set(1, M.fade_ms) end
  S.display_changed()
  if not booted then
    booted = true
    native.md_boot_mark("performance applied")
  end
  apply_settings()
  hooks.run("performance.applied", p)
end

-- A file's contents, M.ReadChunk bytes per step; nil and why if it cannot
-- be read whole (a read error is not its end: what came before it could
-- still run), or is over M.MaxFileSize
local function read_file(path)
  local f = io.open(path, "rb")
  if not f and datafile.recover(path, true) then f = io.open(path, "rb") end
  if not f then f = io.open(path .. datafile.Old, "rb") end     -- (a read-only card)
  if not f then return nil, "cannot be read" end
  local parts, size = {}, 0
  while true do
    local chunk, err = f:read(M.ReadChunk)
    if not chunk and err then
      f:close()
      return nil, "cannot be read: " .. tostring(err)
    end
    if not chunk then break end
    size = size + #chunk
    if size > M.MaxFileSize then
      f:close()
      return nil, ("is over %d bytes (performance.MaxFileSize)"):format(M.MaxFileSize)
    end
    parts[#parts + 1] = chunk
    yield("read chunk")
  end
  f:close()
  return table.concat(parts)
end

-- A performance file's table parsed (in steps), what was not as given
-- said (where: the file's name), its scripts loaded (first: its voices may
-- name a wave they define) and the performance.load hook run: perf.parse's
-- form, ready to apply. back: a table put back (an undo, a checkpoint), which has what
-- its file had: not said again if it was the last thing said
local last_said = nil
local function prepare(root, where, back)
  script_data = type(root.scripts) == "table" and root.scripts or {}
  need_scripts(perf.check("load_scripts", root.load_scripts) or "")
  yield("scripts")
  local p, _, warnings = perf.parse(root, native.md_tg_max(), function() yield("parse TG") end)
  if #warnings > 0 then             -- (perffile: one named alone was not valid: its default)
    local text = table.concat(warnings, ", ")
    if not back or text ~= last_said then
      fault.warn(where, ("not as given: %s (one named alone: not valid, its default used; a save keeps what the file had)")
        :format(text))
    end
    last_said = text
  end
  last_load = { p, root }
  hooks.run("performance.load", p, root)
  return p
end

-- perf.load, in steps
local function load_file(path)
  local text, why = read_file(path)
  if not text then return nil, why end
  local root, err = perf.run(text, path)
  yield("run")
  if not root then return nil, err end
  local p = prepare(root, path:match("[^/]*$"))
  yield("settings")
  return p
end

-- If no active TG has a MIDI channel, TG 1 goes to omni
local function ensure_playable()
  for t = 1, native.md_tg_count() do
    if S.channel(t) ~= Disabled then return end
  end
  S.set(1, "channel", Omni)
end

-- Loads the current performance's file (whatever bank is listed now) and
-- applies it to the TGs. One that cannot be read or parsed is not applied
-- (the settings stay as they were) and is logged: nil, why and true (said) then.
local function reload()
  local file = tostring(st.path):match("[^/]*$")
  local ok, p, err = fault.call("performance: " .. file, load_file, st.path)
  if p then
    apply(p)
  elseif ok then
    fault.warn(file, err)
  else                                  -- (said; nothing is applied yet)
    p, err = nil, "failed"
  end
  ensure_playable()
  if not p then return nil, err, true end
  return true
end

local function load_current()
  st.loaded_bank = st.bank
  return reload()
end

-- Writes text to path, M.WriteChunk bytes per step
-- Written to path .. datafile.Tmp over several passes, then put in place of
-- the old file in one pass: a reset (or a Lua failure) part way through
-- leaves the old file whole, not cut short
local function write_file(path, text)
  local tmp = path .. datafile.Tmp
  local f, why = io.open(tmp, "wb")
  if not f then return nil, why end
  yield("open")
  local ok = true
  for i = 1, #text, M.WriteChunk do
    ok, why = f:write(text:sub(i, i + M.WriteChunk - 1))
    if not ok then break end
    yield("write chunk")
  end
  local closed, close_why = f:close()
  if ok and not closed then ok, why = nil, close_why end
  if ok then
    ok, why = datafile.replace(tmp, path)       -- (removes tmp if it fails)
  end
  if not ok then os.remove(tmp) end
  yield("close")
  if not ok then return nil, why or "cannot be written" end
  return true
end


-- The synthesizer's settings as a performance (perf.parse's form), the
-- scripts' additions (gather_scripts), and how many TGs it has: this Pi's,
-- or more if the performance loaded has them, kept as its file had them (one
-- made for 16 TGs, saved on a Pi that plays 8, keeps its 16). step, if given,
-- is called after each TG (to yield).
local function gather(step)
  require("modmatrix").settle() -- (the settings, not the modulated values)
  local p, count = { tg = {} }, native.md_tg_count()
  for t = 1, count do
    p.tg[t] = gather_tg(t)
    if step then step() end
  end
  local file = last_load and type(last_load[2].tg) == "table" and last_load[2].tg or {}
  for t = native.md_tg_max(), native.md_tg_count() + 1, -1 do
    local tg = file[t]
    if t > count and type(tg) == "table" and next(tg) ~= nil then count = t end
    if t <= count then p.tg[t] = last_load[1].tg[t] end
  end
  for _, section in ipairs(M.Sections) do p[section[1]] = section.gather() end
  p.kept = root_kept
  return p, gather_scripts(p), count
end

-- The synthesizer's settings now as a performance file's text (each
-- voice_data as hex): what saving would write, to keep beside a recording
-- (record.lua) or load again as a performance
function M.text()
  local p, extra, count = gather()
  return perf.serialize(p, count, extra, nil, true)
end

-- The synthesizer's settings now, as a performance file's table (what
-- saving would write, as data, but each voice_data as hex: a voice
-- table for each TG would hold up the main loop): to keep, change,
-- serialize or apply
function M.capture()
  return assert(perf.run(M.text()))
end

-- Writes text to path a sector per main-loop pass, as saving a
-- performance does (a card write can take a long time: one at once could
-- hold up MIDI, or the watchdog). text: a string, or a function giving it,
-- run when the write's turn comes, in steps (it may yield: M.export).
function M.write_file(path, text, done)
  local w = pending.write
  w[#w + 1] = { arg = { path, text }, done = done, owner = hooks.owner_now(), where = path:match("[^/]*$") }
  return true
end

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
    require("modmatrix").settle()
    return perfjson.text("tg", perfjson.tg(gather_tg(tg)))
  end
  local p, extra, count = gather(step)
  return json_text(p, extra, count, M.name(st.actual), step)
end

-- Writes M.export_text(tg) to path (as M.write_file: gathered, too, in the
-- next passes)
function M.export(path, tg, done)
  return M.write_file(path, function()
    local from = tonumber(native.md_clock_us())
    return M.export_text(tg, function()
      if tonumber(native.md_clock_us()) - from < 2000 then return end
      yield("export")
      from = tonumber(native.md_clock_us())
    end)
  end, done)
end

-- The characters FAT forbids in a file name (besides control characters),
-- and the most a name typed in the menus has
M.Forbidden = '\\/:*?"<>|'
M.NameSize = 14

-- A name as part of a file name: no characters FAT forbids
local function safe_name(name)
  return (tostring(name):gsub("[%c" .. M.Forbidden:gsub("%p", "%%%0") .. "]", "_"))
end

-- The folder the Save menu's Export writes to
M.ExportDir = "SD:/export"

-- Exports the performance to M.ExportDir, as its name .json (the menu's
-- Export). Returns the file's path.
function M.export_current(done)
  lfs.mkdirs(M.ExportDir)
  -- (the bank and the number too: every bank's "Pad" was the same file)
  local path = ("%s/%03d_%06d_%s.json"):format(M.ExportDir, st.loaded_bank, st.actual,
    safe_name(M.name(st.actual)))
  M.export(path, nil, done)
  return path
end

-- Puts a TG file (the editor's JSON: perfjson.lua) into TG t, as loading
-- a performance would (M.apply_table, with the rest as it is). Returns
-- true, or nil and why it was not.
function M.load_tg(t, path, done)
  if not (t >= 1 and t <= native.md_tg_count()) then return nil, "no TG " .. tostring(t) end
  local text, err = datafile.read(path)
  if not text then return nil, err end
  local tg
  tg, err = require("perfjson").read(text, "tg")
  if not tg then return nil, err end
  -- (captured when its turn comes: not half of a performance being loaded)
  request("apply", { function()
    local root = M.capture()
    root.tg[t] = tg
    return root
  end }, done)
  return true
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
  require("modmatrix").settle()
  local states = {}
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
function M.apply_table(root, where, done)
  if type(root) ~= "table" then return nil, "not a performance table" end
  request("apply", { root, where }, done)
  return true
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
  peek.p = perf.parse(root, native.md_tg_max(), function() yield("parse TG") end)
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

local function do_take(arg)
  local peek, list = arg[1], arg[2]
  local tgs, more = {}, M.load_scripts
  for i, x in ipairs(list) do tgs[i] = x.to end
  for name in peek.scripts:gmatch("%S+") do     -- (its voices may name a wave they define)
    if not (" " .. more .. " "):find(" " .. name .. " ", 1, true) then more = more .. " " .. name end
  end
  if more ~= M.load_scripts then need_scripts((more:gsub("^ ", ""))) end
  yield("scripts")
  local was = M.tg_states(tgs)
  for _, x in ipairs(list) do
    local tg = util.copy(peek.p.tg[x.tg])
    if was[x.to].channel ~= Disabled then
      tg.channel, tg.device = was[x.to].channel, was[x.to].device
    end
    put_tg(x.to, tg)
  end
  S.display_changed()
  return true, nil, was
end

local function do_put_tgs(states)
  for t, tg in pairs(states) do put_tg(t, tg) end
  S.display_changed()
  return true
end

-- The synthesizer's settings into the file path
local function save_to(path)
  local p, extra, count = gather(function() yield("gather TG") end)
  local function step() yield("serialize TG") end
  local text
  if path:lower():match("%.json$") then -- (a file of the editor's: kept so)
    text = json_text(p, extra, count, M.name(st.actual), step)
  else
    text = perf.serialize(p, count, extra, step)
  end
  yield("serialize")
  local ok, why = write_file(path, text)
  if ok then script_data = util.copy(extra) end
  return ok, why
end

local function do_save(default)
  local path = default and perf.DefaultFile or st.path
  if not path then return nil, "no file to save it to" end
  local ok, why = save_to(path)
  if ok and default then                -- SD:/performance.lua, selected if bank 1 is listed
    set_bank(1)
    if st.bank == 1 then
      set_performance(1)
      st.loaded_bank = 1
    end
  end
  return ok, why
end

-- A folder for bank b, listed: true, or nil and why
local function make_bank(b, name)
  local ok, why = lfs.mkdir(("%s/%03d_%s"):format(perf.Dir, b, name))
  if not ok then return nil, why end
  st.banks = perf.list_banks() or st.banks
  yield("list banks")
  return true
end

-- With the bank listed full, lists the next one with room, or a new one
-- (nothing is loaded: what is to be saved plays on): true and what it says,
-- or nil and why
local function bank_with_room()
  local from, listed, found, empty = st.bank, st.perfs, nil, nil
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
    st.bank, st.perfs = from, listed
    if not empty then return nil, "every bank is full" end
    local ok, why = make_bank(empty, "User")
    if not ok then return nil, why end
    set_bank(empty)
  end
  st.chosen_bank = st.bank
  return true, ("to bank %d %s"):format(st.bank, M.bank_name(st.bank))
end

-- A new file for the performance: the current one once it is written. True,
-- and the bank if it is another than the one listed (that is full); or nil
-- and why
local function do_save_new(name)
  if not st.banks then return nil, NoBanks end
  if not st.banks.names[st.bank] then   -- (no folder for bank 1: files beside the folders are not listed)
    st.banks = perf.list_banks() or st.banks    -- (there now, or missed in a card error?)
    yield("list banks")
    if st.banks.unread then return nil, st.banks.unread end
    if not st.banks.names[st.bank] then
      local ok, why = make_bank(st.bank, "Bank")
      if not ok then return nil, why end
    end
  end
  -- Listed again: a file that came over FTP since is not written over
  local proposed = M.new_name()
  st.perfs = perf.list_performances(st.banks, st.bank)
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
  name = safe_name(name)
  if name == "" or name == proposed then name = "Perf" .. index end
  local file = index .. "_" .. name .. perf.Extension
  local path = perf.bank_dir(st.banks, st.bank) .. "/" .. file
  if lfs.attributes(path) then return nil, path .. ": there already" end
  local ok, why = save_to(path)
  if not ok then return nil, why end
  st.perfs.names[id], st.perfs.files[id] = name, file   -- as listing the bank would give it
  st.perfs.last = math.max(st.perfs.last, id)
  st.actual, st.path, st.loaded_bank = id, path, st.bank
  return true, other
end

-- The number of the bank's first performance, or nil
local function first_valid()
  for i = 1, perf.PerBank do
    if valid(i) then return i end
  end
end

-- Deletes a performance's file; if it was the current one, the bank's first
-- performance is loaded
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
  local path = perf.performance_path(st.banks, st.perfs, st.bank, id)
  if not lfs.attributes(path) then return nil, path .. ": not there" end
  local removed, why = os.remove(path)
  if not removed then return nil, why end
  os.remove(path .. datafile.Old)               -- (never put back: datafile.recover)
  yield("remove file")

  local current = path == st.path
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
    local first = first_valid()
    if first then
      set_performance(first)
      load_current()
    else                        -- (none left: what plays plays on, with no file)
      st.path = nil
    end
  end
  return true
end

local function do_bank(id)
  if not bank_valid(id) then
    local dropped = pending.first
    pending.first = nil
    if dropped then finish(dropped, nil, ("no bank %d"):format(id)) end
    log.warn("no bank %d", id)
    return nil, ("no bank %d"):format(id), true
  end
  set_bank(id)
  if not pending.first then
    S.parameter_changed()               -- (listed, not loaded: the menus show it)
  end
  return true
end

-- A file that does not load leaves the one loaded before as the current
-- one (Save writes there, not over the file that failed)
local function do_select(id)    -- (a select asked meanwhile is done after)
  if type(id) ~= "number" or not valid(id) then
    return nil, ("no performance %s in this bank"):format(tostring(id))
  end
  local actual, path, loaded_bank = st.actual, st.path, st.loaded_bank
  set_performance(id)
  local ok, why, said = load_current()
  if not ok then
    st.actual, st.path, st.loaded_bank = actual, path, loaded_bank
  end
  return ok, why, said
end

-- The first performance of the bank listed, unless one was asked for meanwhile
local function do_first()
  if pending.select then return nil, "another was asked for", true end
  local id = first_valid() or 1
  strace("perf_set id=%u", id)
  return do_select(id)
end

local function do_write(w)
  local path, text = w[1], w[2]
  if type(text) == "function" then text = text() end
  local ok, why = write_file(path, text)
  if not ok then return nil, "cannot be written: " .. tostring(why) end
  return true
end

local function do_apply(arg)
  local root, where = arg[1], arg[2]
  if type(root) == "function" then root = root() end    -- (M.load_tg)
  apply(prepare(root, "performance", true))
  ensure_playable()
  if where then
    if where.bank ~= st.bank then set_bank(where.bank) end
    st.actual, st.path, st.loaded_bank = where.id, where.path, where.bank
    S.display_changed()
  end
  return true
end

-- The banks on the card, and the performances of the one listed
local function do_list()
  st.banks = perf.list_banks()
  yield("list banks")
  if bank_valid(st.bank) then
    st.perfs = perf.list_performances(st.banks, st.bank)
    S.parameter_changed()               -- (the menus show their names)
  end
  return true
end

-- The kinds of request, in the order they are done: { kind, fn(argument) }
-- (a bank select before a performance select: the performance is then
-- the new bank's)
M.Requests = {
  { "list", do_list },
  { "write", do_write },
  { "apply", do_apply },
  { "peek", do_peek },
  { "take", do_take },
  { "put_tgs", do_put_tgs },
  { "reload", reload },
  { "save", do_save },          -- (true: as the default performance)
  { "save_new", do_save_new },
  { "bank", do_bank },
  { "first", do_first },
  { "select", do_select },
  { "delete", do_delete },
}

-- The next request and its function: the start-up performance, then by
-- M.Requests
local function next_job()
  if startup then
    startup = false
    return { kind = "select" }, load_current
  end
  for _, r in ipairs(M.Requests) do
    local kind, fn = r[1], r[2]
    local req = pending[kind]
    if kind == "write" then
      req = table.remove(req, 1)
    else
      pending[kind] = nil
    end
    if req then return req, function() return fn(req.arg) end end
  end
end

-- The longest time of each kind of step, in microseconds ("perf stats")
M.step_us = {}

-- From main.tick(): one step of the current request, or the start of the
-- next one
function M.tick()
  if not job then
    local req, fn = next_job()
    if not req then return end
    job, doing = coroutine.create(fn), req
  end
  local req = doing
  local t0 = native.md_clock_us()
  local ok, step, why, said = coroutine.resume(job)
  if not ok then
    job, doing = nil, nil
    native.md_fade_set(1, M.fade_ms)             -- (a load that failed part way: heard again)
    ensure_playable()                   -- (the start-up's: every TG was still off)
    finish(req, nil, tostring(step))
    error(step, 0)
  end
  -- the job's result: true (or what was asked for), a word on it and what more it gives; or nil,
  -- why, and whether it was said already
  local ended = type(step) ~= "string"
  local us = tonumber(native.md_clock_us() - t0)
  local name = ended and "last" or step
  if us > (M.step_us[name] or 0) then M.step_us[name] = us end
  if ended then
    job, doing = nil, nil
    if not step and not said then fault.warn(req.where or "performance", tostring(why)) end
    finish(req, step, why, step and said)
  end
end

---------------------------------------------------------------------------

-- From main.lua's start-up: applies the start-up performance (or sets TG 1
-- to omni if it has no MIDI channel) at once: nothing plays yet that its
-- steps would hold up
function M.apply_startup()
  startup = true
  repeat M.tick() until not (startup or job)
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
end

-- The settings this module reads (again when they change: config.set)
function M.configure(cfg)
  M.fade_ms = cfg.performance.fade_ms
  st.select_channel = cfg.performance.select_channel
end
config.on_change({ "performance.select_channel", "performance.fade_ms" }, M.configure)

return M
