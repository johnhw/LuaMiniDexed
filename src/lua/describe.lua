-- describe.lua: a synth core's description in the form that other programs have it: groups of rows, as
-- remote.lua sends them (which says what is in a group and a row) and as the patch editor's files have them
-- (tools/export-editor-schema.lua). It needs no kernel, so that both are made here.
--
--   describe.voice(add, spec)      the groups of a voice's parameters, each given to add(group), which
--                                  returns it with its rows, a list
--   describe.settings(spec)        the rows of its own settings of a TG (not a bare core's: among the host's)
--   describe.obeyed(spec, name)    whether the core does anything by a TG's setting of the host's
--                                  ("mod_wheel.pitch"); and what it calls it, if it has a name for it

local notemod = require "notemod"
local perf = require "perffile"
local spec_of = require "corespec"

local M = {}

-- What a core must obey (its description's uses) for a TG's setting to do something
local Needs = { detune = "detune", pitch_bend = "pitch_bend", portamento = "portamento", mono = "mono", overdrive = "overdrive" }
local Controllers = {}
for _, name in ipairs(perf.Controllers) do Controllers[name], Controllers["response." .. name] = true, true end

function M.obeyed(spec, name)
  local group, last = name:match("^(.-)%.([^.]+)$")
  if Controllers[name] or Controllers[group] then
    if not spec.controllers then return false end
    if not Controllers[group] or last == "range" then return true end
    return spec.controllers[last] ~= nil, spec.controllers[last]
  end
  local need = Needs[name] or Needs[group]
  if not need then return true end
  for _, use in ipairs(spec.uses or {}) do if use == need then return true end end
  return false
end

local source_names = {}
for i, name in ipairs(notemod.Sources) do source_names[i] = notemod.source_label(name) end

local function voice_row(row)
  if spec_of.own(row, "hide") then return nil end
  return { path = row[1], label = spec_of.own(row, "label") or row[1], kind = row[2], default = row.each or row[3],
           min = spec_of.own(row, "min"), max = spec_of.own(row, "max"), step = spec_of.own(row, "step"),
           init = spec_of.own(row, "init"), unit = row.unit, choices = row.choices, list = row.list,
           size = row.size, doc = row.doc, made = row.made, target = row.target,
           names = row.choices == notemod.Sources and source_names or nil }
end

function M.settings(spec)
  local rows = {}
  for _, row in ipairs(not spec.bare and spec.tg or {}) do rows[#rows + 1] = voice_row(row) end
  return rows
end

function M.voice(add, spec)
  local plain = add { of = "voice", name = "", label = "Voice", prefix = "tg{tg}.voice." }
  for _, row in ipairs(spec.voice) do
    if row.group then
      local label = row.label or row.group
      if row.count then label = label:find("%d", 1, true) and label:gsub("%%d", "{n}") or label .. " {n}" end
      local g = add { of = "voice", name = row.group, label = label, count = row.count,
        prefix = (spec.bare and row.count and "tg{tg}." or "tg{tg}.voice.") .. row.group .. (row.count and "{n}." or ".") }
      for _, r in ipairs(row) do g.rows[#g.rows + 1] = voice_row(r) end
    else
      plain.rows[#plain.rows + 1] = voice_row(row)
    end
  end
end

return M
