-- modmatrix.lua: the modulation matrix: sources (controllers, LFOs, the
-- notes played) move sound parameters around their settings.
--
--   modmatrix.set(m)          the performance's matrix: m = { lfos = { lfo,
--                             ... }, routes = { route, ... } } or nil (none);
--                             the scripts' routes stay. Returns the warnings.
--   modmatrix.get()           the performance's matrix (a copy), or nil
--   modmatrix.route(r)        a route of a script's own; returns it, or nil
--                             and the error (modmatrix.remove(r) takes it out)
--   modmatrix.lfo(n, lfo)     sets LFO n (1-modmatrix.LFOs); nil removes it
--   modmatrix.source(name, fn)
--                             a source of a script's own: fn(now) gives its
--                             value (now: sched.now(), us); nil removes it
--   modmatrix.sources()       the scripts' sources: { { name, owner, max_us,
--                             off }, ... }
--   modmatrix.value(source [, channel [, now]])
--                             a source's value now (or at time now, us)
--   modmatrix.clear()         every route and LFO (System Reset does this)
--   modmatrix.targets()       the targets moved now: { { target, tg, value,
--                             setting }, ... }
--
-- A route: { source = "mod_wheel", target = "cutoff", depth = 0.4, tg = 1 }
--   source   what moves it, 0 to 1 unless said:
--              "mod_wheel" (CC 1), "breath" (CC 2), "foot" (CC 4),
--              "expression" (CC 11), "cc74" (any CC 0-119), "aftertouch",
--              "pitchbend" (-1 to 1), "velocity" (of the last note on),
--              "note" (the last note on: 0 for 0, 1 for 127),
--              "lfo1" ... (-1 to 1),
--              a script's source by its name (modmatrix.source), or (from
--              a script) a function: fn(now) -> value
--   target   what it moves, a target of curves.lua: cutoff, resonance,
--            volume, pan, reverb_send, delay_send (0 to 1), pitch_bend (-1
--            to 1), tune (cents) per TG; master_volume, reverb_level (0 to
--            1), or an effect parameter ("delay.level", "chorus.rate") in
--            its own units
--   depth    how far the source at 1 moves the target, in its units
--            (negative: the other way); default 1
--   tg       the TG (1-8), a list { 1, 2 }, or nil: every TG (per-TG targets)
--   channel  the channel (1-16) the controller or note comes from; nil: any
--
-- An LFO: { shape = "sine", rate = 2 } (Hz), or { shape = "triangle",
-- beats = 4 } (one cycle every 4 beats, in time with tempo.lua); shape:
-- sine, triangle, saw, square, random (a new value each cycle) or smooth
-- (a new value each cycle, glided to on a curve: a drift); phase: 0 to 1,
-- where in the cycle it starts.
--
-- A script's source is called at every update (every M.Interval ms): it
-- should take microseconds, not milliseconds (the console's mod command
-- shows each one's longest call). One that fails, gives something other
-- than a number, or is too slow time after time (fault.slow), is turned
-- off (0 from then on) and the error logged; the other sources go on. A route may name a source no script has made yet
-- (a performance's route to a script's source): it is 0 until one does.
--
-- Each target's value is its setting (as the menus and the performance
-- have it) plus what every route to it adds, kept to its range. The
-- values are worked out every modmatrix.Interval ms, and each target
-- glides there in the audio loop (a curve of curves.lua for each target),
-- so it does not step. Nothing is written to the settings: saving a
-- performance saves the settings, and the matrix as set. When no route
-- moves a target any more, its setting applies again.
--
-- A performance keeps its matrix as mod = { lfos = { ... }, routes = {
-- ... } }. Up to 16 targets at a time (curves.Slots, shared with scripts'
-- curves). A route a script made goes when the script is unloaded.

local hooks = require "hooks"
local curves = require "curves"
local native = require "native"
local ffi = require "ffi"

local M = {}

M.Interval = 5			-- ms between two updates
M.LFOs = 8
M.Owner = "modmatrix"		-- the curves' and hooks' owner

