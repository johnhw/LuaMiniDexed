-- learn.lua: MIDI learn: a CC moves a parameter that the menus edit.
--
--   learn.target(t)        the parameter the menus show (menu.lua calls
--                          it): t = { path = a target (targets.lua:
--                          "tg2.cutoff", "tg1.op3.level", "reverb.size",
--                          "performance.select_channel"), name = shown }
--   learn.current()        that target, or nil
--   learn.arm()            the next CC, on any channel, moves the target
--   learn.disarm(), learn.armed()
--   learn.cc(ch, cc, v)    from midi.lua (ch 1-16), before the TGs: true if
--                          the CC was learnt (it moves its parameter, and
--                          no TG gets it) or has just been
--   learn.forget()         every CC forgotten
--   learn.count()          how many are learnt
--   learn.on_learnt        fn(ch, cc, t), if set (the menus show it)
--
-- A CC's 0-127 is scaled to the parameter's range as targets.cc does it
-- (an effect's by its steps: log steps scale logarithmically). What is
-- learnt is kept in M.File, read at the start: { channel, cc, path, name }.

local datafile = require "datafile"
local targets = require "targets"

local M = {}

M.File = "SD:/midi-learn.lua"

local map = {}			-- [ch * 128 + cc] = { path, name, move = fn(v) }
local target = nil
local armed = false

-- A target with its mover (targets.cc), or nil and why
local function bind(path, name)
	local t, why = targets.find(path)
	local move = t and targets.cc(t)
	if not move then return nil, why or (path .. ": a CC cannot move it") end
	return { path = path, name = name, move = move }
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
	for key, e in pairs(map) do
		list[#list + 1] = { channel = math.floor(key / 128), cc = key % 128, path = e.path, name = e.name }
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

function M.cc(ch, cc, value)
	local key = ch * 128 + cc
	if armed then
		armed = false
		local e, why = bind(target.path, target.name)
		if not e then
			print("learn: " .. why)
			return true
		end
		map[key] = e
		save()
		if M.on_learnt then M.on_learnt(ch, cc, target) end
		return true
	end
	local e = map[key]
	if not e then return false end
	e.move(value)
	require("synth").parameter_changed()
	return true
end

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
	for _, x in ipairs(list) do
		if type(x) == "table" and type(x.channel) == "number" and type(x.cc) == "number"
		   and type(x.path) == "string" then
			local e, why = bind(x.path, tostring(x.name or x.path))
			if e then map[x.channel * 128 + x.cc] = e
			else print("learn: " .. M.File .. ": " .. why) end
		end
	end
end

return M
