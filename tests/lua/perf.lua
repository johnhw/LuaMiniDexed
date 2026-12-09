-- Equivalence test for lua/perf.lua against CPerformanceConfig (phase B of
-- notes/lua-plan.md). Run with the console command "test perf".
--
-- 1. Loading: every performance file on the SD card (SD:/performance.ini,
--    SD:/performance/*/*.ini, SD:/test/perf/*.ini) is loaded by both; the
--    results and all settings must be the same.
-- 2. Saving: each file that loads is saved by both; the files must be the
--    same byte for byte, for the active and the maximum number of TGs.
-- 3. Listing: banks and the performances in each bank must be the same.

local ffi = require "ffi"
local native = require "native"
local perf = require "perf"
local lfs = require "lfs"

local M = {}

local BufferSize = 65536
local buffer = ffi.new("char[?]", BufferSize)
local OutFile = "SD:/test/perf-out.ini"

local function u32(n) return n % 4294967296 end

-- The same text as CPerformanceConfig::Dump
local function dump(p, tg_count)
	local out = {}
	for t = 0, tg_count - 1 do
		local tg = p.tg[t]
		for _, s in ipairs(perf.tg_settings) do
			local name, kind = s[1], s[3]
			local v = tg[name]
			if kind == "string" then
				v = v
			elseif kind == "bool" then
				v = v and "1" or "0"
			elseif kind == "signed" then
				v = ("%d"):format(v)
			else
				v = ("%d"):format(u32(v))
			end
			out[#out + 1] = ("%s%d=%s\n"):format(name, t + 1, v)
		end
	end
	for _, s in ipairs(perf.global_settings) do
		local v = p[s[1]]
		if s[3] == "bool" then v = v and 1 or 0 end
		out[#out + 1] = ("%s=%d\n"):format(s[1], u32(v))
	end
	return table.concat(out)
end

-- The first line that differs, for the log
local function first_difference(a, b)
	local la, lb = {}, {}
	for l in (a .. "\n"):gmatch("([^\n]*)\n") do la[#la + 1] = l end
	for l in (b .. "\n"):gmatch("([^\n]*)\n") do lb[#lb + 1] = l end
	for i = 1, math.max(#la, #lb) do
		if la[i] ~= lb[i] then
			return ("line %d: C++ '%s', Lua '%s'"):format(i, la[i] or "<end>", lb[i] or "<end>")
		end
	end
	return "same lines (line ends differ?)"
end

local function performance_files()
	local files = { perf.DefaultFile }
	local function add_dir(dir)
		if lfs.attributes(dir, "mode") ~= "directory" then return end
		local names = {}
		for name, attrs in lfs.entries(dir) do
			if attrs.mode == "file" and name:lower():match("%.ini$") then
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

local function read_file(path)
	local f = io.open(path, "rb")
	if not f then return nil end
	local s = f:read("*a")
	f:close()
	return s
end

-- The same text as md_test_perf_list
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
	local failed = 0

	-- 1. and 2.
	local files = performance_files()
	local loaded, load_ok, saved, save_ok = 0, 0, 0, 0
	for _, path in ipairs(files) do
		local cpp_result = native.md_test_perf_load(path, buffer, BufferSize)
		local cpp_dump = ffi.string(buffer)
		local p, has_channels = perf.load(path, tg_max)
		local lua_result = p and (has_channels and 1 or 0) or -1

		loaded = loaded + 1
		if cpp_result ~= lua_result then
			log(("%s: load result C++ %d, Lua %d"):format(path, cpp_result, lua_result))
		elseif p and dump(p, tg_max) ~= cpp_dump then
			log(("%s: settings differ, %s"):format(path, first_difference(cpp_dump, dump(p, tg_max))))
		else
			load_ok = load_ok + 1
		end

		if p then
			for _, n in ipairs { tg_count, tg_max } do
				saved = saved + 1
				os.remove(OutFile)
				native.md_test_perf_save(path, OutFile, n)
				local cpp_text = read_file(OutFile) or "<no file>"
				local lua_text = perf.serialize(p, n)
				if cpp_text == lua_text then
					save_ok = save_ok + 1
				else
					log(("%s: saved file differs (%d TGs), %s"):format(path, n,
						first_difference(cpp_text, lua_text)))
				end
				if n == tg_max then break end
			end
		end
	end
	os.remove(OutFile)
	log(("Performance loading: %d of %d files match"):format(load_ok, loaded))
	log(("Performance saving: %d of %d files match"):format(save_ok, saved))
	failed = failed + (loaded - load_ok) + (saved - save_ok)

	-- 3.
	local n = native.md_test_perf_list(tg_count, buffer, BufferSize)
	local cpp_list = ffi.string(buffer, n)
	local lua_list = list_dump()
	local _, lines = cpp_list:gsub("\n", "")
	if cpp_list == lua_list then
		log(("Performance listing: match (%d lines)"):format(lines))
	else
		log("Performance listing: differs, " .. first_difference(cpp_list, lua_list))
		failed = failed + 1
	end

	return failed == 0
end

return M
