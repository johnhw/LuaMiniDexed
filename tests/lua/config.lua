-- Test of lua/config.lua. Run with the console command "test config".
--
-- Loads SD:/minidexed.lua and every SD:/test/config/*.lua and says each setting that is not as with no
-- file at all: that text is what is frozen, so a new setting changes nothing here. The test cases are the minidexed.ini cases of
-- tests/gen-config-tests.py (syntax errors, long lines, binary data, IP
-- addresses, ...), converted by tools/ini2lua.py. Until Step 11 the ini
-- files were loaded and the hash was the one frozen from the C++ loader
-- (CConfig, Step 2); tests/host/ini2lua.sh checks the conversions.

local config = require "config"
local lfs = require "lfs"

local M = {}

-- A value as text: an IP address a.b.c.d, a table { k=v, ... } by key
local function text(v)
  if type(v) ~= "table" then return tostring(v) end
  if type(v[1]) == "number" then return table.concat(v, ".") end
  local keys, out = {}, {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  for _, k in ipairs(keys) do out[#out + 1] = tostring(k) .. "=" .. text(v[k]) end
  return "{" .. table.concat(out, ",") .. "}"
end

-- What c has that is not as in base, a line each, by path
local function differing(c, base, log, path)
  local keys = {}
  for k in pairs(c) do keys[#keys + 1] = k end
  for k in pairs(base) do if c[k] == nil then keys[#keys + 1] = k end end
  table.sort(keys)
  for _, k in ipairs(keys) do
    local v, b = c[k], base[k]
    if type(v) == "table" and type(b) == "table" and v[1] == nil and b[1] == nil then
      differing(v, b, log, path .. k .. ".")
    elseif text(v) ~= text(b) then
      log(("= %s%s = %s"):format(path, k, (text(v):gsub("[%z\1-\31\127-\255]", "?"))))
    end
  end
end

function M.run(log)
  local files = { "SD:/minidexed.lua" }
  local names = {}
  for name, attrs in lfs.entries("SD:/test/config") do
    if attrs.mode == "file" and name:match("%.lua$") then names[#names + 1] = name end
  end
  table.sort(names)
  for _, n in ipairs(names) do files[#files + 1] = "SD:/test/config/" .. n end

  local defaults = config.resolve({})
  for _, path in ipairs(files) do
    local c, err = config.load(path)
    log(("= %s: %s"):format(path, err and "error" or "ok"))
    differing(c, defaults, log, "")
  end
  log(("%d files"):format(#files))
  return true
end

return M
