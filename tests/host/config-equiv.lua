-- See config-equiv.sh. Arguments: the repository, the work directory
local repo, work = arg[1], arg[2]

-- The old loader and its parser
package.path = work .. "/old/?.lua"
local old = require "config"
local properties = require "properties"
local old_settings = {}
for _, s in ipairs(old.settings) do old_settings[s[1]] = s end
package.loaded.config, package.loaded.properties = nil, nil

-- The new one
package.path = repo .. "/src/lua/?.lua"
local new = require "config"
local new_print = print
print = function() end		-- the loaders' log lines

local platforms = {
	{ MinToneGenerators = 8, AllToneGenerators = 16, DefToneGenerators = 16,
	  MaxNotes = 32, DefaultNotes = 24, MultiCore = true },
	{ MinToneGenerators = 8, AllToneGenerators = 8, DefToneGenerators = 8,
	  MaxNotes = 16, DefaultNotes = 16, MultiCore = false },
}

local function text(v)
	if type(v) == "table" then return table.concat(v, ".") end
	return tostring(v)
end

local files = {}
for name in io.popen("cd " .. work .. "/ini && ls *.ini hw/*.ini"):lines() do
	files[#files + 1] = name:match("^(.*)%.ini$")
end

-- Settings a hardware override sets that the old customize.sh dropped
local dropped = {}
for line in io.popen("cd " .. work .. "/hwold/hwconfig && grep -H -o '^[A-Za-z0-9]*=' *.override"):lines() do
	local file, key = line:match("^(.-)%.override:(%w+)=$")
	local name = "hw/minidexed_" .. file
	local f = io.open(work .. "/ini/" .. name .. ".ini", "rb")
	local text = f:read("*a")
	f:close()
	if not text:find("\n" .. key .. "=") then
		dropped[name] = dropped[name] or {}
		dropped[name][key] = true
		dropped[name][key .. "In"], dropped[name][key .. "Out"] = true, true
	end
end
local fixed = 0
-- Settings added after the old loader (the new schema's that it lacks):
-- the new loader must give the file's value, or the default
local added = {}
local renamed_to = { LuaLateNote = true }
for _, e in ipairs(new.schema) do
	if not old_settings[e[2]] and not renamed_to[e[2]] then added[e[2]] = e[4] end
end
local new_count = 0

local failed, same, allowed = 0, 0, 0
-- settings since renamed (tools/ini2lua.py RENAMED): old name, new name
local renamed = { LuaWatchdogTakeover = "LuaLateNote" }
local new_name = {}
for old_name, nn in pairs(renamed) do new_name[nn] = old_name end
for _, pf in ipairs(platforms) do
	for _, f in ipairs(files) do
		local ini = work .. "/ini/" .. f .. ".ini"
		local o = old.load(ini, pf)
		local n = new.load(work .. "/lua/" .. f .. ".lua", pf)
		-- (ToneGenerators and Polyphony are checked against the Pi, which
		-- the porting script cannot know: the default, as before)
		local warnings = {}
		for _, w in ipairs(new.warnings) do
			if not w:match("^engine%.") then warnings[#warnings + 1] = w end
		end
		if new.error or #warnings > 0 then
			new_print(("%s: the conversion gives %s"):format(f,
				new.error or table.concat(warnings, "; ")))
			failed = failed + 1
		end
		local raw = properties.load(ini).props
		local keys = {}
		for k in pairs(o) do keys[k] = true end
		for k in pairs(n) do keys[new_name[k] or k] = true end
		for k in pairs(keys) do
			local want, got = o[k], n[renamed[k] or k]
			local why = nil
			local s = old_settings[k]
			if raw[k] == "" and (k == "Polyphony" or k == "ChunkSize"
			   or (s and (s[2] == "number" or s[2] == "bool"))) then
				why = "empty: not set"
				if s then want = s[3]; if s[2] == "bool" then want = want ~= 0 end end
			end
			if k == "MIDIButtonNotes" then want = want ~= 0 end
			local added_want = added[k]
			local r = tonumber(raw[k])
			if r and type(added_want) == "boolean" then added_want = r ~= 0
			elseif r and type(added_want) == "number" then added_want = r end	-- else: the default
			if o[k] == nil and added_want ~= nil and text(got) == text(added_want) then
				new_count = new_count + 1
			elseif text(want) ~= text(got) and dropped[f] and dropped[f][k] then
				fixed = fixed + 1
				new_print(("%s: %s: old %s, now %s (the override's value)"):format(f, k, text(want), text(got)))
			elseif text(want) ~= text(got) then
				if why and (k == "Polyphony" or k == "ChunkSize") then
					allowed = allowed + 1
				else
					failed = failed + 1
					new_print(("%s: %s: old %s, new %s"):format(f, k, text(o[k]), text(got)))
				end
			elseif why and text(o[k]) ~= text(got) then
				allowed = allowed + 1
			else
				same = same + 1
			end
		end
	end
end
new_print(("%d files x %d platforms: %d settings the same, %d changed as intended (empty numbers), %d override values applied, %d new settings as expected, %d different")
	:format(#files, #platforms, same, allowed, fixed, new_count, failed))
os.exit(failed == 0 and 0 or 1)
