-- See perf-equiv.sh. Arguments: the repository, the work directory
local repo, work = arg[1], arg[2]
package.preload.lfs = function() return {} end

-- The old loader and its parser
package.path = work .. "/old/?.lua"
local old = require "perf"
local properties = require "properties"
package.loaded.perf, package.loaded.properties = nil, nil

-- The new one
package.path = repo .. "/src/lua/?.lua"
local new = require "perf"
local datafile = require "datafile"

local TGs = 16
local kinds = {}
local paths = {}		-- [old name] = the new path
for _, s in ipairs(new.tg_schema) do
	local name = new.IniNames[s[1]]
	if name then kinds[name], paths[name] = { s[1], name, s[2] }, s[1] end
end
-- A TG's setting in the new form, as the old loader had it in memory
local function new_value(tg, name)
	return new.memory(kinds[name][3], new.lookup(tg, paths[name]))
end
for _, s in ipairs(old.global_settings) do kinds[s[1]] = s end

-- The old globals from the new form: the compressor is each TG's (TG 1's
-- here), the reverb's are 0..1 in effects.reverb (left out: the old default)
local Reverb = {
	ReverbSize = { "size", 70 }, ReverbHighDamp = { "high_damp", 50 },
	ReverbLowDamp = { "low_damp", 50 }, ReverbLowPass = { "low_pass", 30 },
	ReverbDiffusion = { "diffusion", 65 }, ReverbLevel = { "level", 99 },
}
local function legacy(p, name)
	local r = p.effects and p.effects.reverb or {}
	if name == "CompressorEnable" then return p.tg[0].compressor end
	if name == "ReverbEnable" then return r.enabled ~= false end
	local g = Reverb[name]
	local v = r[g[1]]
	return v and math.floor(v * 99 + 0.5) or g[2]
end

local files, failed, same, allowed, skipped, serialized = 0, 0, 0, 0, 0, 0
for ini in io.lines(work .. "/list") do
	files = files + 1
	local lua = ini:gsub("%.[iI][nN][iI]$", ".lua")
	local po, hco = old.load(ini, TGs)
	local text = datafile.read(lua)
	if not po then
		-- the old version did not load it: no conversion either
		if text then
			failed = failed + 1
			print(("%s: not loaded before, but converted"):format(ini))
		else
			skipped = skipped + 1
		end
	elseif not text then
		failed = failed + 1
		print(("%s: loaded before, but not converted"):format(ini))
	else
		local pn, hcn = new.load(lua, TGs)
		local raw = properties.load(ini).props
		if hco ~= hcn then
			failed = failed + 1
			print(("%s: has_channels old %s, new %s"):format(ini, tostring(hco), tostring(hcn)))
		end
		local function compare(name, key, want, got)
			local s = kinds[name]
			if want == got then
				same = same + 1
			elseif raw[key] == "" and s[3] ~= "string" then
				allowed = allowed + 1	-- empty: the default
			else
				failed = failed + 1
				print(("%s: %s: old %s, new %s"):format(ini, key, tostring(want), tostring(got)))
			end
		end
		for t = 0, TGs - 1 do
			for name in pairs(po.tg[t]) do
				compare(name, name .. (t + 1), po.tg[t][name], new_value(pn.tg[t], name))
			end
		end
		for _, s in ipairs(old.global_settings) do
			compare(s[1], s[1], po[s[1]], legacy(pn, s[1]))
		end

		-- The conversion is what MiniDexed would write
		local root = new.run(text, lua)
		local body = text:match("^(.-\n}\n)")
		if new.serialize(pn, #root.tg) ~= body then
			failed = failed + 1
			print(("%s: not as perf.serialize writes it"):format(lua))
		else
			serialized = serialized + 1
		end
	end
end
print(("%d files: %d settings the same, %d changed as intended (empty numbers), %d different; %d not loaded before (nor converted); %d written as perf.serialize does")
	:format(files, same, allowed, failed, skipped, serialized))
os.exit(failed == 0 and 0 or 1)
