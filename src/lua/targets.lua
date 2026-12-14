-- targets.lua: what a CC (midi.cc), an action (set:PATH) or a script can
-- move, named one way:
--
--   "cutoff", "pitch_bend.range"   a TG setting of the performance file
--                                  (perf.tg_schema), on the TGs in question
--   "sustain", "mod_wheel", ...    a performance control (M.Controls), 0-127
--   "tg3.cutoff", "all.cutoff"     TG 3's, every TG's
--   "reverb.size", "eq.low_gain"   an effect parameter (fx.lua)
--
--   targets.find(path)    { path, name, tg = n | "all" | nil, row = the
--                         perf row, control = fn(tg, v 0-127), effect,
--                         param }, or nil and why. A name may be both a
--                         setting and a control ("detune"): a CC moves the
--                         control, set:PATH the setting.
--   targets.cc(t)         t moved by a CC's value (0-127): fn(tg, v,
--                         tg_channel, channel) for a TG target of the CC's
--                         channel, else fn(v); nil if a CC cannot move it
--   targets.Control       C++'s performance control ids (md_tg_control),
--                         by name: sustain, sostenuto, hold, panic,
--                         notes_off, modwheel, breath, foot, aftertouch,
--                         refresh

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
	M.Control.refresh = M.Control.controllers_refresh	-- (the shorter name)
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
	mod_wheel = refresh(C.modwheel),
	breath_control = refresh(C.breath),
	foot_control = refresh(C.foot),
	expression = tgv "md_expression",
	bank_msb = tgv "md_bank_msb",
	bank_lsb = tgv "md_bank_lsb",
	sustain = switch(control(C.sustain)),
	sostenuto = switch(control(C.sostenuto)),
	hold = switch(control(C.hold)),
	detune = function(tg, v)	-- 0 is none; 1..127 is -99..99 cents
		S().md_master_tune(tg, v == 0 and 0 or maplong(v, 1, 127, -99, 99))
	end,
}

-- A TG setting's row (perf.tg_schema; not the performance's own settings)
local tg_rows
local function tg_row(name)
	if not tg_rows then
		tg_rows = {}
		for _, row in ipairs(require("perf").tg_schema) do tg_rows[row[1]] = row end
	end
	return tg_rows[name]
end

function M.find(path)
	if type(path) ~= "string" then return nil, "not a name" end
	local t = { path = path }
	local n, rest = path:match("^tg(%d+)%.(.+)$")
	if n then
		t.tg, t.name = tonumber(n), rest
	else
		rest = path:match("^all%.(.+)$")
		if rest then t.tg, t.name = "all", rest else t.name = path end
	end
	t.row, t.control = tg_row(t.name), M.Controls[t.name]
	if t.row or t.control then return t end
	if not t.tg then		-- an effect's parameter
		local e, p = path:match("^([%w_]+)%.(.+)$")
		local effect, param = require("fx").find(e, p)
		if param then
			t.effect, t.param = effect.name, param.name
			return t
		end
	end
	return nil, path .. " is not a TG setting, a control or an effect's parameter"
end

-- A TG setting a CC moves: scaled from 0-127 to its range, a switch (or
-- one of two choices) off below 64; only a setting that is a C++
-- parameter
local function setting_cc(row)
	if not row.param then return nil end
	local set = S()["md_" .. row.param]
	if not set then		-- a controller's pitch, amplitude, EG bias
		local path = row[1]
		return function(tg, v) S().set(tg, path, v >= 64) end
	elseif row[2] == "bool" or (row[2] == "choice" and #row.choices == 2) then
		return switch(set)
	elseif row[2] == "number" and row.min == 0 and row.max == 127 then
		return function(tg, v) set(tg, v) end
	elseif row[2] == "number" then
		local lo, hi = row.min, row.max
		return function(tg, v) set(tg, maplong(v, 0, 127, lo, hi)) end
	end
end

function M.cc(t)
	if t.effect then
		local fx, e, p = require "fx", t.effect, t.param
		return function(v) fx.set_unit(e, p, v / 127) end
	end
	local set = t.control or (t.row and setting_cc(t.row))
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