local floor, sin, pi, abs, huge = math.floor, math.sin, math.pi, math.abs, math.huge

local function log(fmt, ...)
	print("modmatrix: " .. fmt:format(...))
end

local Named = { mod_wheel = 1, breath = 2, foot = 4, expression = 11 }
local Shapes = { sine = true, triangle = true, saw = true, square = true, random = true,
		 smooth = true }
local Ranges = {			-- curves.lua's targets by id: { min, max }
	[6] = { -1, 1 },		-- pitch_bend
	[7] = { -99, 99 },		-- tune
}
local PerTG = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true,
		[6] = true, [7] = true, [10] = true }

local perf = nil		-- the performance's matrix, as set (a copy)
local lfos = {}			-- [n] = { shape, rate or beats, phase, cycle, value }
local routes = {}		-- every route: { spec, source fn, keys, owner }
local targets = {}		-- key -> { id, tg, name, tgn, slot, last, sum, times, values }
local cc = {}			-- [cc] = value 0..1, any channel; cc_ch[ch][cc]
local cc_ch = {}
local last = { aftertouch = 0, pitchbend = 0, velocity = 0, note = 0 }
local last_ch = {}		-- [ch] = { aftertouch, pitchbend, velocity, note }
local next_due = 0
local sources = {}		-- [name] = a script's source: { name, fn, owner, max_us, off }

for ch = 1, 16 do
	cc_ch[ch] = {}
	last_ch[ch] = { aftertouch = 0, pitchbend = 0, velocity = 0, note = 0 }
end

local function copy(v)
	if type(v) ~= "table" then return v end
	local t = {}
	for k, x in pairs(v) do t[k] = copy(x) end
	return t
end

---------------------------------------------------------------------------
-- Sources

local function now_us()
	return require("sched").now()
end

local function lfo_value(l, now)
	local x
	if l.beats then
		x = require("tempo").beat() / l.beats
	else
		x = now / 1e6 * l.rate
	end
	x = x + (l.phase or 0)
	local cycle = floor(x)
	x = x - cycle
	if l.shape == "sine" then return sin(2 * pi * x)
	elseif l.shape == "triangle" then
		if x < 0.25 then return 4 * x elseif x < 0.75 then return 2 - 4 * x end
		return 4 * x - 4
	elseif l.shape == "saw" then return 2 * x - 1
	elseif l.shape == "square" then return x < 0.5 and 1 or -1
	end
	if l.shape == "smooth" then
		-- random points, one a cycle; a Catmull-Rom curve through them
		local p = l.points
		if l.cycle == cycle - 1 then		-- the next cycle: one more point
			p[1], p[2], p[3], p[4] = p[2], p[3], p[4], math.random() * 2 - 1
		elseif l.cycle ~= cycle then		-- the start, or a jump
			p = {}
			for i = 1, 4 do p[i] = math.random() * 2 - 1 end
			l.points = p
		end
		l.cycle = cycle
		local a, b, c, d = p[1], p[2], p[3], p[4]
		local v = b + 0.5 * x * (c - a + x * (2 * a - 5 * b + 4 * c - d
						      + x * (3 * (b - c) + d - a)))
		if v > 1 then return 1 elseif v < -1 then return -1 end
		return v
	end
	if l.cycle ~= cycle then			-- random: a value per cycle
		l.cycle, l.value = cycle, math.random() * 2 - 1
	end
	return l.value
end

-- A script's source's value: 0 once it has failed
local function call_source(src, now)
	if src.off then return 0 end
	local t0 = native.md_clock_us()
	local ok, v = pcall(src.fn, now)
	local us = tonumber(native.md_clock_us() - t0)
	if us > src.max_us then src.max_us = us end
	local fault = require("fault")
	local slow = ok and fault.slow(src, us, true)
	if ok and not slow and type(v) == "number" and v == v and v ~= huge and v ~= -huge then
		return v
	end
	src.off = true
	fault.report("modmatrix source " .. src.name,
		     slow and ("too slow: %d ms, %d times in a row"):format(us / 1000, fault.SlowTimes)
		     or ok and ("gave " .. tostring(v) .. ", not a number") or v)
	log("source %s turned off: 0 from now on", src.name)
	return 0
