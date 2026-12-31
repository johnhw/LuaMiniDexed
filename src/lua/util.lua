-- util.lua: small helpers the modules share.
--
--   util.copy(v)              a deep copy (v itself if not a table)
--   util.same(a, b)           deep equality of plain data (two arrays of C: byte for byte)
--   util.lookup(t, path)      the value at "a.b.c" in t, or nil
--   util.put(t, path, v)      sets it, making the tables on the way
--   util.keys_of(path)        its keys: { "a", "b", "c" }
--   util.clamp(v, lo, hi)
--   util.hex(data, n [, first])  n bytes of a uint8_t pointer as "90 3C 64"
--   util.logger(prefix)       log(fmt, ...) prints "prefix: ..." (a notice,
--                             through print as it is when called: logging.lua
--                             may replace it); log.error(fmt, ...) and
--                             log.warn(fmt, ...) log at those levels
--   util.unstack(top, owner)  a chain of replaced things (each node's
--                             .replaced the one it replaced) without the
--                             nodes of owner: the new top, or nil
--   util.round(v)             to the nearest whole number
--   util.note_name(n)         MIDI note n as the performances count: 60 is "C3"
--   util.is_list(t)           true if t's keys are just 1..#t
--   util.number_text(v)       a finite number as the shortest text that
--                             reads back the same ("%d" if whole)
--   util.wrap(text, width)    text in lines of at most width characters (one at
--                             least), broken at spaces where it can
--   util.error_text(err)      an error as text (an error object's __tostring
--                             may fail too, or give no string)
--   util.heap_kb()            the C heap's free KB (nil on the host: no native)

local ffi = require "ffi"

local M = {}

function M.keys_of(path)
  local keys = {}
  for k in path:gmatch("[^.]+") do keys[#keys + 1] = k end
  return keys
end

function M.copy(v)
  if type(v) ~= "table" then return v end
  local t = {}
  for k, x in pairs(v) do t[k] = M.copy(x) end
  return t
end

function M.same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then
    if type(a) ~= "cdata" or type(b) ~= "cdata" or a == b then return a == b end
    return ffi.typeof(a) == ffi.typeof(b) and ffi.string(a, ffi.sizeof(a)) == ffi.string(b, ffi.sizeof(b))
  end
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

local NoteNames = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }
function M.note_name(n)
  return NoteNames[n % 12 + 1] .. (math.floor(n / 12) - 2)
end

-- n bytes from data (a uint8_t pointer or array) as hex, "90 3C 64", from
-- index first (default 0)
function M.hex(data, n, first)
  first = first or 0
  local t = {}
  for i = first, first + n - 1 do t[#t + 1] = ("%02X"):format(data[i]) end
  return table.concat(t, " ")
end

function M.round(v)
  return math.floor(v + 0.5)
end

function M.is_list(t)
  local n = #t
  for k in pairs(t) do
    if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then return false end
  end
  return true
end

function M.wrap(text, width)
  local out, line = {}, ""
  for word in text:gmatch("%S+") do
    while #word > width do                      -- (a word wider than the line)
      if #line > 0 then out[#out + 1] = line; line = "" end
      out[#out + 1] = word:sub(1, width)
      word = word:sub(width + 1)
    end
    if #line == 0 then line = word
    elseif #line + 1 + #word <= width then line = line .. " " .. word
    else out[#out + 1] = line; line = word end
  end
  if #line > 0 or #out == 0 then out[#out + 1] = line end
  return out
end

function M.error_text(err)
  local shown, text = pcall(tostring, err)
  return shown and type(text) == "string" and text or "(an error that cannot be shown)"
end

local Digits = { "%.14g", "%.15g", "%.16g" }
function M.number_text(v)
  if v % 1 == 0 and v > -2^53 and v < 2^53 then return ("%d"):format(v) end
  for _, f in ipairs(Digits) do
    local s = f:format(v)
    if tonumber(s) == v then return s end
  end
  return ("%.17g"):format(v)
end

-- md_log, or print where there is no native (the host's checks)
local md_log
local function write(severity, text)
  if md_log == nil then
    local ok, native = pcall(require, "native")
    md_log = ok and type(native) == "table" and native.md_log or false
  end
  if md_log then md_log(severity, text) else print(text) end
end

function M.heap_kb()
  local ok, native = pcall(require, "native")
  if ok and type(native) == "table" and native.md_heap_free then return native.md_heap_free() end
end

function M.logger(prefix)
  prefix = prefix and prefix .. ": " or ""
  return setmetatable({
    error = function(fmt, ...) write(1, prefix .. fmt:format(...)) end,
    warn = function(fmt, ...) write(2, prefix .. fmt:format(...)) end,
  }, { __call = function(_, fmt, ...) print(prefix .. fmt:format(...)) end })
end

-- FNV-1a of n bytes (signed 32 bits)
function M.fnv1a(p, n)
  local h = bit.tobit(2166136261)
  for i = 0, n - 1 do
    h = bit.bxor(h, p[i])
    h = bit.tobit(bit.tobit(h * 403) + bit.lshift(h, 24))
  end
  return h
end

function M.unstack(node, owner)
  if node == nil then return nil end
  local rest = M.unstack(node.replaced, owner)
  if node.owner ~= nil and node.owner == owner then return rest end
  node.replaced = rest
  return node
end

return M
