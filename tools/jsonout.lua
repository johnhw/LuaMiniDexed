-- jsonout.lua: a Lua value as JSON, for the tools that export the Pi's
-- tables (export-schema.lua, export-editor-schema.lua). Keys are sorted,
-- an empty table is a list, whole numbers have no fraction (an integer
-- key is a string of digits).
--
--   local json = require "jsonout"
--   json(value)          the JSON text, on one line

local function is_list(t)
	local n = #t
	for k in pairs(t) do
		if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then return false end
	end
	return true
end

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

return json
