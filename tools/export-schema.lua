-- export-schema.lua: writes MiniDexed's settings schema
-- (src/lua/configschema.lua) and the performance file's TG settings
-- (src/lua/perffile.lua, tg_schema) as JSON, for tools/ini2lua.py, which
-- reads tools/schema.json rather than the Lua source.
--
-- Usage: luajit tools/export-schema.lua [REPO] > tools/schema.json
-- (tools/export-schema.sh runs it and remakes src/config/minidexed.lua)

local repo = arg[1] or "."
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/src/cores/dexed/lua/?.lua"
package.preload.lfs = function() return {} end          -- (perffile.lua's, unused here)
local settings = require "configschema"
local perf = require "perffile"
local json = require("json").encode           -- (src/lua/json.lua: one line)

-- An object of the fields of a row that are set, in this order
local function row(fields)
  local out = {}
  for _, f in ipairs(fields) do
    if f[2] ~= nil then out[#out + 1] = json(f[1]) .. ": " .. json(f[2]) end
  end
  return "{" .. table.concat(out, ", ") .. "}"
end

local lines = { "{", '"sections": [' }
for i, s in ipairs(settings.sections) do
  lines[#lines + 1] = "\t" .. json(s) .. (i < #settings.sections and "," or "")
end
lines[#lines + 1] = "],"
lines[#lines + 1] = '"settings": ['
for i, s in ipairs(settings.schema) do
  lines[#lines + 1] = "\t" .. row { { "path", s[1] }, { "kind", s[2] }, { "default", s[3] },
    { "comment", s[4] }, { "min", s.min }, { "max", s.max }, { "choices", s.choices }, { "max_length", s.max_length },
    { "channels", s.channels } } .. (i < #settings.schema and "," or "")
end
lines[#lines + 1] = "],"
lines[#lines + 1] = '"tg": ['
for i, s in ipairs(perf.tg_schema) do
  lines[#lines + 1] = "\t" .. row { { "path", s[1] }, { "kind", s[2] }, { "default", s[3] },
    { "min", s.min }, { "max", s.max }, { "choices", s.choices }, { "doc", s.doc } }
    .. (i < #perf.tg_schema and "," or "")
end
lines[#lines + 1] = "]"
lines[#lines + 1] = "}"
io.write(table.concat(lines, "\n"), "\n")
