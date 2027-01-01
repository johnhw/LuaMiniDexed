-- scriptdata.lua: what scripts keep with a performance (its file's scripts table, by the
-- script's name): their settings (performance.script_settings), and what their
-- performance.save handlers give.
--
--   scriptdata.settings(name, rows, apply, changed), .range(cfg, key), .put(cfg, key, v)
--                                performance.script_settings, setting_range, set_setting (below)
--   scriptdata.rows(cfg), .row(cfg, key)   the rows, for a menu made of them
--   scriptdata.value(cfg, key)   the setting, where cfg[key] is as a modulation route may have it now
--   scriptdata.move(cfg, key, v) a route's: the script has v in cfg, and runs changed; what is set, saved and shown stays.
--                                nil: as it is set again
--   scriptdata.numbers()         { { name, rows }, ... }: what a route may move, of each script
--   scriptdata.find(name)        the settings that the script registered under name (the last made), or
--                                nil and why: what the target "script.NAME.KEY" moves (targets.lua)
--   scriptdata.ccs()             { [CC] = "script.NAME.KEY" }: the rows' cc (below). scriptdata.on_ccs() is called when they
--                                change (midi.lua's)
--   scriptdata.set(data)         a performance's data, as its file has it (nil: none)
--   scriptdata.get()             the same: what the scripts were given, or as saved since
--   scriptdata.gather(p)         what a save of the performance p writes: a new table. What a
--                                script does not speak for stays as the file had it: it is not
--                                loaded (safe mode, a card without it), was loaded since and
--                                has not looked, or its handler failed
--   scriptdata.apply()           the settings read again from the data, and applied

local datafile = require "datafile"
local fault = require "fault"
local hooks = require "hooks"
local kinds = require "kinds"
local lfs = require "lfs"
local ownfile = require "ownfile"
local sched = require "sched"
local util = require "util"

local M = {}

M.Folder = "SD:/scripts"        -- the box's: NAME.lua
M.SaveMs = 2000

local data = {}

function M.set(t) data = type(t) == "table" and t or {} end
function M.get() return data end

-- A script's settings that go with the performance, a row each, like the settings file's (kinds.lua):
--
--   local cfg = performance.script_settings("spread", {
--     { "copies", "number", 0, min = 0, max = 63 },
--     { "mode", "choice", "Off", choices = { "Off", "Up", "Down" } },
--     { "hold", "bool", false },
--     { "pattern", "data" },                  -- any table (nil: none)
--   }, apply, changed)
--
-- A row: { name, kind, default, min = , max = , choices = }, and for the menu its label (else
-- the name), its step, and how a number is written: unit = "ms" ("%", "dB", "s", "Hz", "bar", ...; "ct" and "st" are cents
-- and semitones), least = "Off" and most = "All" (words for its min and max), scale = "note" (a key's name), or format(value)
-- for anything else. cc = 20: that CC moves it while the script is loaded, on any channel that a TG
-- listens to, unless midi.cc in minidexed.lua or a learnt CC has another use for it; of two scripts, the one loaded
-- last has it. cfg.copies, cfg.mode: their values, for the script to
-- read and set. When a performance is applied, each is what the performance
-- has for it (scripts.spread.mode), held to its range, else its default; then
-- apply(cfg), if given, is run (before the performance.applied hook), as after
-- a System Reset. A save writes those that differ from their defaults, beside
-- anything the script's own performance.save handler puts in extra.spread.
-- As the script loads, cfg has the current performance's values; apply is not run then.
-- changed(cfg, name), if given, runs after one is set by a menu (menu.setting_item),
-- performance.set_setting(cfg, name, value) or the setting's target ("script.NAME.KEY": a CC, MIDI
-- learn, OSC, set:PATH). It runs as the script's own (one that fails is not run again).
-- It goes when the script is unloaded. A modulation route may move a number ("script.NAME.KEY"): cfg then has it as it
-- is moved, and changed runs each time it is another (at most every 5 ms).
--
-- box = true beside the rows ({ box = true, { "click", "bool", false }, ... }): the settings are the box's and no
-- performance's, as a metronome's are: kept in SD:/scripts/NAME.lua, which is written M.SaveMs after the last change.
--
-- { copies = { 0, 0, 63 }, hold = { false } } is read too, as scripts up to lua-1.6 have it: a default,
-- min and max (whole: whole numbers only), or a switch; and in a performance a switch may be 0 or 1, as
-- such scripts saved them. A choice is one of its choices (a name in any case), never its place: with
-- choices { 1, 2, 4, 8 }, 3 is not one, and is not the third.
local settings = {}             -- { name, rows, cfg, apply, changed, owner } each
-- [cfg] = its entry in settings. (Weak in its values too: an entry has its cfg, which so would never go)
local of = setmetatable({}, { __mode = "kv" })

function M.on_ccs() end
function M.ccs()
  local map = {}
  for _, s in ipairs(settings) do
    for _, row in ipairs(s.rows) do
      if row.cc then map[row.cc] = ("script.%s.%s"):format(s.name, row[1]) end
    end
  end
  return map
end
local function has_ccs(s)
  for _, row in ipairs(s.rows) do if row.cc then return true end end
  return false
end

-- The rows of a spec: as they are, or made from { name = { default, min, max } }
local function rows_of(spec)
  if #spec > 0 or next(spec) == nil then return spec end
  local rows = {}
  for key, r in pairs(spec) do
    assert(type(key) == "string" and type(r) == "table", "script_settings (name, { row, ... }, apply)")
    local bool = type(r[1]) == "boolean"
    assert(bool or type(r[1]) == "number" and type(r[2]) == "number" and type(r[3]) == "number",
      ("script_settings: %s: { default, min, max } or { true or false }"):format(key))
    rows[#rows + 1] = bool and { key, "bool", r[1] }
      or { key, r[1] % 1 == 0 and r[2] % 1 == 0 and r[3] % 1 == 0 and "number" or "real", r[1], min = r[2], max = r[3] }
  end
  table.sort(rows, function(a, b) return a[1] < b[1] end)
  return rows
end

-- v as a value of a row, or nil
local function valid(row, v)
  local kind = row[2]
  if kind == "data" then return type(v) == "table" and util.copy(v) or nil end
  if kind == "choice" then              -- (its name, in any case)
    for _, c in ipairs(row.choices) do
      if v == c or type(v) == "string" and tostring(c):lower() == v:lower() then return c end
    end
    return nil
  end
  if type(v) == "number" and v == v and math.abs(v) < math.huge then
    if kind == "number" then v = util.round(v) elseif kind == "bool" then return v ~= 0 end
  end
  if v == nil then return nil end
  return (kinds.check[kind](v, row))
end

-- What is set of one: under what a route has made of it, unless the script wrote over that
function M.value(cfg, key)
  local s = of[cfg]
  local m = s and s.moved and s.moved[key]
  if m and cfg[key] == m.to then return m.set end
  return cfg[key]
end

local function read_settings(s)
  s.moved = nil
  local saved = type(data[s.name]) == "table" and data[s.name] or {}
  if s.box then
    local t, why = ownfile.load(s.box)
    if why then fault.warn(s.name, s.box .. ": " .. tostring(why)) end
    saved = t or {}
  end
  s.unread = {}                         -- (of a later version of the script, say: a save has it again, while its default stands)
  for _, row in ipairs(s.rows) do
    local v = valid(row, saved[row[1]])
    if v == nil then
      s.unread[row[1]] = saved[row[1]]
      v = valid(row, row[3])            -- (a choice's name as it is in the list, whatever its case here)
    end
    s.cfg[row[1]] = v
  end
end

function M.apply()
  local list = {}
  for _, s in ipairs(settings) do       -- (an apply may load a script)
    if not s.box then list[#list + 1] = s end
  end
  for _, s in ipairs(list) do read_settings(s) end
  for _, s in ipairs(list) do
    if s.apply and not hooks.call(s, "settings of " .. s.name, s.apply, s.cfg) then
      s.apply = nil                     -- (failed: not run again)
    end
  end
end

-- What a save has of one's settings, over the table out: those that are not their defaults
local function written(s, out)
  for _, row in ipairs(s.rows) do
    local v = M.value(s.cfg, row[1])
    out[row[1]] = nil
    if util.same(v, row[3]) then v = s.unread[row[1]] end
    if v ~= nil then out[row[1]] = util.copy(v) end
  end
  return out
end

local function save_box(s)
  if s.saving then s.saving:cancel() end
  s.saving = nil
  lfs.mkdir(M.Folder)
  ownfile.save(s.box, ("-- The settings of the script %s, for every performance\nreturn %s\n")
    :format(s.name, datafile.serialize(written(s, {}), "")))
end
-- (the box's own task, not the script's: that may be gone by then)
local function save_soon(s)
  if s.saving then s.saving:cancel() end
  s.saving = select(2, hooks.as(false, sched.after, M.SaveMs, save_box, s))
end
-- What waits to be saved is so now (a reboot: card.lua)
function M.finish()
  for _, s in ipairs(settings) do if s.saving then save_box(s) end end
end

function M.settings(name, spec, apply, changed)
  assert(type(name) == "string" and type(spec) == "table", "script_settings (name, { row, ... }, apply, changed)")
  assert(apply == nil or type(apply) == "function", "script_settings: apply must be a function")
  assert(changed == nil or type(changed) == "function", "script_settings: changed must be a function")
  local rows = rows_of(spec)
  for i, row in ipairs(rows) do
    local kind = type(row) == "table" and type(row[1]) == "string" and row[2]
    assert(kind == "data" or kinds.check[kind], ("script_settings: row %d: { name, kind, default, ... }"):format(i))
    assert(kind ~= "choice" or type(row.choices) == "table", "script_settings: " .. row[1] .. ": no choices")
    assert(kind == "data" or valid(row, row[3]) ~= nil, "script_settings: " .. row[1] .. ": its default is not valid")
    assert(row.cc == nil or kind ~= "data" and kind ~= "string" and type(row.cc) == "number" and row.cc % 1 == 0
      and row.cc >= 0 and row.cc <= 119, "script_settings: " .. row[1] .. ": cc: 0 to 119, and not for a string or data")
  end
  local s = { name = name, rows = rows, cfg = {}, apply = apply, changed = changed, owner = hooks.owner_now(), timed = false,
    box = spec.box and ("%s/%s.lua"):format(M.Folder, name) or nil }
  local ccs = has_ccs(s)
  for i = #settings, 1, -1 do           -- (set again: the new ones)
    if settings[i].name == name and settings[i].owner == s.owner then
      ccs = has_ccs(table.remove(settings, i)) or ccs
    end
  end
  settings[#settings + 1] = s
  of[s.cfg] = s
  read_settings(s)
  if ccs then M.on_ccs() end
  return s.cfg
end

-- The name of cfg's setting key as a target (targets.lua): "script.NAME.KEY"
function M.path(cfg, key)
  return of[cfg] and ("script.%s.%s"):format(of[cfg].name, key)
end

-- The rows of cfg (of M.settings), or nil and why

function M.rows(cfg)
  if not of[cfg] then return nil, "not a script's settings" end
  return of[cfg].rows
end

function M.row(cfg, key)
  for _, row in ipairs(M.rows(cfg) or {}) do
    if row[1] == key then return row end
  end
  return nil, tostring(key) .. ": not a script's setting"
end

function M.range(cfg, key)
  local row, why = M.row(cfg, key)
  if not row then return nil, why end
  return row.min, row.max, row[3]
end

local function tell(s, key)
  if s.changed and not hooks.call(s, "settings of " .. s.name, s.changed, s.cfg, key) then
    s.changed = nil                     -- (failed: not run again)
  end
end

-- cfg's setting key put to v: true, or nil and why
function M.put(cfg, key, v)
  local row, why = M.row(cfg, key)
  if not row then return nil, why end
  local value = valid(row, v)
  if value == nil then return nil, ("%s: %s is not %s"):format(key, tostring(v), kinds.expect(row) or "a table") end
  local s = of[cfg]
  if s.moved then s.moved[key] = nil end
  cfg[key] = value
  if s.box then save_soon(s) end
  tell(s, key)
  return true
end

function M.move(cfg, key, v)
  local s, row = of[cfg], M.row(cfg, key)
  if not row then return end
  local set = M.value(cfg, key)
  local to = v ~= nil and valid(row, v) or set
  s.moved = s.moved or {}
  s.moved[key] = v ~= nil and { set = set, to = to } or nil
  if cfg[key] == to then return end
  cfg[key] = to
  tell(s, key)
end

function M.numbers()
  local list, seen = {}, {}
  for i = #settings, 1, -1 do           -- (of two of one name the last: find)
    local s, rows = settings[i], {}
    for _, row in ipairs(s.rows) do
      if (row[2] == "number" or row[2] == "real") and row.min and row.max then rows[#rows + 1] = row end
    end
    if not seen[s.name] and #rows > 0 then list[#list + 1] = { name = s.name, rows = rows } end
    seen[s.name] = true
  end
  table.sort(list, function(a, b) return a.name < b.name end)
  return list
end

function M.find(name)
  for i = #settings, 1, -1 do
    if settings[i].name == name then return settings[i].cfg end
  end
  return nil, tostring(name) .. ": no script's settings of that name (is the script loaded?)"
end

hooks.on_release("scriptdata", function(owner)
  local ccs = false
  for i = #settings, 1, -1 do
    if settings[i].owner == owner then
      if settings[i].saving then save_box(settings[i]) end
      ccs = has_ccs(table.remove(settings, i)) or ccs
    end
  end
  if ccs then M.on_ccs() end
end)

-- The scripts that have a performance.save handler: { [name] = true }
local function savers()
  local set = {}
  for _, e in ipairs(hooks.lists["performance.save"] or {}) do set[e.owner or false] = true end
  return set
end

local said = {}                 -- [name] = why its data could not be written, as said last

function M.gather(p)
  local extra, problems = {}, {}
  local function writable(name, t)
    local ok, err = pcall(datafile.serialize, { [name] = t })
    if not ok then problems[name] = tostring(err) end
    return ok
  end
  local before = savers()
  hooks.run("performance.save", p, extra)
  local speaks = savers()
  for name in pairs(before) do          -- (failed as it ran: what it gave may be half of it)
    if not speaks[name] then extra[name] = nil end
  end
  for name, t in pairs(extra) do
    if not writable(name, t) then extra[name], speaks[name] = nil, nil end
  end
  for name, t in pairs(data) do
    if extra[name] == nil and not speaks[name] and writable(name, t) then extra[name] = t end
  end
  for _, s in ipairs(settings) do       -- (over what else there is, not into the script's own table)
    if not s.box then
      local own, out = extra[s.name], {}
      for k, v in pairs(type(own) == "table" and own or {}) do out[k] = v end
      written(s, out)
      if next(out) ~= nil then extra[s.name] = out
      elseif type(own) == "table" and next(own) ~= nil then extra[s.name] = nil end
    end
  end
  for name, why in pairs(problems) do   -- (once each)
    if said[name] ~= why then
      fault.warn("performance.save", ("%s: %s: its data is not saved"):format(tostring(name), why))
    end
  end
  said = problems
  return extra
end

return M
