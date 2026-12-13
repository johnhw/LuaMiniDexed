-- checkpoint.lua: the whole configuration as data, to keep and restore
-- (on a button, from a script, over MIDI with a script's handler).
--
-- A checkpoint is a plain table, so it can be printed, changed, written
-- out or made by a script:
--
--   { performance = { ... },    a performance file's table (every TG, the
--                               effects, routing, responses, voices: as
--                               performance.capture() gives it)
--     master_volume = 0-127,
--     tune_offset = cents,      every TG (tuning.offset)
--     tunings = { [tg] = { [0] = Hz, ..., [127] = Hz } },   TGs not in
--                               equal temperament (tuning.set)
--     settings = { ["midi.program_change"] = false, ... } }   the settings
--                               changed since boot (config.set); restoring
--                               sets those and puts the others back as the
--                               settings file has them
--
--   checkpoint.take()            the configuration now
--   checkpoint.restore(cp)       applies one: the performance over the next
--                                main-loop passes (as loading a file, with
--                                its fade), the rest at once
--   checkpoint.save(slot)        take(), kept as slot (a number or a name)
--                                and written to SD:/checkpoints/<slot>.lua
--                                over the next main-loop passes
--   checkpoint.load(slot)        restores slot: as kept, else from its file.
--                                true, or nil and an error
--   checkpoint.text(cp)          as Lua source (what save writes)
--
-- It is the configuration only: not the notes sounding, the controllers'
-- positions, the settings that apply only from the next boot, or the
-- scripts loaded (a script keeps its own settings in a
-- performance with the hooks performance.save and performance.load).
-- Actions (buttons, encoders: actions.lua): checkpoint_save:N and
-- checkpoint_restore:N (N: the slot, 1 if not given).

local datafile = require "datafile"
local lfs = require "lfs"
local N = require "native"

local M = {}

M.Dir = "SD:/checkpoints"

local slots = {}		-- [slot] = a checkpoint, as kept

function M.take()
	local tuning = require "tuning"
	local cp = {
		performance = require("performance").capture(),
		master_volume = require("synth").master_volume_step(0),
		tune_offset = tuning.offset(),
		settings = require("config").changes(),
	}
	for tg = 0, N.md_tg_count() - 1 do
		local t = tuning.custom(tg)
		if t then
			cp.tunings = cp.tunings or {}
			cp.tunings[tg] = t
		end
	end
	return cp
end

function M.restore(cp)
	if type(cp) ~= "table" or type(cp.performance) ~= "table" then
		return nil, "not a checkpoint"
	end
	local synth = require "synth"
	local tuning = require "tuning"
	local config = require "config"
	local settings = type(cp.settings) == "table" and cp.settings or {}
	for path in pairs(config.changes()) do		-- back to the file's
		if settings[path] == nil then config.set(path, nil) end
	end
	for path, v in pairs(settings) do
		local ok, err = config.set(path, v)
		if not ok then print("checkpoint: " .. err) end
	end
	if type(cp.master_volume) == "number" then
		synth.master_volume_step(math.floor(cp.master_volume) - synth.master_volume_step(0))
	end
	if type(cp.tune_offset) == "number" then tuning.offset(cp.tune_offset) end
	local tunings = type(cp.tunings) == "table" and cp.tunings or {}
	for tg = 0, N.md_tg_count() - 1 do
		tuning.set(type(tunings[tg]) == "table" and tunings[tg] or nil, tg)
	end
	require("performance").apply_table(cp.performance)
	synth.display_changed()
	return true
end

function M.text(cp)
	return "-- MiniDexed checkpoint\nreturn " .. datafile.serialize(cp) .. "\n"
end

local function path(slot)
	local name = tostring(slot)
	assert(name:match("^[%w_%-]+$"), "a checkpoint slot is a number or a name")
	return M.Dir .. "/" .. name .. ".lua"
end

function M.save(slot)
	slot = slot or 1
	local file = path(slot)
	local cp = M.take()
	slots[slot] = cp
	if not lfs.attributes(M.Dir) then lfs.mkdir(M.Dir) end
	-- a sector per main-loop pass (a card write can stall: performance.lua)
	require("performance").write_file(file, M.text(cp), function(ok)
		if not ok then print(("checkpoint: %s: not written (kept until the next reset)"):format(file)) end
	end)
	return true
end

function M.load(slot)
	slot = slot or 1
	local cp = slots[slot]
	if not cp then
		local file = path(slot)
		local text, err = datafile.read(file)
		if not text then return nil, ("%s: %s"):format(file, tostring(err)) end
		cp, err = datafile.run(text, file, {}, { max_instructions = require("perf").MaxInstructions })
		if not cp then return nil, err end
		slots[slot] = cp
	end
	return M.restore(cp)
end

return M
