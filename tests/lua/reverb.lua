-- Test of the reverb's controls (synth.reverb_type, synth.reverb,
-- synth.dattorro, fx.configure, the reverb settings) and of the reverb's
-- parameters as Dattorro's reverb maps them. Run with the console command
-- "test reverb". The sound itself is tested on the host
-- (tests/host/reverb/). Each check logs a line only if it fails; the hash
-- covers every check's name and result. Leaves the reverb as it was.

local ffi = require "ffi"
local N = require "native"
local S = require "synth"
local fx = require "fx"
local config = require "config"
local hash = require "tests.hash"

local M = {}
local buf = ffi.new("char[512]")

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
	local names = {}
	for _, p in ipairs(fx.by_name.dattorro.params) do names[#names + 1] = p.name end
	local saved = {}
	for _, name in ipairs(names) do saved[name] = S.dattorro(name) end

	-- The type
	check("default type", type0, "plate")
	check("switch", S.reverb_type("dattorro"), "plate")
	check("switched", S.reverb_type(), "dattorro")
	check("bad name only reads", S.reverb_type("spring"), "dattorro")
	check("by number", fx.get("reverb", "type"), 1)

	-- Dattorro's own: those the reverb's settings set are not among them
	check("own", table.concat(names, " "), "predelay input_diffusion_1 input_diffusion_2 modulation modulation_rate size")
	check("predelay", f3(S.dattorro("predelay")), "0.000")
	check("size", f3(S.dattorro("size")), "1.000")
	check("modulation", f3(S.dattorro("modulation")), "1.000")
	check("rate", f3(S.dattorro("modulation_rate")), "1.000")
	check("input diffusion 1", f3(S.dattorro("input_diffusion_1")), "0.750")
	check("input diffusion 2", f3(S.dattorro("input_diffusion_2")), "0.625")
	check("hidden", S.dattorro("decay"), nil)
	check("unknown", S.dattorro("loudness"), nil)
	check("unknown set", S.dattorro("loudness", 1), nil)

	-- Clamped; NAN ignored
	check("size high", f3(S.dattorro("size", 5)), "2.000")
	check("size low", f3(S.dattorro("size", 0)), "0.250")
	check("nan", f3(S.dattorro("size", 0 / 0)), "0.250")
	check("predelay high", f3(S.dattorro("predelay", 1e6)), "500.000")

	-- The reverb's settings (0..1) set Dattorro's hidden ones: from the
	-- engine's state (in thousandths, in CDattorroReverb::TParameter order)
	local Hidden = { bandwidth = 2, damping = 3, decay = 4, decay_diffusion_1 = 5, decay_diffusion_2 = 6 }
	local function hidden(name)
		N.test.md_test_engine(-1, buf, 512)
		local d = ffi.string(buf):match(" dattorro ([%-%d ]+)")
		local v = {}
		for n in (d or ""):gmatch("%-?%d+") do v[#v + 1] = tonumber(n) end
		return v[Hidden[name]]
	end
	S.reverb("size", 0)
	check("size 0: decay", hidden("decay"), 250)
	S.reverb("size", 1)
	check("size 1: decay", hidden("decay"), 950)
	check("decay diffusion 2 follows the decay", hidden("decay_diffusion_2"), -1000)
	S.reverb("high_damp", 0)
	check("high damp 0: damping", hidden("damping"), 20000000)
	S.reverb("high_damp", 1)
	check("high damp 1: damping", hidden("damping"), 500000)
	S.reverb("low_pass", 1)
	check("low pass 1: bandwidth", hidden("bandwidth"), 20000000)
	S.reverb("diffusion", 0)
	check("diffusion 0", hidden("decay_diffusion_1"), 200)
	S.reverb("diffusion", 1)
	check("diffusion 1", hidden("decay_diffusion_1"), 900)
	check("size clamped", S.reverb("size", 2), 1)
	check("enabled", S.reverb("enabled"), 1)
	check("enabled by bool", S.reverb("enabled", false), 0)
	check("enabled back", S.reverb("enabled", true), 1)

	-- The settings
	local c, w = config.resolve({ reverb = { type = "dattorro", size = 0.4, dattorro = { size = 1.5, predelay = 20 } } })
	check("settings warnings", #w, 0)
	fx.configure(c)
	check("settings type", S.reverb_type(), "dattorro")
	check("settings reverb size", f3(S.reverb("size")), "0.400")
	check("settings size", f3(S.dattorro("size")), "1.500")
	check("settings predelay", f3(S.dattorro("predelay")), "20.000")
	check("settings modulation", f3(S.dattorro("modulation")), "1.000")
	check("settings: decay", hidden("decay"), 530)
	local _, w2 = config.resolve({ reverb = { type = "spring", dattorro = { size = "big" } } })
	check("bad settings", table.concat(w2, "; "),
	      "reverb.type: \"spring\" is not one of plate, dattorro; reverb.dattorro.size: \"big\" is not a number from 0.25 to 2")
	local _, w3 = config.resolve({ reverb = { dattorro = { echo = 1 } } })
	check("unknown setting", table.concat(w3, "; "), "reverb.dattorro.echo: not a setting")

	-- Put back
	fx.configure(config.current or config.resolve({}))
	for _, name in ipairs(names) do S.dattorro(name, saved[name]) end
	S.reverb_type(type0)
	check("restored", S.reverb_type(), type0)

	log(("%d checks, %d failed"):format(count, failed))
	log("hash " .. h:hex())
	return failed == 0
end

return M
