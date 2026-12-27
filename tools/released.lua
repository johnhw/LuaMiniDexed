-- released.lua: the record of what a performance's file may have, so that no release
-- loses or changes what someone saved (notes/releasing.md).
--
-- tests/host/released/record.lua has every setting, effect parameter, voice field and
-- wave of every release: its kind, default, range and choices; and the names that files use:
-- the response curves (and their points), the matrix's LFO shapes and the sources with a name of
-- a CC, the game pad's controls. What is now in the code is
-- compared with it. Refused:
--
--   a name gone, or used again for something else      files have it
--   another kind, a narrower range, a choice gone      files have values of it
--   another default                                    a save leaves out what is at its default
--
-- What is new, a wider range and more choices are only said: they are for the
-- release notes (a CC spreads over a parameter's whole range, so its steps move). So are
-- a default CC that does something else, a factory voice in another's place (a program
-- change gives that one), and a choice in another place of its list: its CC's steps
-- move, and the C++ has it by its place, so that must have been changed too.
--
-- Every synth core that is no draft is in it (src/cores/README.md): the DX7's as above,
-- another's as "NAME voice", "NAME tg", "NAME cc" and "NAME banks". One whose mark
-- draft is taken away is refused until the record has it: --cores, in the same commit.
-- The settings of minidexed.lua are not here: that file is the user's own.
--
-- To do a refused thing on purpose, change its line in the record: gone = true for a
-- name taken out, else the new values. The commit then shows it. A row on trial has
-- draft = true (perffile.lua): it is not recorded, and nothing is promised of it.
--
-- Usage: luajit tools/released.lua REPO                   compare; exit status 1 if refused
--        luajit tools/released.lua REPO --write VERSION   at a release: the record with
--                                                         what is new (nothing refused)
--        luajit tools/released.lua REPO --cores           the cores whose mark draft has just been
--                                                         taken away put in it, and nothing else

local repo, write, version = arg[1] or ".", arg[2] == "--write", arg[3]
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/src/cores/dexed/lua/?.lua;" .. package.path
local datafile = require "datafile"
local json = require "json"
local util = require "util"

local corespec = require "corespec"

