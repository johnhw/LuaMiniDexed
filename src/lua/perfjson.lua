-- perfjson.lua: performances and TGs as JSON files, the patch editor's
-- exchange format (docs/editor_format.md). The Pi's own format stays the
-- Lua performance file: JSON is read and written, not kept.
--
-- A file is the performance file's table, as JSON, with three fields
-- first:
--
--   { "format": "minidexed", "kind": "performance", "version": 1,
--     "name": "Layered Pad", "tg": [ { "channel": 1, "voice_data": { ... } } ],
--     "effects": { ... } }
--
-- kind "tg" is one TG: its settings and voice_data at the top. A file's
-- voice_data is always a voice table (patch.lua's, the operators'
-- extension and on flags in it), so a file carries its voices.
--
--   perfjson.read(text, kind)        the file's table (a performance
--                                    file's, or a TG's), or nil and why
--   perfjson.text(kind, t [, step])  a file's text, of a table; step, if given: called often
--   perfjson.tg(tg)                  a TG (perffile.parse's form) as a
--                                    file has it: its settings that are
--                                    not the default, the voice a table
--   perfjson.performance(p, extra, tg_count, name [, step])  the same for a
--                                    performance (perffile.table);
--                                    step, if given: called after each TG
--
-- perffile.lua reads a performance's .json file through read, and
-- performance.lua exports and loads TGs with these.

local json = require "json"
local perf = require "perffile"

local M = {}

M.Format, M.Version = "minidexed", 1
M.Kinds = { performance = "a performance", tg = "a TG" }

-- A file's table as the Lua file would have it: JSON's keys are strings,
-- so a whole number ("3", "-1") is one again, at any depth (ops by
-- operator, a response's points beside its interp, LFOs by number)
local function numbered(t)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do
    local n = type(k) == "string" and (k == "0" or k:match("^%-?[1-9]%d*$")) and tonumber(k)
    out[n or k] = numbered(v)
  end
  return out
end

function M.read(text, kind)
  local t, err = json.decode(text)
  if t == nil then return nil, "not JSON: " .. tostring(err) end
  if type(t) ~= "table" or t.format ~= M.Format then return nil, "not a MiniDexed file" end
  if t.kind ~= kind then
    return nil, ("%s file, not %s"):format(M.Kinds[t.kind] or ("a " .. tostring(t.kind)), M.Kinds[kind])
  end
  if type(t.version) ~= "number" or t.version > M.Version then
    return nil, ("version %s, which this MiniDexed does not read"):format(tostring(t.version))
  end
  t.format, t.kind, t.version = nil, nil, nil
  return numbered(t)
end

function M.text(kind, t, step)
  local body = json.encode(t, "\t", step)
  local head = ('{\n\t"format": "%s",\n\t"kind": "%s",\n\t"version": %d'):format(M.Format, kind, M.Version)
  if body:sub(1, 1) ~= "{" or body == "{}" then return head .. "\n}\n" end      -- (empty)
  return head .. ",\n" .. body:sub(3) .. "\n"
end

function M.tg(tg) return json.object(perf.tg_table(tg, "json")) end

function M.performance(p, extra, tg_count, name, step)
  local out = perf.table(p, tg_count, extra, "json", step)
  for _, tg in ipairs(out.tg) do json.object(tg) end
  out.name = name
  return out
end

return M
