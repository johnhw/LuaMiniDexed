-- learn.lua: MIDI learn: a CC moves a parameter that the menus edit.
--
--   learn.target(t)        the parameter the menus show (menu.lua calls it):
--                          t = { kind = "tg", tg, param }, { kind = "voice",
--                          tg, op, param } (op 6: the voice's own),
--                          { kind = "global", param } or { kind = "fx",
--                          effect, param } (fx.lua's names); a TG's param
--                          is a number (synth.P) or a name (synth.params);
--                          t.name is shown
--   learn.current()        that target, or nil
--   learn.arm()            the next CC, on any channel, moves the target
--   learn.disarm(), learn.armed()
--   learn.cc(ch, cc, v)    from midi.lua, before the TGs: true if the CC
--                          was learnt (it moves its parameter, and no TG
--                          gets it) or has just been
--   learn.forget()         every CC forgotten
--   learn.count()          how many are learnt
--   learn.on_learnt        fn(ch, cc, t), if set (the menus show it)
--
-- A CC's 0-127 is scaled to the parameter's range (menu.lua's tables; an
-- effect's own, by its steps: log steps scale logarithmically).
-- What is learnt is kept in M.File, read at the start.

local datafile = require "datafile"

local M = {}

M.File = "SD:/midi-learn.lua"

local map = {}			-- [ch * 128 + cc] = target
local target = nil
local armed = false

local function copy(t)
	return { kind = t.kind, tg = t.tg, op = t.op, effect = t.effect, param = t.param, name = t.name }
end

function M.target(t) target = t end
function M.current() return target end
function M.arm() armed = target ~= nil end
function M.disarm() armed = false end
function M.armed() return armed end

function M.count()
	local n = 0
	for _ in pairs(map) do n = n + 1 end
	return n
end

local function save()
	local list = {}
	for key, t in pairs(map) do
		local e = copy(t)
		e.channel, e.cc = math.floor(key / 128) + 1, key % 128
		list[#list + 1] = e
	end
	table.sort(list, function(a, b) return a.channel * 128 + a.cc < b.channel * 128 + b.cc end)
	local ok, err = datafile.write(M.File, "-- MIDI learn (learn.lua): CCs and what they move\nreturn "
				       .. datafile.serialize(list, "") .. "\n")
	if not ok then print("learn: " .. M.File .. ": " .. tostring(err)) end
end

function M.forget()
	map = {}
	armed = false
	save()
end

-- The parameter's range and setter (menu.lua's tables, synth.lua)
local function apply(t, value)
	local menu, S = require "menu", require "synth"
	if t.kind == "fx" then
		local fx = require "fx"
		local _, param = fx.find(t.effect, t.param)
		if not param then return end
		local x = value / 127
		local v
		if param.log and param.min > 0 then
			v = param.min * (param.max / param.min) ^ x
		else
			v = param.min + x * (param.max - param.min)
		end
		fx.set(t.effect, t.param, v)
		return
	end
	local p
	if t.kind == "tg" and type(t.param) == "string" then
		p = menu.TGNamedParameters[t.param]
	elseif t.kind == "tg" then
		p = menu.TGParameters[t.param]
	elseif t.kind == "voice" then
		p = (t.op == 6 and menu.VoiceParameters or menu.OPParameters)[t.param]
	elseif t.kind == "global" then
		p = menu.GlobalParameters[t.param]
	end
	if not p then return end
	local v = p.min + math.floor(value * (p.max - p.min) / 127 + 0.5)
	if t.kind == "tg" and type(t.param) == "string" then
		S["md_" .. t.param](t.tg, v)
	elseif t.kind == "tg" then
		S.md_tg_set(t.tg, t.param, v)
	elseif t.kind == "voice" then
		S.md_voice_param_set(t.tg, t.op, t.param, v)
	else
		S.md_global_set(t.param, v)
	end
	S.parameter_changed()
end

function M.cc(ch, cc, value)
	local key = ch * 128 + cc
	if armed then
		armed = false
		map[key] = copy(target)
		save()
		if M.on_learnt then M.on_learnt(ch, cc, target) end
		return true
	end
	local t = map[key]
	if not t then return false end
	apply(t, value)
	return true
end

local LegacyGlobals = {
	[1] = "enabled", [2] = "size", [3] = "high_damp", [4] = "low_damp",
	[5] = "low_pass", [6] = "diffusion", [7] = "level",
}

-- At the start (main.lua): what was learnt before
function M.start()
	map = {}
	local text = datafile.read(M.File)
	if not text then return end
	local list, err = datafile.run(text, M.File, {})
	if type(list) ~= "table" then
		print("learn: " .. M.File .. ": " .. tostring(err))
		return
	end
	for _, e in ipairs(list) do
		-- earlier versions: the reverb's global parameters (1-7) are
		-- the effect's now; the compressor (0) is each TG's
		if type(e) == "table" and e.kind == "global" and LegacyGlobals[e.param] then
			e.kind, e.effect, e.param = "fx", "reverb", LegacyGlobals[e.param]
		end
		if type(e) == "table" and type(e.channel) == "number" and type(e.cc) == "number"
		   and ((e.kind == "tg" and (type(e.param) == "number" or type(e.param) == "string"))
			or ((e.kind == "voice" or e.kind == "global") and type(e.param) == "number")
			or (e.kind == "fx" and type(e.effect) == "string" and type(e.param) == "string")) then
			map[(e.channel - 1) * 128 + e.cc] = copy(e)
		end
	end
end

return M