local Record = repo .. "/tests/host/released/record.lua"
local Sections = { "tg", "performance", "effects", "voice", "op", "waves", "cc", "names" }      -- (and the other cores')
local DX7 = "dexed"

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
  out.cc = {}
  for _, r in ipairs(require("configschema").schema) do
    if r[1] == "midi.cc" then
      for cc, what in pairs(r[3]) do out.cc[tostring(cc)] = { "cc", what } end
    end
  end
  out.names = {}
  -- (their modules need the kernel: the tables are read from the text)
  local function list(module, name)
    local code = assert(read(("%s/src/lua/%s.lua"):format(repo, module)):match("\nM%." .. name .. " = (%b{})"), name)
    return assert(loadstring("return " .. code))()
  end
  for name, r in pairs(list("response", "Named")) do out.names["response " .. name] = { "response", r } end
  for _, name in ipairs(list("modmatrix", "Shapes")) do out.names["shape " .. name] = { "shape" } end
  for name, n in pairs(list("modmatrix", "NamedCCs")) do out.names["source " .. name] = { "source", n } end
  for k, name in pairs(list("gamepad", "Buttons")) do
    out.names["button " .. tostring(type(k) == "number" and name or k)] = { "button" }
  end
  return out
end

-- Another core's description, added to out in sections of its own
local function add_core(out, spec)
  corespec.complete(spec)                 -- (the host's rows are in its files too)
  local function section(what)
    out[spec.name .. " " .. what] = out[spec.name .. " " .. what] or {}
    return out[spec.name .. " " .. what]
  end
  for _, what in ipairs { "voice", "tg" } do
    for _, p in ipairs((corespec.params(spec[what] or {}))) do
      local r = p.row
      if not r.draft then section(what)[p.path] = { r[2], p.default, min = r.min, max = r.max, choices = r.choices } end
    end
  end
  for cc, what in pairs(spec.cc or {}) do section("cc")[tostring(cc)] = { "cc", what } end
  for b, bank in ipairs(spec.banks or {}) do
    for n, voice in ipairs(bank.voices) do section("banks")[("%d:%d"):format(b, n)] = { "voice", voice.name } end
  end
end

-- The other cores that are no drafts, by their folders' names
local function cores()
  local list = {}
  local names = assert(io.popen(("ls '%s/src/cores'"):format(repo)))
  for name in names:lines() do
    local f = name ~= DX7 and io.open(("%s/src/cores/%s/lua/%s.lua"):format(repo, name, name), "rb")
    if f then
      f:close()
      local spec = dofile(("%s/src/cores/%s/lua/%s.lua"):format(repo, name, name))
      if not spec.draft then list[#list + 1] = spec end
    end
  end
  names:close()
  return list
end

local function sections(...)
  local list, seen = util.copy(Sections), { version = true }
  for _, name in ipairs(list) do seen[name] = true end
  local more = {}
  for i = 1, select("#", ...) do
    for name in pairs((select(i, ...))) do
      if not seen[name] then seen[name], more[#more + 1] = true, name end
    end
  end
  table.sort(more)
  for _, name in ipairs(more) do list[#list + 1] = name end
  return list
end

local function has(list, x)
  for i, y in ipairs(list) do if y == x then return i end end
end
local function text(v) return (datafile.serialize(v):gsub("\n%s*", " ")) end

-- What is refused, and what is said: two lists of lines
local function compare(record, code)
  local refused, said = {}, {}
  local function no(...) refused[#refused + 1] = string.format(...) end
  local function say(...) said[#said + 1] = string.format(...) end
  for _, section in ipairs(sections(record, code)) do
    local only_said = section:match("cc$") or section:match(" banks$")
    for path, was in pairs(record[section] or {}) do
      local is = (code[section] or {})[path]
      local name = section .. " " .. path
      if only_said then
        if not util.same(is, was) then say("%s: %s (%s before)", name, is and text(is[2]) or "none", text(was[2])) end
      elseif was.gone then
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
        local moved
        for i, c in ipairs(was.choices or {}) do
          local at = has(is.choices or {}, c)
          if not at then no("%s: its choice %s", name, text(c))
          elseif at ~= i then moved = moved or c end
        end
        if moved then say("%s: choices in other places (%s): the C++'s too?", name, text(moved)) end
        for _, c in ipairs(is.choices or {}) do
          if not has(was.choices or {}, c) then say("%s: a new choice, %s", name, text(c)) end
        end
      end
    end
    for path in pairs(code[section] or {}) do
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
  for _, section in ipairs(sections(record)) do
    out[#out + 1] = ("  [%q] = {"):format(section)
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

local M = { compare = compare, now = now, add_core = add_core, read = function() return dofile(Record) end }
if ... == "released" then return M end          -- (its test)

local f = io.open(Record, "rb")
local record = { version = "none" }
if f then f:close() record = M.read() end
local code = now()
local missing = {}
for _, spec in ipairs(cores()) do
  add_core(code, spec)
  if not record[spec.name .. " voice"] then missing[#missing + 1] = spec.name end
end
local refused, said = compare(record, code)
for _, line in ipairs(said) do print("since " .. record.version .. ": " .. line) end
for _, line in ipairs(refused) do print("REFUSED " .. line) end
if #refused > 0 then
  print("released.lua: files saved with " .. record.version .. " would lose this, or sound different (see its top)")
  os.exit(1)
end
if #missing > 0 and not write and arg[2] ~= "--cores" then
  print("REFUSED " .. table.concat(missing, ", ") .. ": no draft now, and not in the record: "
    .. "luajit tools/released.lua . --cores, in the same commit")
  os.exit(1)
end
local function save(as)
  local out = assert(io.open(Record, "wb"))
  out:write(record_text(record, as))
  out:close()
  print(Record .. ": " .. as)
end
if arg[2] == "--cores" then
  for _, name in ipairs(missing) do
    for section, rows in pairs(code) do
      if section:sub(1, #name + 1) == name .. " " then record[section] = rows end
    end
  end
  save(record.version)
elseif write then
  assert(version, "--write VERSION")
  for _, section in ipairs(sections(record, code)) do
    record[section] = record[section] or {}
    if section:match("cc$") or section:match(" banks$") then record[section] = {} end     -- (as they are now)
    for path, r in pairs(code[section] or {}) do record[section][path] = r end
  end
  save(version)
else
  print(("released: nothing of %s is lost (%d new or wider)"):format(record.version, #said))
end
