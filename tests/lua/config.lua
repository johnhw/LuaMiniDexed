-- Test of lua/config.lua. Run with the console command "test config".
--
-- Loads SD:/minidexed.lua and every SD:/test/config/*.lua and dumps every
-- resolved setting. The test cases are the minidexed.ini cases of
-- tests/gen-config-tests.py (syntax errors, long lines, binary data, IP
-- addresses, ...), converted by tools/ini2lua.py. Until Step 11 the ini
-- files were loaded and the hash was the one frozen from the C++ loader
-- (CConfig, Step 2); tests/host/config-equiv.sh checks that the conversions
-- give the same settings as the old loader gave the ini files.

local config = require "config"
local lfs = require "lfs"
local hash = require "tests.hash"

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

local function dump(c)
  local keys = {}
  for k in pairs(c) do keys[#keys + 1] = k end
  table.sort(keys)
  local out = {}
  for _, k in ipairs(keys) do
    local v = c[k]
    v = text(v)
    out[#out + 1] = k .. "=" .. tostring(v)
  end
  return table.concat(out, "\n")
end

function M.run(log)
  local files = { "SD:/minidexed.lua" }
  local names = {}
  for name, attrs in lfs.entries("SD:/test/config") do
    if attrs.mode == "file" and name:match("%.lua$") then names[#names + 1] = name end
  end
  table.sort(names)
  for _, n in ipairs(names) do files[#files + 1] = "SD:/test/config/" .. n end

  local h = hash.new()
  for _, path in ipairs(files) do
    local c, err = config.load(path)
    h:add(path):add(dump(c)):add(err and "error" or "ok")
  end
  log(("%d files"):format(#files))
  log("hash " .. h:hex())
  return true
end

return M
