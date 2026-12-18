-- Test of lua/perffile.lua. Run with the console command "test perffile".
--
-- 1. Loading: every performance file on the SD card (SD:/performance.lua,
--    SD:/performance/*/*.lua, SD:/test/perf/*.lua) is loaded, and the
--    result and all its settings are dumped.
-- 2. Saving: each file that loads is serialized, for the active and the
--    maximum number of TGs.
-- 3. Listing: the banks and the performances in each bank.
--
-- The files are the ini test cases of tests/gen-perf-tests.py, converted
-- by tools/ini2lua.py; tests/host/perf-equiv.sh checks that the
-- conversions give the settings the old loader gave the ini files.
local native = require "native"
local perf = require "perffile"
local lfs = require "lfs"
local hash = require "tests.hash"

local M = {}


local function u32(n) return n % 4294967296 end

-- Every setting, one line each ("volume1=100")
local datafile = require "datafile"
local function dump(p, tg_count)
  local out = {}
  for t = 1, tg_count do
    for _, s in ipairs(perf.tg_schema) do
      local v = perf.lookup(p.tg[t], s[1])
      out[#out + 1] = ("%s%d=%s\n"):format(s[1], t,
        type(v) == "table" and datafile.serialize(v) or datafile.value_text(v))
    end
  end
  if p.effects then out[#out + 1] = "effects=" .. datafile.serialize(p.effects) .. "\n" end
  return table.concat(out)
end

local function performance_files()
  local files = { perf.DefaultFile }
  local function add_dir(dir)
    if lfs.attributes(dir, "mode") ~= "directory" then return end
    local names = {}
    for name, attrs in lfs.entries(dir) do
      if attrs.mode == "file" and name:lower():match("%.lua$") then
        names[#names + 1] = dir .. "/" .. name
      elseif attrs.mode == "directory" then
        add_dir(dir .. "/" .. name)
      end
    end
    table.sort(names)
    for _, n in ipairs(names) do files[#files + 1] = n end
  end
  add_dir(perf.Dir)
  add_dir("SD:/test/perf")
  return files
end

-- The banks and their performances, as md_test_perf_list listed them
local function list_dump()
  local banks = perf.list_banks()
  local out = {}
  local count, last = 0, 0
  if banks then count, last = banks.count, banks.last end
  out[#out + 1] = ("banks dir=%d count=%d last=%d\n"):format(banks and 1 or 0, count, last)

  -- Init selects bank 1, which lists its performances only if it exists
  local init = { names = {}, last = 0 }
  if banks and banks.names[1] then
    init = perf.list_performances(banks, 1)
  end
  local function names(perfs, prefix)
    for id = 1, perf.PerBank do
      local name = perfs.names[id]
      if name and name ~= "" then
        out[#out + 1] = prefix .. id .. " " .. name .. "\n"
      end
    end
  end
  names(init, "init ")
  out[#out + 1] = ("init last=%d\n"):format(init.last)

  if banks then
    for b = 1, perf.Banks do
      if banks.names[b] then
        out[#out + 1] = ("bank %d %s\n"):format(b, banks.names[b])
        local perfs = perf.list_performances(banks, b)
        names(perfs, "perf " .. b .. " ")
        out[#out + 1] = ("last %d %d\n"):format(b, perfs.last)
      end
    end
  end
  return table.concat(out)
end

function M.run(log)
  local tg_max = native.md_tg_max()
  local tg_count = native.md_tg_count()
  local h = hash.new()

  -- 1. and 2.
  local files = performance_files()
  local loaded, saved = 0, 0
  for _, path in ipairs(files) do
    local p, has_channels = perf.load(path, tg_max)
    h:add(path):add(p and (has_channels and 1 or 0) or -1)
    if p then
      loaded = loaded + 1
      h:add(dump(p, tg_max))
      for _, n in ipairs { tg_count, tg_max } do
        h:add(perf.serialize(p, n))
        saved = saved + 1
        if n == tg_max then break end
      end
    end
  end
  log(("%d files, %d loaded, %d saved"):format(#files, loaded, saved))

  -- 3.
  local list = list_dump()
  local _, lines = list:gsub("\n", "")
  h:add(list)
  log(("listing: %d lines"):format(lines))

  log("hash " .. h:hex())
  return true
end

return M
