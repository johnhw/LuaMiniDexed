-- Test of synth.set with values out of range or of the wrong type (a
-- script's, a performance file's). Run with the console command "test
-- synthset".
--
-- A value that is not a number is refused (nil, error); a number is kept
-- to the parameter's range, the channel's to 0-15, omni and off (C++
-- asserted on a channel out of range: the kernel stopped). TG 0's settings
-- are put back after.

local synth = require "synth"
local hash = require "tests.hash"

local M = {}

function M.run(log)
	local h = hash.new()
	local failed = 0
	local function check(cond, what)
		h:add(what .. (cond and " ok" or " FAILED"))
		if not cond then
			failed = failed + 1
			log("FAILED " .. what)
		end
	end

	local old = {}
	for _, name in ipairs { "channel", "volume", "pan", "cutoff" } do old[name] = synth.get(0, name) end
	local vol = synth.params.volume

	check(synth.set(0, "nonsense", 1) == false, "not a parameter: false")
	local ok, err = synth.set(0, "volume", "loud")
	check(ok == nil and type(err) == "string", "a string: refused")
	ok = synth.set(0, "volume", 0 / 0)
	check(ok == nil, "NaN: refused")
	check(synth.get(0, "volume") == old.volume, "refused: unchanged")
	synth.set(0, "volume", 1e30)
	check(synth.get(0, "volume") == vol.max, "huge: the maximum")
	synth.set(0, "volume", -1 / 0)
	check(synth.get(0, "volume") == vol.min, "minus infinity: the minimum")
	synth.set(0, "pan", true)
	check(synth.get(0, "pan") == 1, "true: 1")
	synth.set(0, "channel", 99)
	check(synth.channel(0) == require("channels").Disabled, "channel 99: off")
	synth.set(0, "channel", -5)
	check(synth.channel(0) == 0, "channel -5: 1")

	for name, v in pairs(old) do synth.set(0, name, v) end
	check(synth.get(0, "channel") == old.channel and synth.get(0, "volume") == old.volume, "put back")

	log(("%d failed checks"):format(failed))
	log("hash " .. h:hex())
	return failed == 0
end

return M
