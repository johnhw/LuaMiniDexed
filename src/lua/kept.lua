-- kept.lua: what a file has that is not understood here (a newer version's setting,
-- a value past its range, a script's wave that is not loaded), so that a save
-- does not lose it.
--
-- A list of entries, { path, raw = , used = }: the file had raw at path (a list
-- of keys: { "filter", "mode" }), and used plays in its place (nil: nothing, for
-- a name that is not known). As it is saved, raw goes back where used still is:
-- a value that was changed since is the user's, and raw is gone.
--
--   kept.add(list, path, raw)   adds an entry to list (nil: a new one), and
--                               returns the list. What could not be written to a
--                               file (a function) is not kept
--   kept.settle(list, t)        notes what t has at each path: what plays
--   kept.merge(list, t)         puts each raw into t, where t has what it had as it
--                               was settled. An entry with fields = { [name] = raw }
--                               has several names of one table (a wave and its
--                               parameters): all of them, if t has none of them

local datafile = require "datafile"
local util = require "util"

local M = {}

local function at(t, path)
  for _, k in ipairs(path) do
    if type(t) ~= "table" then return nil end
    t = t[k]
  end
  return t
end

function M.add(list, path, raw, fields)
  list = list or {}
  if pcall(datafile.serialize, raw or fields) then
    list[#list + 1] = { path = path, raw = raw, fields = fields }
  end
  return list
end

function M.settle(list, t)
  for _, e in ipairs(list or {}) do
    if not e.fields then e.used = util.copy(at(t, e.path)) end
  end
end

-- The table t has at the first n keys of path, made if there is none; nil if
-- something else is there
local function table_at(t, path, n)
  for i = 1, n do
    local k = path[i]
    if t[k] == nil then t[k] = {} end
    t = t[k]
    if type(t) ~= "table" then return nil end
  end
  return t
end

function M.merge(list, t)
  for _, e in ipairs(list or {}) do
    if e.fields then
      local to = table_at(t, e.path, #e.path)
      for name in pairs(to and e.fields or {}) do
        if to[name] ~= nil then to = nil break end
      end
      if to then for name, raw in pairs(e.fields) do to[name] = raw end end
    elseif util.same(at(t, e.path), e.used) then
      local to = table_at(t, e.path, #e.path - 1)
      if to then to[e.path[#e.path]] = e.raw end
    end
  end
end

return M