end

-- A source's function (now -> value), or nil and the error
local function source_fn(name, ch, owner)
	if type(name) == "function" then
		local src = { name = "(function)", fn = name, owner = owner, max_us = 0 }
		return function(now) return call_source(src, now) end
	end
	if type(name) ~= "string" then return nil, "no source" end
	local n = Named[name] or tonumber(name:match("^cc(%d+)$"))
	if n then
		if n > 119 then return nil, "not a CC 0-119: " .. name end
		local t = ch and cc_ch[ch] or cc
		return function() return t[n] or 0 end
	end
	if last[name] then
		local t = ch and last_ch[ch] or last
		return function() return t[name] end
	end
	local l = tonumber(name:match("^lfo(%d+)$"))
	if l then
		if l < 1 or l > M.LFOs then return nil, ("not an LFO 1-%d: %s"):format(M.LFOs, name) end
		return function(now)
			local x = lfos[l]
			return x and lfo_value(x, now) or 0
		end
	end
	if not name:match("^[%a_][%w_]*$") then return nil, "not a source name: " .. name end
	-- a script's source, looked up each time: it may come later, or go
	return function(now)
		local src = sources[name]
		return src and call_source(src, now) or 0
	end
end

function M.value(name, ch, now)
	local fn = source_fn(name, ch)
	return fn and fn(now or now_us()) or nil
end

-- A built-in source's name: these cannot be a script's
local function builtin(name)
	return Named[name] or last[name] or name:match("^cc%d+$") or name:match("^lfo%d+$")
end

function M.source(name, fn)
	if type(name) ~= "string" or not name:match("^[%a_][%w_]*$") then
		return nil, "a name: letters, digits and _"
	end
	if builtin(name) then return nil, "a built-in source: " .. name end
	if fn == nil then sources[name] = nil return true end
	if type(fn) ~= "function" then return nil, "not a function" end
	sources[name] = { name = name, fn = fn, owner = hooks.owner or hooks.current or "script",
			  max_us = 0 }
	return true
end

