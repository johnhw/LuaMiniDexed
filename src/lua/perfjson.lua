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
--   perfjson.text(kind, t)           a file's text, of a table
--   perfjson.tg(tg)                  a TG (perffile.parse's form) as a
--                                    file has it: its settings that are
--                                    not the default, the voice a table
--   perfjson.performance(p, extra, tg_count, name [, step])  the same for a
--                                    performance (extra: the scripts');
--                                    step, if given: called after each TG
--
-- perffile.lua reads a performance's .json file through read, and
-- performance.lua exports and loads TGs with these.

local json = require "json"
local util = require "util"
local perf = require "perffile"
local keep = require "kept"
local voices = require "voices"
-- Patch is required where used: the host tools load this module, and the
-- boot does not load patch.

local M = {}

M.Format, M.Version = "minidexed", 1
M.Kinds = { performance = "a performance", tg = "a TG" }

-- A TG's settings that a file's voice_data replaces
local VoiceKeys = { bank = true, voice = true, voice_data = true, ops = true, ops_on = true }

-- A file's table as the Lua file would have it: JSON's keys are strings,
-- so a whole-number key ("3") is a number again, at any depth (ops by
-- operator, a response's points beside its interp, LFOs by number)
local function numbered(t)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do
    local n = type(k) == "string" and k:match("^[1-9]%d*$") and tonumber(k)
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

function M.text(kind, t)
  local body = json.encode(t, "\t")
  local head = ('{\n\t"format": "%s",\n\t"kind": "%s",\n\t"version": %d'):format(M.Format, kind, M.Version)
  if body:sub(1, 1) ~= "{" or body == "{}" then return head .. "\n}\n" end      -- (empty)
  return head .. ",\n" .. body:sub(3) .. "\n"
end

-- What is kept of the file the values came from (kept.lua: a list) into out, a file's
-- table: a setting at its default is not in out, but in values
local function put_kept(out, values, list)
  if not list then return end
  local all = util.copy(values)
  keep.merge(list, all)
  for _, e in ipairs(list) do
    local v = all[e.path[1]]
    if #e.path > 1 and type(v) == "table" then v = v[e.path[2]] end
    if util.same(v, e.raw) then
      if #e.path == 1 then out[e.path[1]] = e.raw
      else
        if type(out[e.path[1]]) ~= "table" then out[e.path[1]] = {} end
        out[e.path[1]][e.path[2]] = e.raw
      end
    end
  end
end

-- A TG's voice (voice_data, its ops and ops_on) as a voice table; nil if
-- it has none (the bank's voice)
local function voice_table(tg)
  local patch = require "patch"
  local v = type(tg.voice_data) == "string" and voices.from_hex(tg.voice_data)
  if not v then return nil end
  v[voices.OpsOn] = tg.ops_on or voices.AllOps
  local ext = type(tg.ops) == "table" and next(tg.ops) ~= nil and patch.ops_to_ext(tg.ops) or nil
  return patch.to_table(v, ext)
end

function M.tg(tg)
  tg = perf.whole_voice(tg)
  local out = json.object({})
  local kept = tg.voice_kept or {}
  local voice = voice_table(tg)
  for _, s in ipairs(perf.tg_schema) do
    local v = perf.lookup(tg, s[1])
    if v ~= nil and not util.same(v, s[3]) and not (voice and VoiceKeys[s[1]]) then
      perf.put(out, s[1], v)
    end
  end
  if voice then keep.merge(kept.voice, voice) end
  out.voice_data = voice or (type(tg.voice_data) ~= "string" and tg.voice_data) or out.voice_data
  put_kept(out, tg, tg.kept)
  if not voice then put_kept(out, tg, kept.tg) end
  return out
end

function M.performance(p, extra, tg_count, name, step)
  local out = { name = name, tg = {} }
  for t = 1, tg_count do
    out.tg[t] = M.tg(p.tg[t] or {})
    if step then step() end
  end
  for _, section in ipairs(perf.Tables) do
    if type(p[section]) == "table" and next(p[section]) ~= nil then out[section] = p[section] end
  end
  for _, s in ipairs(perf.extra_schema) do
    local v = perf.lookup(p, s[1])
    if v ~= nil and not util.same(v, s[3]) then perf.put(out, s[1], v) end
  end
  put_kept(out, p, p.kept)
  if extra and next(extra) ~= nil then out.scripts = extra end
  return out
end

return M
