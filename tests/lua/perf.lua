-- Test of lua/perf.lua. Run with the console command "test perf".
--
-- 1. Loading: every performance file on the SD card (SD:/performance.lua,
--    SD:/performance/*/*.lua, SD:/test/perf/*.lua) is loaded, and the
--    result and all its settings are dumped.
-- 2. Saving: each file that loads is serialized, for the active and the
--    maximum number of TGs.
-- 3. Listing: the banks and the performances in each bank.
--
-- The files are the ini test cases of tests/gen-perf-tests.py, converted
-- by tools/ini2lua.py. Until Step 11 the ini files were loaded and the
-- hash was the one frozen from CPerformanceConfig (phase B);
-- tests/host/perf-equiv.sh checks that the conversions give the same
-- settings as the old loader gave the ini files.
local native = require "native"
local perf = require "perf"
local lfs = require "lfs"
local hash = require "tests.hash"

local M = {}


local function u32(n) return n % 4294967296 end

-- Every setting, as CPerformanceConfig::Dump wrote them
local function dump(p, tg_count)
	local out = {}
	for t = 0, tg_count - 1 do
		local tg = p.tg[t]
		for _, s in ipairs(perf.tg_schema) do
			local name, kind = perf.IniNames[s[1]], s[2]
			local v = perf.memory(kind, perf.lookup(tg, s[1]))
			if s[5] then	-- optional: newer than CPerformanceConfig
				v = nil
			elseif kind == "string" then
				v = v
			elseif kind == "bool" then
				v = v and "1" or "0"
			elseif kind == "signed" then
				v = ("%d"):format(v)
			else
				v = ("%d"):format(u32(v))
			end
			if v then out[#out + 1] = ("%s%d=%s\n"):format(name, t + 1, v) end
		end
	end
	-- the globals of CPerformanceConfig: the compressor (each TG's now,
	-- TG 1's here) and the reverb (effects.reverb, 0..1 now; left out: the
	-- old default)
	local r = p.effects and p.effects.reverb or {}
	out[#out + 1] = ("CompressorEnable=%d\n"):format(p.tg[0].compressor and 1 or 0)
	out[#out + 1] = ("ReverbEnable=%d\n"):format(r.enabled == false and 0 or 1)
	for _, g in ipairs { { "Size", "size", 70 }, { "HighDamp", "high_damp", 50 },
			     { "LowDamp", "low_damp", 50 }, { "LowPass", "low_pass", 30 },
			     { "Diffusion", "diffusion", 65 }, { "Level", "level", 99 } } do
		local v = r[g[2]]
		out[#out + 1] = ("Reverb%s=%d\n"):format(g[1], v and math.floor(v * 99 + 0.5) or g[3])
	end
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

	-- Init selects bank 0, which lists its performances only if it exists
	local init = { names = {}, last = 0 }
	if banks and banks.names[0] then
		init = perf.list_performances(banks, 0)
	end
	local function names(perfs, prefix)
		for id = 0, perf.PerBank - 1 do
			local name = perfs.names[id]
			if name and name ~= "" then
				out[#out + 1] = prefix .. id .. " " .. name .. "\n"
			end
		end
	end
	names(init, "init ")
	out[#out + 1] = ("init last=%d\n"):format(init.last)

	if banks then
		for b = 0, perf.Banks - 1 do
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