function M.sources()
	local list = {}
	for name, src in pairs(sources) do
		list[#list + 1] = { name = name, owner = src.owner, max_us = src.max_us, off = src.off }
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	return list
end

-- The controllers, as they come in (not used up: the TGs get them too)
local function on_cc(ch, n, v)
	cc[n], cc_ch[ch][n] = v / 127, v / 127
end
local function on_aftertouch(ch, v)
	last.aftertouch, last_ch[ch].aftertouch = v / 127, v / 127
end
local function on_pitchbend(ch, v)
	local x = v / 8192
	if x > 1 then x = 1 end
	last.pitchbend, last_ch[ch].pitchbend = x, x
end
local function on_note(ch, note, vel)
	last.note, last_ch[ch].note = note / 127, note / 127
	last.velocity, last_ch[ch].velocity = vel / 127, vel / 127
end
local Hooks = {
	{ "midi.cc", on_cc }, { "midi.aftertouch", on_aftertouch },
	{ "midi.pitchbend", on_pitchbend }, { "midi.note_on", on_note },
}
local hooked = false

local function hook(on)
	if on == hooked then return end
	hooked = on
	for _, h in ipairs(Hooks) do
		if on then
			hooks.on(h[1], h[2], { name = M.Owner, owner = M.Owner, order = -100 })
		else
			hooks.off(h[1], M.Owner)
		end
	end
end

---------------------------------------------------------------------------
-- Targets

local function key(id, tg) return id * 65536 + tg end

local function range(id)
	local r = Ranges[id]
	if r then return r[1], r[2] end
	if id <= 10 then return 0, 1 end
end

-- A route's target keys: { key, id, tg (C++'s), name, tg (1-) }, or nil
-- and the error
local function route_keys(r)
	local name = r.target
	if type(name) ~= "string" then return nil, "no target" end
	local id = curves.target_id(name, 1)
	if not id then return nil, "unknown target: " .. name end
	local list = {}
	if not PerTG[id] then
		local i, t = curves.target_id(name, 1)
		list[1] = { key(i, t), i, t, name }
		return list
	end
	local tgs = r.tg
	if tgs == nil or tgs == "all" then
		tgs = {}
		for t = 1, native.md_tg_count() do tgs[t] = t end
	elseif type(tgs) == "number" then
		tgs = { tgs }
	elseif type(tgs) ~= "table" then
		return nil, "tg: a number, a list or nil"
	end
	for _, t in ipairs(tgs) do
		if type(t) ~= "number" or t < 1 or t > native.md_tg_count() then
			return nil, "no TG " .. tostring(t)
		end
		local i, e = curves.target_id(name, t)
		list[#list + 1] = { key(i, e), i, e, name, t }
	end
	return list
end

-- Starts a glide from the target's last value to v over an interval
local function glide(t, v)
	t.times[0], t.times[1] = 0, M.Interval
	t.values[0], t.values[1] = t.last or v, v
	native.md_curve_start(t.slot - 1, t.id, t.tg, 1, 0, 2, t.times, t.values)
	t.last = v
end

local function release(t)
	curves.stop(t.slot)			-- the setting applies again
end

-- The targets the routes name now: new ones get a curve, ones no route
-- names any more give theirs back
local unmoved = 0		-- targets without a curve, as last logged
local report = nil		-- { first, missed }: logged by the next M.run
local function rebuild()
	local want = {}
	for _, r in ipairs(routes) do
		for _, k in ipairs(r.keys) do want[k[1]] = k end
	end
	for k, t in pairs(targets) do
		if not want[k] then
			release(t)
			targets[k] = nil
		end
	end
	local missed, first = 0, nil
	for k, w in pairs(want) do
		if not targets[k] then
			local slot = curves.claim(M.Owner)
			if not slot then
				missed = missed + 1
				first = first or (w[4] .. (w[5] and (" TG" .. w[5]) or ""))
			else
				targets[k] = { id = w[2], tg = w[3], name = w[4], tgn = w[5], slot = slot,
					       sum = 0, times = ffi.new("float[2]"),
					       values = ffi.new("float[2]") }
			end
		end
	end
	-- one line, not one a target, and in the next tick: a script adding
	-- routes one by one rebuilds each time. Again when the number changes.
	if missed ~= unmoved then report = missed > 0 and { first, missed } or nil end
	unmoved = missed
	hook(#routes > 0)
	next_due = 0
end

---------------------------------------------------------------------------
-- Routes and LFOs

local function check_lfo(l)
	if type(l) ~= "table" then return nil, "not a table" end
	if not Shapes[l.shape or "sine"] then return nil, "unknown shape: " .. tostring(l.shape) end
	if l.beats then
		if type(l.beats) ~= "number" or l.beats <= 0 then return nil, "beats: above 0" end
	elseif type(l.rate) ~= "number" or l.rate <= 0 or l.rate > 50 then
		return nil, "rate: Hz, above 0 to 50 (or beats)"
	end
	if l.phase ~= nil and type(l.phase) ~= "number" then return nil, "phase: 0 to 1" end
	return { shape = l.shape or "sine", rate = l.rate, beats = l.beats, phase = l.phase }
end

function M.lfo(n, l)
	if type(n) ~= "number" or n < 1 or n > M.LFOs then
		return nil, ("LFO 1-%d"):format(M.LFOs)
	end
	if l == nil then lfos[n] = nil return true end
	local x, err = check_lfo(l)
	if not x then return nil, err end
	lfos[n] = x
	return true
end

local function make_route(spec, owner)
	if type(spec) ~= "table" then return nil, "not a table" end
	if spec.channel ~= nil and not (type(spec.channel) == "number" and spec.channel >= 1
					 and spec.channel <= 16) then
		return nil, "channel: 1-16 or nil"
	end
	local fn, err = source_fn(spec.source, spec.channel, owner)
	if not fn then return nil, err end
	if spec.depth ~= nil and type(spec.depth) ~= "number" then return nil, "depth: a number" end
	local keys
	keys, err = route_keys(spec)
	if not keys then return nil, err end
	return { spec = spec, fn = fn, keys = keys, owner = owner, depth = spec.depth or 1 }
end

function M.route(spec)
	local r, err = make_route(spec, hooks.owner or hooks.current or "script")
	if not r then return nil, err end
	routes[#routes + 1] = r
	rebuild()
	return spec
end

function M.remove(spec)
	for i = #routes, 1, -1 do
		if routes[i].spec == spec then table.remove(routes, i) end
	end
	rebuild()
end

function M.remove_owner(owner)
	for i = #routes, 1, -1 do
		if routes[i].owner == owner then table.remove(routes, i) end
	end
	for name, src in pairs(sources) do
		if src.owner == owner then sources[name] = nil end
	end
	rebuild()
end

function M.set(m)
	local warnings = {}
	for i = #routes, 1, -1 do
		if routes[i].owner == false then table.remove(routes, i) end
	end
	for n = 1, M.LFOs do lfos[n] = nil end
	perf = nil
	if type(m) == "table" then
		perf = copy(m)
		for n, l in pairs(type(m.lfos) == "table" and m.lfos or {}) do
			local ok, err = M.lfo(n, l)
			if not ok then warnings[#warnings + 1] = ("lfos[%s]: %s"):format(tostring(n), err) end
		end
		for i, spec in ipairs(type(m.routes) == "table" and m.routes or {}) do
			local r, err = make_route(copy(spec), false)
			if r then
				routes[#routes + 1] = r
			else
				warnings[#warnings + 1] = ("routes[%d]: %s"):format(i, err)
			end
		end
	end
	for _, w in ipairs(warnings) do log("%s: ignored", w) end
	rebuild()
	return warnings
end

function M.get()
	return copy(perf)
end

function M.clear()
	routes, perf, sources = {}, nil, {}
	for n = 1, M.LFOs do lfos[n] = nil end
	rebuild()
end

function M.targets()
	local list = {}
	for _, t in pairs(targets) do
		list[#list + 1] = { t.name, t.tgn, t.last,
				    tonumber(native.md_curve_target(t.id, t.tg, 0)) }
	end
	table.sort(list, function(a, b)
		return a[1] < b[1] or (a[1] == b[1] and (a[2] or 0) < (b[2] or 0))
	end)
	return list
end

M.routes = function()
	local list = {}
	for i, r in ipairs(routes) do list[i] = { spec = r.spec, owner = r.owner } end
	return list
end

---------------------------------------------------------------------------
-- Every main-loop pass (main.tick); now: microseconds (sched's)

function M.run(now)
	if report then
		local first, missed = report[1], report[2]
		report = nil
		log("no free curve for %s%s: not moved", first,
		    missed > 1 and (" and %d more targets"):format(missed - 1) or "")
	end
	if #routes == 0 then return end
	now = now or now_us()
	if now < next_due then return end
	next_due = now + M.Interval * 1000

	for _, t in pairs(targets) do t.sum = 0 end
	for _, r in ipairs(routes) do
		local v = r.fn(now) * r.depth
		for _, k in ipairs(r.keys) do
			local t = targets[k[1]]
			if t then t.sum = t.sum + v end
		end
	end
	for _, t in pairs(targets) do
		local setting = tonumber(native.md_curve_target(t.id, t.tg, 0))
		if setting == setting then		-- (not NaN: a target there is)
			local v = setting + t.sum
			local lo, hi = range(t.id)
			if lo then
				if v < lo then v = lo elseif v > hi then v = hi end
			end
			if not t.last or abs(v - t.last) > 1e-5 then glide(t, v) end
		end
	end
end

return M
