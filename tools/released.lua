-- released.lua: the record of what a performance's file may have, so that no release
-- loses or changes what someone saved (notes/releasing.md).
--
-- tests/host/released/record.lua has every setting, effect parameter, voice field and
-- wave of every release: its kind, default, range and choices. What is now in the code is
-- compared with it. Refused:
--
--   a name gone, or used again for something else      files have it
--   another kind, a narrower range, a choice gone      files have values of it
--   another default                                    a save leaves out what is at its default
--
-- What is new, a wider range and more choices are only said: they are for the
-- release notes (a CC spreads over a parameter's whole range, so its steps move).
-- The settings of minidexed.lua are not here: that file is the user's own.
--
-- To do a refused thing on purpose, change its line in the record: gone = true for a
-- name taken out, else the new values. The commit then shows it. A row on trial has
-- draft = true (perffile.lua): it is not recorded, and nothing is promised of it.
--
-- Usage: luajit tools/released.lua REPO                   compare; exit status 1 if refused
--        luajit tools/released.lua REPO --write VERSION   at a release: the record with
--                                                         what is new (nothing refused)

local repo, write, version = arg[1] or ".", arg[2] == "--write", arg[3]
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/src/cores/dexed/lua/?.lua;" .. package.path
local datafile = require "datafile"
local json = require "json"
local util = require "util"

local Record = repo .. "/tests/host/released/record.lua"
local Sections = { "tg", "performance", "effects", "voice", "op", "waves" }

local function read(path)
  local f = assert(io.open(path, "rb"))
  local text = f:read("*a")
  f:close()
  return text
end

-- What is in the code now: { [section] = { [path] = row } }, a row { kind, default,
-- min =, max =, choices = }. From the patch editor's schema, which the Lua's tables make
-- (tests/host/editor-schema.sh checks that it is current), and the effects' tables
local function now()
  local out = {}
  local schema = assert(json.decode(read(repo .. "/patch_editor/site/schema.json")))
  local function row(r)
    -- (a choice's values as a file has them; a channel's and a response's are not a list of names)
    local choices = r.type == "choice" and (r.values or r.choices) or nil
    return { r.type, r.default, min = r.min, max = r.max, choices = choices }
  end
  for _, section in ipairs { "tg", "performance", "voice", "op" } do
    out[section] = {}
    for _, r in ipairs(schema[section]) do if not r.draft then out[section][r.path] = row(r) end end
  end
  out.waves = {}
  for _, w in ipairs(schema.waves) do
    out.waves[w.name] = { "wave", w.id }
    for _, p in ipairs(w.params) do out.waves[w.name .. "." .. p.path] = row(p) end
  end
  out.effects = {}
  for _, e in ipairs(dofile(repo .. "/src/lua/fxparams.lua")) do
    for _, p in ipairs(e.params) do
      local choices
      for c in (p.choices or ""):gmatch("[^,]+") do choices = choices or {} choices[#choices + 1] = c end
      out.effects[e.section .. "." .. p.name] = { choices and "choice" or "real",
        choices and choices[p.default + 1] or p.default, min = not choices and p.min or nil,
        max = not choices and p.max or nil, choices = choices }
    end
  end
  return out
end

local function has(list, x)
  for _, y in ipairs(list) do if y == x then return true end end
end
local function text(v) return (datafile.serialize(v):gsub("\n%s*", " ")) end

-- What is refused, and what is said: two lists of lines
local function compare(record, code)
  local refused, said = {}, {}
  local function no(...) refused[#refused + 1] = string.format(...) end
  local function say(...) said[#said + 1] = string.format(...) end
  for _, section in ipairs(Sections) do
    for path, was in pairs(record[section] or {}) do
      local is = code[section][path]
      local name = section .. " " .. path
      if was.gone then
        if is then no("%s: it was in a release, and gone: its name may not come back", name) end
      elseif not is then no("%s: it is in a release", name)
      else
        if is[1] ~= was[1] then no("%s: its kind is %s, not %s", name, was[1], is[1]) end
        if not util.same(is[2], was[2]) then no("%s: its default is %s, not %s", name, text(was[2]), text(is[2])) end
        if was.min and is.min and (is.min > was.min or is.max < was.max) then
          no("%s: its range is %s to %s, not %s to %s", name, was.min, was.max, is.min, is.max)
        elseif was.min ~= is.min or was.max ~= is.max then
          say("%s: %s to %s (%s to %s before)", name, text(is.min), text(is.max), text(was.min), text(was.max))
        end
        for _, c in ipairs(was.choices or {}) do
          if not has(is.choices or {}, c) then no("%s: its choice %s", name, text(c)) end
        end
        for _, c in ipairs(is.choices or {}) do
          if not has(was.choices or {}, c) then say("%s: a new choice, %s", name, text(c)) end
        end
      end
    end
    for path in pairs(code[section]) do
      if not (record[section] or {})[path] then say("%s %s: new", section, path) end
    end
  end
  table.sort(refused)
  table.sort(said)
  return refused, said
end

local function record_text(record, name)
  local out = { "-- What a performance's file may have, as released (tools/released.lua, which says what",
    "-- this is for and writes it). Each: { kind, default, min =, max =, choices = }; gone = true:",
    "-- taken out, and its name not to be used again", "return {", ("  version = %q,"):format(name) }
  for _, section in ipairs(Sections) do
    out[#out + 1] = "  " .. section .. " = {"
    local paths = {}
    for path in pairs(record[section]) do paths[#paths + 1] = path end
    table.sort(paths)
    for _, path in ipairs(paths) do
      out[#out + 1] = ("    [%q] = %s,"):format(path, text(record[section][path]))
    end
    out[#out + 1] = "  },"
  end
  out[#out + 1] = "}\n"
  return table.concat(out, "\n")
end

local M = { compare = compare, now = now, read = function() return dofile(Record) end }
if ... == "released" then return M end          -- (its test)

local f = io.open(Record, "rb")
local record = { version = "none" }
if f then f:close() record = M.read() end
local code = now()
local refused, said = compare(record, code)
for _, line in ipairs(said) do print("since " .. record.version .. ": " .. line) end
for _, line in ipairs(refused) do print("REFUSED " .. line) end
if #refused > 0 then
  print("released.lua: files saved with " .. record.version .. " would lose this, or sound different (see its top)")
  os.exit(1)
end
if write then
  assert(version, "--write VERSION")
  for _, section in ipairs(Sections) do
    record[section] = record[section] or {}
    for path, r in pairs(code[section]) do record[section][path] = r end
  end
  local out = assert(io.open(Record, "wb"))
  out:write(record_text(record, version))
  out:close()
  print(Record .. ": " .. version)
else
  print(("released: nothing of %s is lost (%d new or wider)"):format(record.version, #said))
end
