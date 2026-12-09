-- properties.lua
--
-- Reader for "name=value" property files such as minidexed.ini.
--
-- This is a faithful port of Circle's CPropertiesBaseFile parser and the
-- CProperties getters (addon/Properties), so that a file gives exactly the
-- same values in Lua as it did in C++, including the corner cases:
--
--   * the first definition of a name wins
--   * "Name" alone or "Name=" gives the empty string, which reads as 0
--   * a value may start with '#'; comments only start at a line start
--   * lookups see the default section (before any [section]) only
--   * on a parse error the names read so far are kept
--   * numbers follow strtoul(s, &end, 0): hex (0x..), octal (0..), sign
--
-- Usage:
--   local properties = require "properties"
--   local p = properties.load("SD:/minidexed.ini")   -- or properties.parse(text)
--   p:number("SampleRate", 48000), p:string("SoundDevice", "pwm"), p:ip("NetworkIPAddress")

local ffi = require "ffi"

local M = {}

local byte, sub = string.byte, string.sub

-- Limits of the C++ parser (MAX_PROPERTY_*_LENGTH - 2 characters)
local MAX_SECTION = 98
local MAX_NAME    = 98
local MAX_VALUE   = 498

local function is_name_char(c)
	return (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or (c >= 48 and c <= 57)
	    or c == 95 or c == 45 or c == 46		-- _ - .
end

-- strtoul() as implemented by newlib, for the target's unsigned long.
-- Returns the value (uint64_t cdata) and the index of the first character
-- not converted (start index if nothing was converted).
local ULONG_BITS = ffi.sizeof("long") * 8
local ULONG_MAX = ULONG_BITS == 64 and 0xFFFFFFFFFFFFFFFFULL or 0xFFFFFFFFULL

local function digit_value(c)
	if not c then return nil end
	if c >= 48 and c <= 57 then return c - 48 end
	if c >= 65 and c <= 90 then return c - 55 end
	if c >= 97 and c <= 122 then return c - 87 end
	return nil
end

local function strtoul(s, start, base)
	local i = start
	local c = byte(s, i)
	while c == 32 or (c and c >= 9 and c <= 13) do
		i = i + 1; c = byte(s, i)
	end
	local neg = false
	if c == 45 then neg = true; i = i + 1; c = byte(s, i)	-- '-'
	elseif c == 43 then i = i + 1; c = byte(s, i)		-- '+'
	end
	local x = byte(s, i + 1)
	if (base == 0 or base == 16) and c == 48 and (x == 120 or x == 88) then
		i = i + 2; c = byte(s, i)
		base = 16
	end
	if base == 0 then
		base = c == 48 and 8 or 10
	end
	local cutoff = ULONG_MAX / base
	local cutlim = ULONG_MAX % base
	local acc, any = 0ULL, 0
	while true do
		local d = digit_value(c)
		if not d or d >= base then break end
		if any < 0 or acc > cutoff or (acc == cutoff and d > cutlim) then
			any = -1
		else
			any = 1
			acc = acc * base + d
		end
		i = i + 1; c = byte(s, i)
	end
	if any < 0 then
		acc = ULONG_MAX
	elseif neg then
		acc = ULONG_BITS == 64 and -acc or (-acc) % 0x100000000ULL
	end
	return acc, any ~= 0 and i or start
end
M.strtoul = strtoul

-- Parser states, as in propertiesbasefile.cpp
local WAIT_SECTION, COPY_SECTION, WAIT_NAME, COPY_NAME,
      WAIT_VALUE, COPY_VALUE, COMMENT = 1, 2, 3, 4, 5, 6, 7

local Properties = {}
Properties.__index = Properties

-- Parses the text of a property file. Returns the properties object, plus
-- an error message for the first syntax error (nil if there was none).
function M.parse(text)
	local sections = { }		-- name -> { [prop] = value }
	local current = ""		-- current section name
	local state, prev = WAIT_SECTION, nil
	local section, name, value = {}, {}, {}
	local line = 1

	local function add(v)
		local props = sections[current]
		if not props then props = {}; sections[current] = props end
		local n = table.concat(name)
		if props[n] == nil then props[n] = v end
	end

	local function feed(c)
		if c == 13 then return true end		-- '\r'

		if state == WAIT_SECTION then
			if c == 32 or c == 9 then
			elseif c == 10 then line = line + 1
			elseif c == 35 then prev = state; state = COMMENT
			elseif c == 91 then state = COPY_SECTION; section = {}
			else
				state = WAIT_NAME
				return feed(c)
			end

		elseif state == COPY_SECTION then
			if c == 32 or c == 9 then
			elseif c == 10 or c == 35 then return false
			elseif c == 93 then				-- ']'
				if #section == 0 then return false end
				current = table.concat(section)
				state = WAIT_NAME
			elseif is_name_char(c) then
				if #section >= MAX_SECTION then return false end
				section[#section + 1] = string.char(c)
			else
				return false
			end

		elseif state == WAIT_NAME then
			if c == 32 or c == 9 then
			elseif c == 10 then line = line + 1
			elseif c == 35 then prev = state; state = COMMENT
			elseif is_name_char(c) then
				name = { string.char(c) }
				state = COPY_NAME
			else
				return false
			end

		elseif state == COPY_NAME then
			if is_name_char(c) then
				if #name >= MAX_NAME then return false end
				name[#name + 1] = string.char(c)
			elseif c == 61 or c == 32 or c == 9 then	-- '=' or blank
				state = WAIT_VALUE
			elseif c == 10 then
				add("")
				state = WAIT_SECTION
				line = line + 1
			else
				return false
			end

		elseif state == WAIT_VALUE then
			if c == 32 or c == 9 or c == 61 then
			elseif c == 10 then
				add("")
				state = WAIT_SECTION
				line = line + 1
			else
				if not (c > 32 and c <= 126) then return false end
				value = { string.char(c) }
				state = COPY_VALUE
			end

		elseif state == COPY_VALUE then
			if c == 10 then
				-- remove trailing blanks (never the first character)
				local n = #value
				while n > 1 and (value[n] == " " or value[n] == "\t") do
					value[n] = nil; n = n - 1
				end
				add(table.concat(value))
				state = WAIT_SECTION
				line = line + 1
			elseif not (c >= 32 and c <= 126) then
				return false
			else
				if #value >= MAX_VALUE then return false end
				value[#value + 1] = string.char(c)
			end

		else -- COMMENT
			if c == 10 then
				state = prev; prev = nil
				line = line + 1
			end
		end

		return true
	end

	local err
	for i = 1, #text do
		if not feed(byte(text, i)) then err = line; break end
	end
	if not err then
		if not feed(10) then err = line end	-- fake an empty line at the end
	end

	-- After a successful load the default section is selected. After an
	-- error the section being parsed stays selected (as in C++).
	local selected = err and current or ""

	return setmetatable({ sections = sections, props = sections[selected] or {} }, Properties),
	       err and ("syntax error in line " .. err)
end

-- Loads and parses a file. Returns nil if it cannot be opened (all getters
-- then return their defaults, as in C++).
function M.load(path)
	local f = io.open(path, "rb")
	if not f then
		return setmetatable({ sections = {}, props = {} }, Properties), "cannot open " .. path
	end
	local text = f:read("*a")
	f:close()
	return M.parse(text)
end

function Properties:is_set(name)
	return self.props[name] ~= nil
end

function Properties:string(name, default)
	local v = self.props[name]
	if v == nil then return default end
	return v
end

-- CProperties::GetNumber: an unsigned number, default if absent or invalid
function Properties:number(name, default)
	local v = self.props[name]
	if v == nil then return default end
	local n, e = strtoul(v, 1, 0)
	if e <= #v then return default end		-- trailing characters
	if n > 0xFFFFFFFFULL then return default end
	return tonumber(n)
end

-- CProperties::GetSignedNumber: an optional "-", then an unsigned number
-- below 0x80000000; default if absent or invalid
function Properties:signed(name, default)
	local v = self.props[name]
	if v == nil then return default end
	local minus = byte(v, 1) == 45			-- '-'
	local n, e = strtoul(v, minus and 2 or 1, 0)
	if e <= #v then return default end		-- trailing characters
	if n >= 0x80000000ULL then return default end
	n = tonumber(n)
	return minus and -n or n
end

-- CProperties::GetIPAddress: { a, b, c, d } or nil if absent or invalid
function Properties:ip(name)
	local v = self.props[name]
	if v == nil then return nil end
	local ip, pos = {}, 1
	for i = 1, 4 do
		local n, e = strtoul(v, pos, 10)
		if i < 4 then
			if byte(v, e) ~= 46 then return nil end	-- '.'
		else
			if e <= #v then return nil end
		end
		if n > 255 then return nil end
		ip[i] = tonumber(n)
		pos = e + 1
	end
	return ip
end

-- Writes name/value pairs the way CPropertiesFatFsFile::Save does, for
-- properties in the default section: "name=value\n" in the given order.
-- pairs_list: { { name, value }, ... } with string values
function M.serialize(pairs_list)
	local out = {}
	for i, p in ipairs(pairs_list) do
		out[i] = p[1] .. "=" .. p[2] .. "\n"
	end
	return table.concat(out)
end

-- Iterates over all name/value pairs of the default section
function Properties:pairs()
	return pairs(self.props)
end

return M
