-- See config-defaults.sh. Arguments: the repository, C++'s defaults (a Lua
-- file: { { path, value }, ... })
local repo, cpp_file = arg[1], arg[2]
package.path = repo .. "/src/lua/?.lua"
local config = require "config"

-- A Pi 4 (config.h: the platform C++ gives config.load)
local Pi4 = { MinToneGenerators = 8, AllToneGenerators = 32, DefToneGenerators = 8,
	      MaxNotes = 32, DefaultNotes = 32, MultiCore = true }
local resolved = config.resolve({}, Pi4)

local function lookup(t, path)
	for part in path:gmatch("[^.]+") do
		if type(t) ~= "table" then return nil end
		t = t[part]
	end
	return t
end

local failed, n = 0, 0
for _, row in ipairs(dofile(cpp_file)) do
	local path, want = row[1], row[2]
	local got = lookup(resolved, path)
	n = n + 1
	-- nil is none: C++'s 0 (a pin, an address) or SPI_INACTIVE (255)
	if got == nil and (want == 0 or (path == "spi.bus" and want == 255)) then got = want end
	if got ~= want then
		failed = failed + 1
		print(("%s: C++ %s, config.lua %s"):format(path, tostring(want), tostring(got)))
	end
end
print(("config defaults: %d settings, %d differ"):format(n, failed))
os.exit(failed == 0 and 0 or 1)
