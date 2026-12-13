-- actions.lua: named actions that controls run (the buttons and encoders
-- of the controls settings, ui.lua) and scripts can run or add.
--
--   actions.run(spec [, steps])  runs an action: true if there is one.
--                                spec: "name" or "name:arg" (amount: arg
--                                as a number, or nil); steps: an
--                                encoder's turn (+n clockwise, -n), nil
--                                for a button
--   actions.register(name, fn)   adds or replaces one: fn(amount, steps, arg)
--                                (scripts.lua removes a script's own)
--   actions.list()               the names, sorted
--
-- Built in (amount: its default):
--   mute, mute_on, mute_off      the output (a full reset or System Reset
--                                unmutes)
--   volume_up, volume_down (8)   master volume, of 127
--   volume (1)                   encoder: steps x amount
--   tune_up, tune_down (1)       tune offset (every TG), cents
--   tune (1)                     encoder: steps x amount cents
--   tune_reset                   back to the tuning.offset setting
--   panic                        every TG silent (as System Reset)
--   select, back, home, up, down, press_up, press_down, program_up,
--   program_down, bank_up, bank_down, tg_up, tg_down
--                                the menu events (menu.lua)
--   menu, menu_press             encoder: up or down, a step each (press_:
--                                as turned with the switch held: shortcuts)
--   reset, safe_reset            a full reset (in safe mode)
--   checkpoint_save (1)          the configuration into checkpoint slot N
--   checkpoint_restore (1)       and back (checkpoint.lua)
--   reboot                       restart the Pi
--   perf:N                       select performance N of the bank (1-based)
--   perf_bank:N                  select performance bank N, and its first
--                                performance
--   set:PATH=V, set:PATH+N, set:PATH-N
--                                set a value, or step it (an encoder: N
--                                a detent). PATH: a TG setting of the
--                                performance file, in its form ("cutoff"
--                                or "all.cutoff", every TG; "tg2.cutoff",
--                                TG 2; "voice=5", "channel=omni",
--                                "portamento.mode=full_time"), a
--                                performance control as its CC sets it
--                                ("sustain=127", "mod_wheel=64": = only),
--                                or an effect's parameter ("reverb.level"),
--                                as lua/fx.lua names it

local native = require "native"

local M = {}

local N = native
local list = {}			-- name -> { fn, owner }

local function clamp(v, lo, hi)
	return v < lo and lo or v > hi and hi or v
end

function M.parse(spec)
	if type(spec) ~= "string" then return nil end
	local name, arg = spec:match("^%s*([%w_.]+)%s*:%s*(%S+)%s*$")
	if name then return name, tonumber(arg), arg end
	return spec:match("^%s*([%w_.]+)%s*$"), nil, nil
end

local builtin			-- name -> fn (below)

-- owner: default the script being loaded (hooks.owner)
function M.register(name, fn, owner)
	owner = owner or require("hooks").owner
	list[name] = fn and { fn = fn, owner = owner } or nil
end

-- A script's actions (scripts.unload): a built-in one it replaced is back
function M.remove_owner(owner)
	for name, a in pairs(list) do
		if a.owner == owner then
			list[name] = builtin[name] and { fn = builtin[name] } or nil
		end
	end
end

function M.list()
	local names = {}
	for name in pairs(list) do names[#names + 1] = name end
	table.sort(names)
	return names
end

function M.run(spec, steps)
	local name, amount, arg = M.parse(spec)
	local a = name and list[name]
	if not a then return false end
	a.fn(amount, steps, arg)
	return true
end

---------------------------------------------------------------------------
-- The built-in actions

local function volume(delta)
	local synth = require "synth"
	synth.master_volume_step(clamp(delta, -127, 127))
	synth.display_changed()
end

local function tune(cents)
	local tuning = require "tuning"
	tuning.offset(tuning.offset() + cents)
end

local function menu(event)
	return function() require("ui").menu_event(event) end
end

-- An encoder's steps as menu events, one a step
local function menu_steps(up, down)
	return function(_, steps)
		steps = steps or 1
		local ui = require "ui"
		for _ = 1, math.abs(steps) do ui.menu_event(steps > 0 and up or down) end
	end
end

-- set:PATH=V, set:PATH+N, set:PATH-N (above)
local function set_value(_, steps, arg)
	local path, op, text = (arg or ""):match("^([%w_.]+)([=+%-])(.+)$")
	if not path then
		print(("set: %q is not PATH=V, PATH+N or PATH-N"):format(tostring(arg)))
		return
	end
	local value = tonumber(text)
	if text == "true" or text == "false" then value = text == "true" end
	if value == nil then value = text end
	local step = op ~= "=" and type(value) == "number" and value * (steps or 1) * (op == "-" and -1 or 1)
	if op ~= "=" and not step then
		print(("set: %s: %s is not a number"):format(path, text))
		return
	end
	local fx = require "fx"
	local first, rest = path:match("^([%w_]+)%.(.+)$")
	if first and fx.find(first, rest) then
		local v = step and fx.get(first, rest) + step or value
		if not fx.set(first, rest, v) then print(("set: %s: %s is not a value"):format(path, tostring(v))) end
		return
	end
	-- the TGs: "tgN.path" one, "all.path" or "path" every one
	local tgs = {}
	local n = path:match("^tg(%d+)%.")
	if n then
		path = path:sub(#n + 4)
		tgs[1] = tonumber(n) - 1
	else
		path = path:gsub("^all%.", "")
		for tg = 0, N.md_tg_count() - 1 do tgs[#tgs + 1] = tg end
	end
	-- a performance control (as its MIDI CC sets it, 0-127): "sustain=127"
	-- (a TG setting of the same name, "detune", is the setting)
	local control = not require("perf").by_path[path] and require("midi").CCTargets[path]
	if control then
		if step or type(value) ~= "number" then
			print(("set: %s: a control takes =0..127"):format(path))
			return
		end
		for _, tg in ipairs(tgs) do control(tg, clamp(value, 0, 127), 0, 0) end
		return
	end
	-- a TG setting of the performance file, in its form ("voice=5",
	-- "channel=omni", "portamento.mode=full_time")
	local performance = require "performance"
	for _, tg in ipairs(tgs) do
		local v, ok, err = value, nil, nil
		if step then
			local now = performance.get_tg(tg, path)
			v = type(now) == "number" and now + step or nil
		end
		if v ~= nil then ok, err = performance.set_tg(tg, path, v) end
		if not ok then
			print(("set: %s"):format(err or path .. " is not a number"))
			return
		end
	end
	require("synth").parameter_changed()
end

local function select_performance(n)
	local performance = require "performance"
	if n and performance.valid(n - 1) then performance.select(n - 1)
	else print(("perf: %s is not a performance of the bank"):format(tostring(n))) end
end

local function select_bank(n)
	local performance = require "performance"
	if n and performance.bank_valid(n - 1) then
		performance.bank_select(n - 1)
		performance.first()
	else
		print(("perf_bank: %s is not a performance bank"):format(tostring(n)))
	end
end

local MenuEvents = { "select", "back", "home", "up", "down", "press_up", "press_down",
		     "program_up", "program_down", "bank_up", "bank_down", "tg_up", "tg_down" }

builtin = {
	mute = function() N.md_mute(N.md_mute(-1) == 1 and 0 or 1) end,
	mute_on = function() N.md_mute(1) end,
	mute_off = function() N.md_mute(0) end,
	volume_up = function(a) volume(a or 8) end,
	volume_down = function(a) volume(-(a or 8)) end,
	volume = function(a, steps) volume((steps or 1) * (a or 1)) end,
	tune_up = function(a) tune(a or 1) end,
	tune_down = function(a) tune(-(a or 1)) end,
	tune = function(a, steps) tune((steps or 1) * (a or 1)) end,
	tune_reset = function()
		local tuning = require "tuning"
		tuning.offset(tuning.base_offset())
	end,
	panic = function() require("midi").panic() end,
	menu = menu_steps("up", "down"),
	menu_press = menu_steps("press_up", "press_down"),
	reset = function() N.md_system_reset(0) end,
	safe_reset = function() N.md_system_reset(1) end,
	reboot = function() N.md_reboot() end,
	set = set_value,
	perf = select_performance,
	perf_bank = select_bank,
	checkpoint_save = function(a) require("checkpoint").save(a or 1) end,
	checkpoint_restore = function(a)
		local ok, err = require("checkpoint").load(a or 1)
		if not ok then print("checkpoint: " .. tostring(err)) end
	end,
}
for _, event in ipairs(MenuEvents) do builtin[event] = menu(event) end
for name, fn in pairs(builtin) do list[name] = { fn = fn } end

return M
