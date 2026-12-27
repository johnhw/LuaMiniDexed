-- scriptdata.lua: what scripts keep with a performance (its file's scripts table, by the
-- script's name): their settings (performance.script_settings), and what their
-- performance.save handlers give.
--
--   scriptdata.settings(name, spec, apply), .range(cfg, key)   performance.script_settings and
--                                setting_range (below)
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
local util = require "util"

local M = {}

local data = {}

function M.set(t) data = type(t) == "table" and t or {} end
function M.get() return data end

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
  local saved = type(data[s.name]) == "table" and data[s.name] or {}
  for key, row in pairs(s.spec) do s.cfg[key] = setting_value(row, saved[key]) end
end

function M.apply()
  local list = {}
  for i, s in ipairs(settings) do list[i] = s end       -- (an apply may load a script)
  for _, s in ipairs(list) do read_settings(s) end
  for _, s in ipairs(list) do
    if s.apply and not hooks.call(s, "settings of " .. s.name, s.apply, s.cfg) then
      s.apply = nil                     -- (failed: not run again)
    end
  end
end

function M.settings(name, spec, apply)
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

function M.range(cfg, key)
  local row = spec_of[cfg] and spec_of[cfg][key]
  if not row then return nil, tostring(key) .. ": not a script's setting" end
  return row[2], row[3], row[1]
end

hooks.on_release("scriptdata", function(owner)
  for i = #settings, 1, -1 do
    if settings[i].owner == owner then table.remove(settings, i) end
  end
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
    local own, out = extra[s.name], {}
    for k, v in pairs(type(own) == "table" and own or {}) do out[k] = v end
    for k, row in pairs(s.spec) do
      out[k] = nil
      if s.cfg[k] ~= row[1] then out[k] = s.cfg[k] end
    end
    if next(out) ~= nil then extra[s.name] = out
    elseif type(own) == "table" and next(own) ~= nil then extra[s.name] = nil end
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
