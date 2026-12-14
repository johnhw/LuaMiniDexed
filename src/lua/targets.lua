-- targets.lua: what a CC (midi.cc), MIDI learn, an action (set:PATH) or a
-- script can move, named one way:
--
--   "cutoff", "pitch_bend.range"   a TG setting of the performance file
--                                  (perf.tg_schema), on the TGs in question
--   "sustain", "mod_wheel", ...    a performance control (M.Controls), 0-127
--   "voice.algorithm", "op3.level" a parameter of the TG's voice
--                                  (voices.lua's fields), as the voice
--                                  keeps it (0 to the engine's limit)
--   "tg3.cutoff", "all.cutoff"     TG 3's, every TG's (any of the above)
--   "reverb.size", "eq.low_gain"   an effect parameter (fx.lua)
--   "performance.select_channel"   a setting (configschema.lua), as
--                                  config.set changes it
--
--   targets.find(path)    a target, or nil and why: { path, name, kind =
--                         "setting", "control", "voice", "effect" or
--                         "config", tg = n | "all" | nil (per-TG kinds),
--                         get = fn(tg) -> value, set = fn(tg, value) ->
--                         true or nil, why; from_cc = fn(v 0-127) -> value }
--                         (tg is ignored by the kinds that are not per
--                         TG). A name may be both a setting and a control
--                         ("detune"): a CC moves the control, set:PATH the
--                         setting.
--   targets.cc(t)         t moved by a CC's value (0-127): fn(tg, v,
--                         tg_channel, channel) for a TG target of the CC's
--                         channel, else fn(v); nil if a CC cannot move it
--   targets.Control       the engine's performance control ids
--                         (md_tg_control), by name: sustain, sostenuto,
--                         hold, panic, notes_off, mod_wheel,
--                         breath_control, foot_control, aftertouch, refresh

local ffi = require "ffi"
local native = require "native"
local channels = require "channels"

local N = native
local floor = math.floor
local M = {}

-- The control ids, from C++ (CMiniDexed::TTGControl)
M.Control = {}
do
	local i = 0
	while true do
		local name = N.md_tg_control_name(i)
		if name == nil then break end
		M.Control[ffi.string(name)] = i
		i = i + 1
	end
end
local C = M.Control
local md_tg_control = N.md_tg_control

local function S() return require "synth" end	-- (synth.lua requires midi.lua, which requires this)

-- C's maplong (integer division truncates toward zero)
local function maplong(x, in_min, in_max, out_min, out_max)
	local q = (x - in_min) * (out_max - out_min) / (in_max - in_min)
	return (q < 0 and -floor(-q) or floor(q)) + out_min
end
M.maplong = maplong

-- The handlers get more arguments than the C functions take (an error for
-- the FFI): these take just (tg, value)
local function tgv(name)
	return function(tg, v) S()[name](tg, v) end
end
local function param(name)		-- an engine parameter (synth.param)
	return function(tg, v) S().param(tg, name, v) end
end
local function control(kind)
	return function(tg, v) md_tg_control(tg, kind, v) end
end
local function refresh(kind)		-- a controller the voice follows
	return function(tg, v)
		md_tg_control(tg, kind, v)
		md_tg_control(tg, C.refresh, 0)
	end
end
local function switch(set)
	return function(tg, v) set(tg, v >= 64 and 1 or 0) end
end

-- The performance controls a CC moves (0-127): [name] = function(tg, value,
-- tg_channel, channel)
M.Controls = {
	mod_wheel = refresh(C.mod_wheel),
	breath_control = refresh(C.breath_control),
	foot_control = refresh(C.foot_control),
	expression = param "expression",
	bank_msb = tgv "bank_msb",
	bank_lsb = tgv "bank_lsb",
	sustain = switch(control(C.sustain)),
	sostenuto = switch(control(C.sostenuto)),
	hold = switch(control(C.hold)),
	detune = function(tg, v)	-- 0 is none; 1..127 is -99..99 cents
		local detune = require("perf").by_path.detune	-- (its range)
		S().param(tg, "detune", v == 0 and 0 or maplong(v, 1, 127, detune.min, detune.max))
	end,
}

-- A value from a CC's 0-127, for a row of a schema ({ path, kind, default,
-- min, max, choices }: perf.lua's, configschema.lua's): a number scaled to
-- its range, a switch on from 64, a choice or a channel spread over the
-- values; nil if a CC cannot give it one
local function from_cc(row)
	local kind = row[2]
	if kind == "bool" then
		return function(v) return v >= 64 end
	elseif kind == "choice" then
		local list = row.choices
		return function(v) return list[floor(v * #list / 128) + 1] end
	elseif kind == "channel" then
		local list = channels.All
		return function(v) return list[floor(v * #list / 128) + 1] end
	elseif (kind == "number" or kind == "voice") and row.min and row.max then
		local lo, hi = row.min, row.max
		return function(v) return maplong(v, 0, 127, lo, hi) end
	elseif kind == "real" and row.min and row.max then
		local lo, hi = row.min, row.max
		return function(v) return lo + v * (hi - lo) / 127 end
	end
end

-- The kinds of target, each from the name (after any tgN. or all.):
-- a target's fields, or nil
local Kinds = {}

function Kinds.setting(name)		-- a TG setting of the performance file
	local row = require("perf").by_path[name]
	for _, r in ipairs(require("perf").tg_schema) do
		if r == row then
			return { kind = "setting", row = row, per_tg = true, from_cc = from_cc(row),
				 get = function(tg) return S().get(tg, name) end,
				 set = function(tg, v) return S().set(tg, name, v) end }
		end
	end
end

function Kinds.control(name)		-- a performance control (0-127)
	local fn = M.Controls[name]
	if not fn then return nil end
	return { kind = "control", control = fn, per_tg = true,
		 from_cc = function(v) return v end,
		 set = function(tg, v)
			if type(v) ~= "number" then return nil, name .. ": a control takes 0..127" end
			fn(tg, require("util").clamp(v, 0, 127), channels.Omni, 0)
			return true
		 end }
end

function Kinds.voice(name)		-- a parameter of the TG's voice
	local path = name:match("^voice%.(.+)$") or (name:match("^op[1-6]%.") and name)
	if not path then return nil end
	local op, f = S().voice_field(path)
	if not op then return nil end
	local hi = require("voices").field_max(f)
	return { kind = "voice", per_tg = true,
		 from_cc = function(v) return maplong(v, 0, 127, 0, hi) end,
		 get = function(tg) return S().voice_get(tg, path) end,
		 set = function(tg, v)
			if type(v) ~= "number" then return nil, name .. ": a number" end
			S().voice_set(tg, path, require("util").clamp(floor(v), 0, hi))
			return true
		 end }
end

function Kinds.effect(name)		-- an effect's parameter
	local e, p = name:match("^([%w_]+)%.(.+)$")
	local effect, param = require("fx").find(e, p)
	if not param then return nil end
	local fx = require "fx"
	e, p = effect.name, param.name
	return { kind = "effect", effect = e, param = p,
		 get = function() return fx.get(e, p) end,
		 set = function(_, v)
			if fx.set(e, p, v) == nil then return nil, ("%s: %s is not a value"):format(name, tostring(v)) end
			return true
		 end,
		 cc = function(v) fx.set_unit(e, p, v / 127) end }	-- (its steps: log ones scale so)
end

function Kinds.config(name)		-- a setting (configschema.lua)
	local config = require "config"
	local row = config.row(name)
	if not row then return nil end
	return { kind = "config", row = row, from_cc = from_cc(row),
		 get = function() return config.get(name) end,
		 set = function(_, v) return config.set(name, v) end }
end

-- In this order: a name that is both a setting and a control is the setting
-- (find), the control for a CC (M.cc)
local Order = { "setting", "control", "voice", "effect", "config" }

function M.find(path)
	if type(path) ~= "string" then return nil, "not a name" end
	local tg, name = path:match("^tg(%d+)%.(.+)$")
	if tg then
		tg = tonumber(tg)
	else
		name = path:match("^all%.(.+)$")
		if name then tg = "all" else name = path end
	end
	local found
	for _, k in ipairs(Order) do
		local t = Kinds[k](name)
		if t and (t.per_tg or tg == nil) then
			if found then
				found.control = found.control or t.control	-- ("detune": both)
			else
				found = t
			end
		end
	end
	if not found then
		return nil, path .. " is not a TG setting, a control, a voice parameter, an effect's parameter or a setting"
	end
	found.path, found.name = path, name
	if found.per_tg then found.tg = tg end
	return found
end

-- A TG setting a CC moves: an engine parameter (synth.params) straight to
-- the engine, scaled from 0-127 to its range, a switch (or one of two
-- choices) off below 64; another setting as synth.set takes it
local function setting_cc(t)
	local row = t.row
	if not S().params[row[1]] then
		local from, set = t.from_cc, t.set
		if not from then return nil end
		return function(tg, v) set(tg, from(v)) end
	end
	local set = S().setter(row[1])
	if row[2] == "bool" or (row[2] == "choice" and #row.choices == 2) then
		return switch(set)
	elseif row[2] == "number" and row.min == 0 and row.max == 127 then
		return function(tg, v) set(tg, v) end
	elseif row[2] == "number" then
		local lo, hi = row.min, row.max
		return function(tg, v) set(tg, maplong(v, 0, 127, lo, hi)) end
	end
end

function M.cc(t)
	if t.cc then return t.cc end		-- (an effect's)
	if not t.per_tg then
		local from, set = t.from_cc, t.set
		if not from then return nil end
		return function(v) set(nil, from(v)) end
	end
	local set = t.control or (t.kind == "setting" and setting_cc(t))
	if not set and t.from_cc then
		local from, tset = t.from_cc, t.set
		set = function(tg, v) tset(tg, from(v)) end
	end
	if not set then return nil end
	if t.tg == nil then return set end
	local Omni = channels.Omni
	if t.tg == "all" then
		return function(v)
			for tg = 1, N.md_tg_count() do set(tg, v, Omni, 0) end
		end
	end
	local tg = t.tg
	return function(v)
		if tg <= N.md_tg_count() then set(tg, v, Omni, 0) end
	end
end

return M
