-- json.lua: JSON text from a Lua value and back, for the files the patch
-- editor exchanges with the Pi (perfjson.lua) and the tools that export
-- the Pi's tables.
--
--   local json = require "json"
--   json.encode(value)          JSON on one line
--   json.encode(value, "\t")    indented, a list of numbers or strings on
--                               one line
--   json.encode(value, indent, step)   step() is called after each table (to yield)
--   json.decode(text)           the value, or nil and an error
--   json.ascii(text)            JSON with what is not ASCII as \uXXXX (for MIDI: 7 bits)
--   json.object(t)              t, marked as an object: written {} when
--                               empty
--
-- Writing: keys are sorted (a number before a string), an empty table is a
-- list, a whole number has no fraction, a table whose keys are 1..n is a
-- list and any other an object (its keys as strings). Reading: an object
-- is a table of string keys, a list a table from 1; null is nil, so a
-- list with null in it has a gap.

local util = require "util"

local M = {}

local Object = {}
function M.object(t) return setmetatable(t, Object) end

local function is_list(t)
  return getmetatable(t) ~= Object and util.is_list(t)
end

local Escape = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\t"] = "\\t" }

local function scalar(v)
  local t = type(v)
  if v == nil then return "null" end
  if t == "boolean" then return tostring(v) end
  if t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then return "null" end
    return util.number_text(v)
  end
  if t == "string" then
    return '"' .. v:gsub('[%c"\\]', function(c)
      return Escape[c] or ("\\u%04x"):format(c:byte())
    end) .. '"'
  end
end

local function encode(v, indent, at, step)
  local s = scalar(v)
  if s then return s end
  assert(type(v) == "table", "not data: " .. type(v))
  local inner = indent and at .. indent
  local out = {}
  if is_list(v) then
    local flat = true
    for i = 1, #v do
      out[i] = encode(v[i], indent, inner, step)
      if type(v[i]) == "table" then flat = false end
    end
    if step then step() end
    if not indent or flat then return "[" .. table.concat(out, ", ") .. "]" end
    return "[\n" .. inner .. table.concat(out, ",\n" .. inner) .. "\n" .. at .. "]"
  end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b)
    if type(a) == type(b) then return a < b end
    return type(a) == "number"
  end)
  for i, k in ipairs(keys) do out[i] = scalar(tostring(k)) .. ": " .. encode(v[k], indent, inner, step) end
  if step then step() end
  if #out == 0 then return "{}" end
  if not indent then return "{" .. table.concat(out, ", ") .. "}" end
  return "{\n" .. inner .. table.concat(out, ",\n" .. inner) .. "\n" .. at .. "}"
end

function M.encode(v, indent, step)
  return encode(v, indent, "", step)
end

-- (what is no UTF-8 is a "?" in a box, U+FFFD)
function M.ascii(text)
  if not text:find("[\128-\255]") then return text end
  return (text:gsub("[\128-\255][\128-\191]*", function(c)
    local lead, n = c:byte(1), nil
    local size = lead >= 0xF0 and 4 or lead >= 0xE0 and 3 or lead >= 0xC2 and 2 or 0
    if size == 0 or size ~= #c then return "\\ufffd" end
    n = lead % 2 ^ (7 - size)
    for i = 2, size do n = n * 64 + c:byte(i) % 64 end
    if n < 0x10000 then return ("\\u%04x"):format(n) end
    n = n - 0x10000
    return ("\\u%04x\\u%04x"):format(0xD800 + math.floor(n / 1024), 0xDC00 + n % 1024)
  end))
end

-- Reading: a value at position i of s; returns it and the position after

local Unescape = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

local function utf8(n)
  if n < 0x80 then return string.char(n) end
  if n < 0x800 then return string.char(0xC0 + math.floor(n / 64), 0x80 + n % 64) end
  if n < 0x10000 then
    return string.char(0xE0 + math.floor(n / 4096), 0x80 + math.floor(n / 64) % 64, 0x80 + n % 64)
  end
  return string.char(0xF0 + math.floor(n / 262144), 0x80 + math.floor(n / 4096) % 64,
         0x80 + math.floor(n / 64) % 64, 0x80 + n % 64)
