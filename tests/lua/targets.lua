-- Test of the targets' values (lua/targets.lua, lua/kinds.lua): every setting, voice parameter and
-- effect has a row, one conversion there and back, and under a CC each of its choices has as many of
-- the 128 values as any other. "test targets".

local config = require "config"
local cores = require "cores"
local fx = require "fx"
local kinds = require "kinds"
local perffile = require "perffile"
local targets = require "targets"
local util = require "util"

local M = {}

function M.run(log)
  local check = require("tests.check").new(log)

  local paths = {}
  for _, row in ipairs(perffile.tg_schema) do paths[#paths + 1] = "tg1." .. row[1] end
  for _, row in ipairs(config.schema) do paths[#paths + 1] = row[1] end
  for _, e in ipairs(fx.effects) do
    for _, p in ipairs(e.params) do paths[#paths + 1] = (e.name == "compressor" and "master." or "") .. e.name .. "." .. p.name end
  end
  for _, p in ipairs((require("corespec").params(cores.of(1).spec.voice))) do paths[#paths + 1] = "tg1.voice." .. p.path end
  for _, name in ipairs { "tg1.pitch_bend", "master_volume", "macro1", "venue_eq.low_freq", "venue_eq.enabled" } do paths[#paths + 1] = name end

  local bad, count, choices = {}, 0, 0
  local function wrong(path, ...) bad[#bad + 1] = path .. ": " .. table.concat({ ... }, " ") end
  for _, path in ipairs(paths) do
    local t, why = targets.find(path)
    if not t or not t.row then wrong(path, why or "no row")
    elseif kinds.ranged(t.row) then
      count = count + 1
      -- a part of its range and back
      for _, x in ipairs { 0, 0.3, 0.5, 1 } do
        local v = targets.from_unit(t, x)
        local again = targets.from_unit(t, targets.to_unit(t, v))
        local near = type(v) == "number" and type(again) == "number" and math.abs(v - again) <= 1e-9 * math.max(1, math.abs(v))
        if not near and v ~= again then wrong(path, tostring(x), tostring(v), tostring(again)) end
        -- a value as a file has it, and back
        local of_file = targets.value(t, 1, v)
        if t.kind ~= "config" and t.whole and targets.from_file(t, of_file) ~= v then wrong(path, "from a file", tostring(of_file)) end
      end
      -- a CC's 128 values, shared out alike
      if t.choice then
        choices = choices + 1
        local has, n = {}, 0
        for v = 0, 127 do
          local x = t.from_cc(v)
          if has[x] == nil then n = n + 1 end
          has[x] = (has[x] or 0) + 1
        end
        local least, most = 128, 0
        for _, k in pairs(has) do least, most = math.min(least, k), math.max(most, k) end
        if most - least > 1 or n < 2 then wrong(path, "a CC's values:", least, most) end
      end
    end
  end
  check("each has a row, and its values come back", table.concat(bad, "; "), "")
  check.ok(count > 200 and choices > 30, "many of them", count .. " " .. choices)

  -- What is given in either form
  local row = { "type", "choice", "b", choices = { "a", "b", "c" } }
  check("a choice by its place", kinds.taken(row, 2), "c")
  check("by its name", kinds.taken(row, "B"), "b")
  check("past the last", kinds.taken(row, 3), nil)
  check("a switch", tostring(kinds.taken({ "x", "bool", true }, 0)) .. tostring(kinds.taken({ "x", "bool", true }, true)), "falsetrue")
  check("no number", kinds.taken({ "x", "real", 0, min = 0, max = 1 }, 0 / 0), nil)
  check("held to its range", kinds.taken({ "x", "number", 0, min = 0, max = 9 }, 12.4), 9)
  check("scripts' names", util.round(100 * fx.get_unit("reverb", "size")), util.round(100 * fx.get("reverb", "size")))
  return check.done()
end

return M
