-- export-schema.lua: writes MiniDexed's settings schema
-- (src/lua/configschema.lua) and the performance file's TG settings
-- (src/lua/perffile.lua, tg_schema) as JSON, for tools/ini2lua.py, which
-- reads tools/schema.json rather than the Lua source.
--
-- Usage: luajit tools/export-schema.lua [REPO] > tools/schema.json
-- (tools/export-schema.sh runs it and remakes src/config/minidexed.lua)

local repo = arg[1] or "."
package.path = repo .. "/src/lua/?.lua"
package.preload.lfs = function() return {} end		-- (perffile.lua's, unused here)
local settings = require "configschema"
local perf = require "perffile"

local function is_list(t)
	local n = #t
	for k in pairs(t) do
		if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then return false end
	end
	return true
end

-- A value as JSON: keys sorted, an empty table a list, whole numbers
-- without a fraction (an integer key is a string of digits: ini2lua.py
-- turns it back)
local function json(v)
	local t = type(v)
	if v == nil then return "null" end
	if t == "boolean" then return tostring(v) end
	if t == "number" then
		if v % 1 == 0 and math.abs(v) < 2^53 then return ("%d"):format(v) end
		return ("%.14g"):format(v)
	end
	if t == "string" then
		return '"' .. v:gsub('[%c"\\]', function(c)
			return ({ ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\t"] = "\\t" })[c]
				or ("\\u%04x"):format(c:byte())
		end) .. '"'
	end
	assert(t == "table", "not data: " .. t)
	local out = {}
	if is_list(v) then
		for i = 1, #v do out[i] = json(v[i]) end
		return "[" .. table.concat(out, ", ") .. "]"
	end
	local keys = {}
	for k in pairs(v) do keys[#keys + 1] = k end
	table.sort(keys, function(a, b)
		if type(a) == type(b) then return a < b end
		return type(a) == "number"
	end)
	for i, k in ipairs(keys) do out[i] = json(tostring(k)) .. ": " .. json(v[k]) end
	return "{" .. table.concat(out, ", ") .. "}"
end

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
		{ "comment", s[4] }, { "min", s.min }, { "max", s.max }, { "choices", s.choices },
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
