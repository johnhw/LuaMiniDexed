-- Test of the reverb's controls (synth.reverb_type, synth.dattorro,
-- synth.set_reverb, the reverb settings) and of the performance's reverb
-- parameters as Dattorro's reverb maps them. Run with the console command
-- "test reverb". The sound itself is tested on the host
-- (tests/host/reverb/). Each check logs a line only if it fails; the hash
-- covers every check's name and result. Leaves the reverb as it was.

local S = require "synth"
local config = require "config"
local hash = require "tests.hash"

local M = {}

local function f3(v)		-- a float to compare
	return v and ("%.3f"):format(v)
end

function M.run(log)
	local h = hash.new()
	local count, failed = 0, 0
	local function check(name, got, want)
		count = count + 1
		if got ~= want then
			failed = failed + 1
			log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
		end
		h:add(name):add(tostring(got))
	end

	local type0 = S.reverb_type()
	local saved = {}
	for _, name in ipairs(S.DattorroParameters) do saved[name] = S.dattorro(name) end
	local globals = {}
	for _, g in ipairs { "ReverbSize", "ReverbHighDamp", "ReverbLowPass", "ReverbDiffusion" } do
		globals[g] = S.md_global_get(S.G[g])
	end

	-- The type
	check("default type", type0, "plate")
	check("switch", S.reverb_type("dattorro"), "plate")
	check("switched", S.reverb_type(), "dattorro")
	check("bad name only reads", S.reverb_type("spring"), "dattorro")
	check("back", S.reverb_type("plate"), "dattorro")

	-- The parameters' defaults (the settings' are the paper's)
	check("predelay", f3(S.dattorro("predelay")), "0.000")
	check("size", f3(S.dattorro("size")), "1.000")
	check("modulation", f3(S.dattorro("modulation")), "1.000")
	check("rate", f3(S.dattorro("modulation_rate")), "1.000")
	check("input diffusion 1", f3(S.dattorro("input_diffusion_1")), "0.750")
	check("input diffusion 2", f3(S.dattorro("input_diffusion_2")), "0.625")
	check("decay diffusion 2 follows the decay", f3(S.dattorro("decay_diffusion_2")), "-1.000")
	check("unknown", S.dattorro("loudness"), nil)
	check("unknown set", S.dattorro("loudness", 1), nil)

	-- Clamped; NAN ignored
	check("size high", f3(S.dattorro("size", 5)), "2.000")
	check("size low", f3(S.dattorro("size", 0)), "0.250")
	check("nan", f3(S.dattorro("size", 0 / 0)), "0.250")
	check("predelay high", f3(S.dattorro("predelay", 1e6)), "500.000")
	check("decay high", f3(S.dattorro("decay", 1)), "0.990")

	-- The performance's parameters (0-99) map onto Dattorro's
	S.md_global_set(S.G.ReverbSize, 0)
	check("size 0: decay", f3(S.dattorro("decay")), "0.250")
	S.md_global_set(S.G.ReverbSize, 99)
	check("size 99: decay", f3(S.dattorro("decay")), "0.950")
	S.md_global_set(S.G.ReverbHighDamp, 0)
	check("high damp 0: damping", f3(S.dattorro("damping")), "20000.000")
	S.md_global_set(S.G.ReverbHighDamp, 99)
	check("high damp 99: damping", f3(S.dattorro("damping")), "500.000")
	S.md_global_set(S.G.ReverbLowPass, 99)
	check("low pass 99: bandwidth", f3(S.dattorro("bandwidth")), "20000.000")
	S.md_global_set(S.G.ReverbDiffusion, 0)
	check("diffusion 0", f3(S.dattorro("decay_diffusion_1")), "0.200")
	S.md_global_set(S.G.ReverbDiffusion, 99)
	check("diffusion 99", f3(S.dattorro("decay_diffusion_1")), "0.900")

	-- The settings
	local c, w = config.resolve({ reverb = { type = "dattorro", dattorro = { size = 1.5, predelay = 20 } } })
	check("settings warnings", #w, 0)
	S.set_reverb(c.reverb)
	check("settings type", S.reverb_type(), "dattorro")
	check("settings size", f3(S.dattorro("size")), "1.500")
	check("settings predelay", f3(S.dattorro("predelay")), "20.000")
	check("settings modulation", f3(S.dattorro("modulation")), "1.000")
	check("settings decay diffusion 2", f3(S.dattorro("decay_diffusion_2")), "-1.000")
	local _, w2 = config.resolve({ reverb = { type = "spring", dattorro = { size = "big" } } })
	check("bad settings", table.concat(w2, "; "),
	      "reverb.type: \"spring\" is not plate or dattorro; reverb.dattorro.size: \"big\" is not a number")
	local _, w3 = config.resolve({ reverb = { dattorro = { echo = 1 } } })
	check("unknown setting", table.concat(w3, "; "), "reverb.dattorro.echo: not a setting")

	-- Put back
	S.set_reverb(config.resolve({}).reverb)
	for _, name in ipairs(S.DattorroParameters) do S.dattorro(name, saved[name]) end
	for g, v in pairs(globals) do S.md_global_set(S.G[g], v) end
	S.reverb_type(type0)
	check("restored", S.reverb_type(), type0)

	log(("%d checks, %d failed"):format(count, failed))
	log("hash " .. h:hex())
	return failed == 0
end

return M
