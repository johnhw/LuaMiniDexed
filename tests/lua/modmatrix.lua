-- Test of modmatrix.lua. Run with the console command "test modmatrix".
--
-- Routes from a controller (through the MIDI hooks), an LFO and the notes
-- to per-TG and global targets: each target's value is its setting plus
-- the routes' sum, kept to its range; a channel filter; bad routes and
-- LFOs refused with warnings; a script's routes going with it; the
-- performance's matrix kept apart from the scripts', and through a
-- performance file and back; System Reset clearing it, the curves given
-- back. The updates are run with a time of the test's (modmatrix.run).
-- Scripts' sources: by name and as a function, one named before it is
-- made, one that fails or gives no number turned off while the others go
-- on, and going with their script. The smooth LFO: in range, moving, and
-- without jumps.

local modmatrix = require "modmatrix"
local curves = require "curves"
local midi = require "midi"
local hooks = require "hooks"
local perf = require "perf"
local hash = require "tests.hash"

local M = {}

function M.run(log)
	local h = hash.new()
	local failed = 0
	local function check(cond, what)
		h:add(what .. "=" .. tostring(cond and true or false))
		if not cond then
			failed = failed + 1
			log("FAILED " .. what)
		end
	end
	local function near(a, b) return a and b and math.abs(a - b) < 1e-4 end
	local now = 1e9
	local function run(ms)
		now = now + (ms or 10) * 1000
		modmatrix.run(now)
	end
	local function value(name, tg)
		for _, t in ipairs(modmatrix.targets()) do
			if t[1] == name and t[2] == tg then return t[3], t[4] end
		end
	end
	local function free_curves()
		local n = 0
		for slot = 1, curves.Slots do if not curves.state(slot) then n = n + 1 end end
		return n
	end
	local free = free_curves()
	modmatrix.clear()

	-- the mod wheel closes TG 1's filter
	local cutoff = curves.setting("cutoff", 1)
	modmatrix.set { routes = { { source = "mod_wheel", target = "cutoff", tg = 1, depth = -0.5 } } }
	midi.input("virtual", 0xB0, 1, 0)
	run()
	check(near(value("cutoff", 1), cutoff), "wheel down: the setting")
	midi.input("virtual", 0xB0, 1, 127)
	run()
	local v, s = value("cutoff", 1)
	check(near(v, math.max(0, cutoff - 0.5)) and near(s, cutoff),
	      ("wheel up: setting - 0.5 (%s, %s)"):format(tostring(v), tostring(cutoff)))
	h:add(("%.4f"):format(v))
	check(free_curves() == free - 1, "one curve taken")

	-- an LFO on TG 2's pan and the master volume; two routes add up
	modmatrix.set {
		lfos = { { shape = "square", rate = 1 } },
		routes = {
			{ source = "lfo1", target = "pan", tg = 2, depth = 0.25 },
			{ source = "lfo1", target = "pan", tg = 2, depth = 0.1 },
			{ source = "velocity", target = "master_volume", depth = -2 },
		},
	}
	check(value("cutoff", 1) == nil, "the old routes went with set")
	local pan = curves.setting("pan", 2)
	now = 2e9			-- a whole second: the square's first half
	run()
	check(near(value("pan", 2), math.min(1, pan + 0.35)), "square high: + 0.35")
	run(500)
	check(near(value("pan", 2), math.max(0, pan - 0.35)), "square low: - 0.35")
	midi.input("virtual", 0x90, 60, 127)
	midi.input("virtual", 0x80, 60, 0)
	run()
	check(near(value("master_volume"), 0), "velocity 127 * -2: kept to 0")
	check(near(modmatrix.value("note"), 60 / 127), "the last note")

	-- a channel filter
	modmatrix.set { routes = { { source = "cc74", target = "resonance", tg = 1, channel = 2 } } }
	local res = curves.setting("resonance", 1)
	midi.input("virtual", 0xB0, 74, 127)		-- channel 1
	run()
	check(near(value("resonance", 1), res), "channel 1 does not move it")
	midi.input("virtual", 0xB1, 74, 64)		-- channel 2
	run()
	check(near(value("resonance", 1), math.min(1, res + 64 / 127)), "channel 2 does")

	-- bad ones are left out, with warnings
	local warnings = modmatrix.set {
		lfos = { { shape = "wobble", rate = 1 }, { rate = 0 } },
		routes = {
			{ source = "no such", target = "cutoff" },
			{ source = "lfo1", target = "nowhere" },
			{ source = "cc130", target = "pan" },
			{ source = "lfo1", target = "pan", tg = 99 },
			{ source = "lfo1", target = "pan", channel = 0 },
			{ source = "breath", target = "delay.level", depth = 0.2 },
		},
	}
	check(#warnings == 7, ("7 warnings (%d)"):format(#warnings))
	for _, w in ipairs(warnings) do h:add(w) end
	check(#modmatrix.routes() == 1, "the good route stays")

	-- a script's route, apart from the performance's
	hooks.owner = "myscript"
	local r = modmatrix.route { source = "aftertouch", target = "volume" }	-- every TG
	hooks.owner = nil
	check(r and #modmatrix.routes() == 2, "a script's route")
	modmatrix.set(nil)
	check(#modmatrix.routes() == 1, "set(nil) leaves the script's")
	check(#modmatrix.targets() == require("native").md_tg_count(), "a target per TG")
	modmatrix.remove_owner("myscript")
	check(#modmatrix.routes() == 0 and #modmatrix.targets() == 0, "unloading takes it out")
	check(free_curves() == free, "the curves given back")

	-- through a performance file and back
	local m = { lfos = { { shape = "sine", beats = 4 } },
		    routes = { { source = "lfo1", target = "cutoff", depth = 0.3 } } }
	modmatrix.set(m)
	local p = { tg = {}, midi_thru = { from = "", to = "" }, mod = modmatrix.get() }
	local text = perf.serialize(p, 1)
	h:add(text)
	local back = perf.parse(perf.run(text), 1)
	check(back.mod and back.mod.routes[1].depth == 0.3 and back.mod.lfos[1].beats == 4,
	      "the matrix through a file")

	-- a script's sources: by name, as a function, named before made
	modmatrix.clear()
	hooks.owner = "drifter"
	local walk = 0.25
	check(modmatrix.source("walk", function() return walk end), "a source by name")
	check(not modmatrix.source("mod_wheel", function() return 0 end), "not a built-in's name")
	check(not modmatrix.source("a b", function() return 0 end), "not a bad name")
	modmatrix.route { source = "walk", target = "pan", tg = 1, depth = 0.4 }
	modmatrix.route { source = function(t) return 0.5 end, target = "resonance", tg = 1 }
	modmatrix.route { source = "later", target = "cutoff", tg = 1, depth = 0.2 }
	hooks.owner = nil
	pan = curves.setting("pan", 1)
	res = curves.setting("resonance", 1)
	cutoff = curves.setting("cutoff", 1)
	run()
	check(near(value("pan", 1), math.min(1, math.max(0, pan + 0.1))), "walk 0.25 * 0.4")
	check(near(value("resonance", 1), math.min(1, res + 0.5)), "a function's value")
	check(near(value("cutoff", 1), cutoff), "a source not made yet: 0")
	walk = -0.25
	hooks.owner = "drifter"
	modmatrix.source("later", function() return 1 end)
	hooks.owner = nil
	run()
	check(near(value("pan", 1), math.min(1, math.max(0, pan - 0.1))), "the source moves it")
	check(near(value("cutoff", 1), math.min(1, cutoff + 0.2)), "made later: it moves it")
	check(#modmatrix.sources() == 2, "two sources listed")

	-- a failing source is turned off, the others go on
	hooks.owner = "drifter"
	modmatrix.source("later", function() error("boom") end)
	modmatrix.source("walk", function() return "a string" end)
	hooks.owner = nil
	run()
	check(near(value("cutoff", 1), cutoff), "the failing source: 0")
	check(near(value("pan", 1), pan), "no number: 0")
	check(near(value("resonance", 1), math.min(1, res + 0.5)), "the function goes on")
	local off = 0
	for _, src in ipairs(modmatrix.sources()) do if src.off then off = off + 1 end end
	check(off == 2, "both turned off")
	modmatrix.remove_owner("drifter")
	check(#modmatrix.sources() == 0 and #modmatrix.routes() == 0, "the sources go with the script")

	-- the smooth LFO: in range, moving, no jumps
	check(modmatrix.lfo(1, { shape = "smooth", rate = 2 }), "a smooth LFO")
	local lo, hi, jump, prev = 1, -1, 0, nil
	for i = 0, 2000 do				-- 10 s in 5 ms steps: 20 points
		local v = modmatrix.value("lfo1", nil, 3e9 + i * 5000)
		lo, hi = math.min(lo, v), math.max(hi, v)
		if prev then jump = math.max(jump, math.abs(v - prev)) end
		prev = v
	end
	log(("smooth LFO: %.3f to %.3f, largest step %.4f"):format(lo, hi, jump))	-- (random: not hashed)
	check(lo >= -1 and hi <= 1, "in range")
	check(hi - lo > 0.5, "it moves")
	-- a Catmull-Rom curve through points 2 apart moves at most about 3 a
	-- cycle (0.5 s): 0.03 in 5 ms; random's steps would be up to 2
	check(jump < 0.05, "no jumps")
	modmatrix.clear()

	-- System Reset clears it
	run()
	midi.input("virtual", 0xFF)
	check(#modmatrix.routes() == 0 and modmatrix.get() == nil, "System Reset clears it")
	check(free_curves() == curves.Slots, "every curve stopped")
	midi.input("virtual", 0xB0, 1, 0)

	log(("hash %s"):format(h:hex()))
	return failed == 0
end

return M
