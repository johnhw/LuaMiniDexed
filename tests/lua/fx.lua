-- Test of the effects by name (lua/fx.lua, core/effects.h): the settings
-- rows against C++'s tables, values (clamped, choices, switches), the
-- route, a performance's overrides, curve targets and the menus' steps.
-- Run with the console command "test fx". Each check logs a line only if
-- it fails; the hash covers every check's name and result. Leaves the
-- effects as the settings have them, in the default route.

local S = require "synth"
local fx = require "fx"
local config = require "config"
local curves = require "curves"
local menu = require "menu"
local hash = require "tests.hash"

local M = {}

local function f3(v)		-- a float to compare
	return v and ("%.3f"):format(v)
end

local function route_text(r)
	local t = {}
	for _, s in ipairs(r) do t[#t + 1] = table.concat(s, ">") end
	return table.concat(t, " ")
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

	-- The effects and their parameters, from C++
	local names = {}
	for _, e in ipairs(fx.effects) do names[#names + 1] = e.name .. "(" .. e.section .. ")" end
	check("effects", table.concat(names, " "),
	      "reverb(reverb) dattorro(reverb.dattorro) delay(delay) chorus(chorus) eq(eq)")
	check("buses", table.concat({ fx.bus_names[0], fx.bus_names[1], fx.bus_names[2] }, " "),
	      "main reverb delay")
	local _, rate = fx.find("chorus", "rate")
	check("chorus rate", ("%s %s %s %s %s log=%s"):format(rate.min, rate.max, rate.default,
		rate.step, rate.unit, tostring(rate.log)), "0.05 5 0.6 1.06 Hz log=true")
	local _, rtype = fx.find("reverb", "type")
	check("reverb type choices", table.concat(rtype.choices, ","), "plate,dattorro")
	local _, enabled = fx.find("delay", "enabled")
	check("enabled is a switch", enabled.switch, true)
	check("dattorro has no enabled", fx.find("dattorro", "enabled") and select(2, fx.find("dattorro", "enabled")), nil)

	-- The settings rows (lua/config.lua) mirror the tables: each
	-- parameter has one, of its kind, with its default
	local rows = {}
	for _, r in ipairs(config.schema) do rows[r[1]] = r end
	local bad = {}
	for _, e in ipairs(fx.effects) do
		for _, p in ipairs(e.params) do
			local path = e.section .. "." .. p.name
			local r = rows[path]
			local kind = p.switch and "bool" or p.choices and "reverb" or "real"
			local default = fx.to_file(p, p.default)
			if not r then
				bad[#bad + 1] = path .. ": no row"
			elseif r[2] ~= kind then
				bad[#bad + 1] = path .. ": kind " .. r[2]
			elseif type(default) == "number" and math.abs(r[3] - default) > 1e-6
			       or type(default) ~= "number" and r[3] ~= default then
				bad[#bad + 1] = path .. ": default " .. tostring(r[3]) .. ", C++ " .. tostring(default)
			end
			rows[path] = nil
		end
	end
	for path in pairs(rows) do
		local section = path:match("^(.*)%.[%w_]+$")
		for _, e in ipairs(fx.effects) do
			if e.section == section then bad[#bad + 1] = path .. ": not a parameter" end
		end
	end
	table.sort(bad)
	check("settings rows", table.concat(bad, "; "), "")

	-- Values: clamped, NAN and bad names ignored, choices by name or
	-- number, switches by bool
	check("set", f3(fx.set("delay", "feedback", 0.25)), "0.250")
	check("get", f3(fx.get("delay", "feedback")), "0.250")
	check("clamped", f3(fx.set("delay", "feedback", 3)), "0.950")
	check("nan", f3(fx.set("delay", "feedback", 0 / 0)), "0.950")
	check("unknown", fx.set("delay", "echo", 1), nil)
	check("unknown effect", fx.get("flanger", "rate"), nil)
	check("choice by name", fx.set("reverb", "type", "Dattorro"), 1)
	check("choice value", fx.value("reverb", "type"), "dattorro")
	check("choice by number", fx.set("reverb", "type", 0.2), 0)
	check("bad choice", fx.set("reverb", "type", "spring"), 0)
	check("switch off", fx.set("chorus", "enabled", false), 0)
	check("switch value", fx.value("chorus", "enabled"), false)
	check("switch on", fx.set("chorus", "enabled", 1), 1)

	-- The route
	check("default route", route_text(fx.route()), route_text(fx.DefaultRoute))
	check("route set", fx.route { { "eq", "main", "main" }, { "reverb", "delay", "main" },
				      { "delay", "reverb", "reverb" } }, true)
	check("route now", route_text(fx.route()), "eq>main>main reverb>delay>main delay>reverb>reverb")
	check("empty route", fx.route {}, true)
	check("empty route now", route_text(fx.route()), "")
	check("insert to another bus", fx.route { { "chorus", "main", "reverb" } }, nil)
	check("twice", fx.route { { "delay", "delay", "main" }, { "delay", "main", "main" } }, nil)
	check("dattorro", fx.route { { "dattorro", "reverb", "main" } }, nil)
	check("bad bus", fx.route { { "delay", "aux", "main" } }, nil)
	check("too long", fx.route { {}, {}, {}, {}, {}, {}, {}, {}, {} }, nil)
	check("unchanged", route_text(fx.route()), "")
	check("default again", fx.route(fx.DefaultRoute), true)

	-- A performance's overrides: the settings, with its values
	local cfg = config.current or config.resolve({})
	fx.configure(cfg)
	check("no overrides", fx.overrides(), nil)
	local warnings = fx.apply { delay = { level = 0.3, levle = 1 }, reverb = { size = "big", dattorro = { predelay = 20 } },
				   flanger = {} }
	check("applied", f3(fx.get("delay", "level")), "0.300")
	check("applied dattorro", f3(fx.get("dattorro", "predelay")), "20.000")
	check("apply warnings", table.concat(warnings, " "), "delay.levle flanger reverb.size")
	local o = fx.overrides()
	check("overrides", o and f3(o.delay.level) .. " " .. f3(o.reverb.dattorro.predelay) .. " "
	      .. tostring(o.reverb.size), "0.300 20.000 nil")
	fx.apply(nil)
	check("back to the settings", f3(fx.get("delay", "level")), f3(fx.setting("delay", "level")))
	check("none again", fx.overrides(), nil)

	-- Curve targets: an effect parameter by its path, in its units
	fx.set("eq", "low_gain", 4.5)
	check("curve setting", f3(curves.setting("eq.low_gain")), "4.500")
	check("curve applied", f3(curves.applied("eq.low_gain")), "4.500")
	check("curve: reverb level", f3(curves.setting("reverb.level")), f3(curves.setting("reverb_level")))
	check("curve: unknown", curves.play { target = "eq.mid9_gain", points = { { 0, 1 } } }, nil)
	check("delay send target", curves.Targets.delay_send, 10)
	fx.set("eq", "low_gain", fx.setting("eq", "low_gain"))

	-- TG parameters: the delay send and the compressor
	check("delay send param", S.params.delay_send and S.params.delay_send.max, 99)
	check("compressor param", S.params.compressor and S.params.compressor.default, 1)

	-- The menus' steps and text
	local _, gain = fx.find("eq", "low_gain")
	check("text dB", menu.fx_text(gain, -3), "-3 dB")
	check("text half dB", menu.fx_text(gain, 2.5), "2.5 dB")
	check("step dB", menu.fx_step(gain, 2.5, true), 3)
	check("step dB off grid", menu.fx_step(gain, 2.3, false), 2)
	check("step clamped", menu.fx_step(gain, 18, true), 18)
	local _, freq = fx.find("eq", "low_freq")
	check("log step up", menu.fx_step(freq, 100, true), 106)
	check("log step down", menu.fx_step(freq, 100, false), 94.3)
	check("log text", menu.fx_text(freq, 5040), "5040 Hz")
	check("log text small", menu.fx_text(rate, 0.6), "0.6 Hz")
	check("choice text", menu.fx_text(rtype, 1), "Dattorro")
	check("switch text", menu.fx_text(enabled, 1), "On")
	local _, level = fx.find("delay", "level")
	check("level text", menu.fx_text(level, 0.35), "0.35")
	check("label", menu.fx_label("mid1_q") .. "/" .. menu.fx_label("eq"), "Mid1 Q/EQ")

	-- Put back
	fx.configure(cfg)
	fx.route(fx.DefaultRoute)
	check("restored", fx.overrides(), nil)

	log(("%d checks, %d failed"):format(count, failed))
	log("hash " .. h:hex())
	return failed == 0
end

return M