end

local function fail(s, i, what)
  local line = select(2, s:sub(1, i):gsub("\n", "")) + 1
  error({ ("line %d: %s"):format(line, what) })
end

local function skip(s, i)
  return s:find("[^ \t\r\n]", i) or #s + 1
end

local value

local function string_at(s, i)          -- (s:sub(i, i) is the opening quote)
  local out, j = {}, i + 1
  while true do
    local k = s:find('["\\%z\1-\31]', j)         -- (127 is none of JSON's control characters)
    if not k then fail(s, i, "a string not ended") end
    out[#out + 1] = s:sub(j, k - 1)
    local c = s:sub(k, k)
    if c == '"' then return table.concat(out), k + 1 end
    if c ~= "\\" then fail(s, k, "a control character in a string") end
    local e = s:sub(k + 1, k + 1)
    if e == "u" then
      local hex = s:match("^%x%x%x%x", k + 2)
      if not hex then fail(s, k, "a \\u escape not of 4 hex digits") end
      local n = tonumber(hex, 16)
      j = k + 6
      if n >= 0xD800 and n < 0xDC00 then        -- (a surrogate pair)
        local lo = s:match("^\\u(%x%x%x%x)", j)
        lo = lo and tonumber(lo, 16)
        if lo and lo >= 0xDC00 and lo < 0xE000 then
          n = 0x10000 + (n - 0xD800) * 1024 + (lo - 0xDC00)
          j = j + 6
        end
      end
      out[#out + 1] = utf8(n)
    elseif Unescape[e] then
      out[#out + 1] = Unescape[e]
      j = k + 2
    else
      fail(s, k, "a bad escape \\" .. e)
    end
  end
end

function value(s, i, depth)
  if depth >= 100 then fail(s, i, "nested too deeply") end   -- (100 levels: the top is 0, F13)
  i = skip(s, i)
  local c = s:sub(i, i)
  if c == "{" then
    local t = {}
    i = skip(s, i + 1)
    if s:sub(i, i) == "}" then return t, i + 1 end
    while true do
      if s:sub(i, i) ~= '"' then fail(s, i, "a key (a string) expected") end
      local k
      k, i = string_at(s, i)
      i = skip(s, i)
      if s:sub(i, i) ~= ":" then fail(s, i, "':' expected") end
      t[k], i = value(s, i + 1, depth + 1)
      i = skip(s, i)
      c = s:sub(i, i)
      if c == "}" then return t, i + 1 end
      if c ~= "," then fail(s, i, "',' or '}' expected") end
      i = skip(s, i + 1)
    end
  elseif c == "[" then
    local t, n = {}, 0
    i = skip(s, i + 1)
    if s:sub(i, i) == "]" then return t, i + 1 end
    while true do
      n = n + 1
      t[n], i = value(s, i, depth + 1)
      i = skip(s, i)
      c = s:sub(i, i)
      if c == "]" then return t, i + 1 end
      if c ~= "," then fail(s, i, "',' or ']' expected") end
      i = i + 1
    end
  elseif c == '"' then
    return string_at(s, i)
  end
  local number = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
  if number and number ~= "" and number ~= "-" then
    local n = tonumber(number)
    if not n then fail(s, i, "a bad number " .. number) end
    return n, i + #number
  end
  for word, v in pairs({ ["true"] = true, ["false"] = false }) do
    if s:sub(i, i + #word - 1) == word then return v, i + #word end
  end
  if s:sub(i, i + 3) == "null" then return nil, i + 4 end
  fail(s, i, i > #s and "the text ends early" or ("unexpected '%s'"):format(c))
end

function M.decode(s)
  if type(s) ~= "string" then return nil, "not text" end
  local ok, v, i = pcall(value, s, 1, 0)
  if not ok then
    if type(v) == "table" then return nil, v[1] end
    return nil, tostring(v)             -- (a stack overflow, say)
  end
  if skip(s, i) <= #s then
    local _, err = pcall(fail, s, skip(s, i), "text after the value")
    return nil, err[1]
  end
  return v
end

return M
