-- util.lua: small helpers the modules share.
--
--   util.copy(v)              a deep copy (v itself if not a table)
--   util.same(a, b)           deep equality of plain data
--   util.lookup(t, path)      the value at "a.b.c" in t, or nil
--   util.put(t, path, v)      sets it, making the tables on the way
--   util.clamp(v, lo, hi)
--   util.hex(data, n [, first])  n bytes of a uint8_t pointer as "90 3C 64"
--   util.logger(prefix)       function(fmt, ...) printing "prefix: ..."
--                             (print as it is when called: logging.lua
--                             may replace it)

local M = {}

function M.copy(v)
	if type(v) ~= "table" then return v end
	local t = {}
	for k, x in pairs(v) do t[k] = M.copy(x) end
	return t
end

function M.same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for k, v in pairs(a) do if not M.same(v, b[k]) then return false end end
	for k in pairs(b) do if a[k] == nil then return false end end
	return true
end

function M.lookup(t, path)
	local v = t
	for part in path:gmatch("[%w_]+") do
		if type(v) ~= "table" then return nil end
		v = v[part]
	end
	return v
end

function M.put(t, path, v)
	for part in path:gmatch("([%w_]+)%.") do
		t[part] = t[part] or {}
		t = t[part]
	end
	t[path:match("([%w_]+)$")] = v
end

function M.clamp(v, lo, hi)
	return v < lo and lo or v > hi and hi or v
end

-- n bytes from data (a uint8_t pointer or array) as hex, "90 3C 64", from
-- index first (default 0)
function M.hex(data, n, first)
	first = first or 0
	local t = {}
	for i = first, first + n - 1 do t[#t + 1] = ("%02X"):format(data[i]) end
	return table.concat(t, " ")
end

function M.logger(prefix)
	prefix = prefix and prefix .. ": " or ""
	return function(fmt, ...) print(prefix .. fmt:format(...)) end
end

return M
