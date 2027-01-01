-- checkpoint.lua: the whole configuration as data, to keep and restore
-- (on a button, from a script, over MIDI with a script's handler).
--
-- A checkpoint is a plain table, so it can be printed, changed, written
-- out or made by a script:
--
--   { performance = { ... },    a performance file's table (every TG, the
--                               effects, routing, responses, voices: as
--                               performance.capture() gives it)
--     where = performance.where()'s, if a caller put it there (the menus'
--                               undo): the current performance and its file
--                               go back too; else they stay (a slot's)
--     master_volume = 0-127,
--     tune_offset = cents,      every TG (tuning.offset)
--     tunings = { [tg] = { [0] = Hz, ..., [127] = Hz } },   TGs that
--                               tuning.set gave one
--     settings = { ["midi.program_change"] = false, ... } }   the settings
--                               changed since boot (config.set); restoring
--                               sets those and puts the others back as the
--                               settings file has them (what a script set
--                               is not kept, and stays while it is loaded)
--
-- What a checkpoint leaves out (settings, master_volume, tune_offset) stays as it is, and the tunings if they are
-- false: the menus' undo of a load has only what a load changes.
--
--   checkpoint.take([o])         the configuration now. Tens of ms with many
--                                TGs: in a job, o.step (jobs.pause) is called
--                                often, to do it in steps
--   checkpoint.restore(cp [, done [, before]])   applies one: the performance over the
--                                next main-loop passes (as loading a file, with
--                                its fade; before and done(ok, why) as performance.apply_table
--                                has them), the rest at once
--   checkpoint.save(slot)        take(), kept as slot (a number or a name)
--                                and written to SD:/checkpoints/<slot>.lua,
--                                over the next main-loop passes (after what was
--                                asked for before it: a load, whole)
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
local native = require "native"
local config = require "config"
local fault = require "fault"
local files = require "files"
local jobs = require "jobs"
local performance = require "performance"
local synth = require "synth"
local tuning = require "tuning"
local util = require "util"

local hooks = require "hooks"

local M = {}

M.Dir = "SD:/checkpoints"

local slots = {}                -- [slot] = a checkpoint, as kept
-- SHARED: a save that waits and a restore asked for meanwhile (2: restored once it is made); guard: one context: the main loop
local making = {}               -- [slot] = the latest that is being made: {}, or { restore = true }: and is to be restored then

-- One that was sent over FTP is read when it is next asked for
hooks.on("file.changed", function(file)
  local slot = file:sub(1, #M.Dir + 1):lower() == M.Dir:lower() .. "/" and file:sub(#M.Dir + 2):match("^(.*)%.%w+$")
  for name in pairs(slot and slots or {}) do
    if name:lower() == slot:lower() then slots[name] = nil end          -- (FAT's names)
  end
end, { name = "checkpoint", owner = false })

function M.take(o)
  local cp = {
    performance = performance.capture(o and o.step),
    master_volume = synth.master_volume(),
    tune_offset = tuning.offset(),
    settings = config.changes(),
  }
  for tg = 1, native.md_tg_count() do
    local t = tuning.given(tg)          -- (the performance's own are in it)
    if t then
      cp.tunings = cp.tunings or {}
      cp.tunings[tg] = t
    end
  end
  return cp
end

function M.restore(cp, done, before)
  if type(cp) ~= "table" or type(cp.performance) ~= "table" then
    return nil, "not a checkpoint"
  end
  if type(cp.settings) == "table" then
    for _, why in ipairs(config.restore(cp.settings)) do fault.warn("checkpoint", why) end
  end
  if type(cp.master_volume) == "number" then
    synth.set_master_volume(math.floor(cp.master_volume))
  end
  if type(cp.tune_offset) == "number" then tuning.set_offset(cp.tune_offset) end
  local tunings = type(cp.tunings) == "table" and cp.tunings or {}
  for tg = 1, cp.tunings == false and 0 or native.md_tg_count() do
    local ok, why = true, nil
    if type(tunings[tg]) == "table" then ok, why = tuning.set(tg, tunings[tg]) else tuning.clear(tg) end
    if not ok then fault.warn("checkpoint", ("TG%d's tuning: %s"):format(tg, tostring(why))) end
  end
  -- (a copy: scripts keep and change what they are given)
  performance.apply_table(util.copy(cp.performance), cp.where, done, before)
  synth.display_changed()
  return true
end

function M.text(cp)
  return "-- MiniDexed checkpoint\nreturn " .. datafile.serialize(cp) .. "\n"
end

-- A slot's key (1 and "1" are one slot) and file; or nil and why
local function path(slot)
  local name = tostring(slot or 1)
  if not name:match("^[%w_%-]+$") then return nil, "a checkpoint slot is a number or a name" end
  return name, M.Dir .. "/" .. name .. ".lua"
end

function M.save(slot)
  local file
  slot, file = path(slot)
  if not slot then return nil, file end
  local this = {}
  making[slot] = this
  return jobs.write_file(file, function()
    local cp = M.take { step = jobs.pause "checkpoint" }
    slots[slot] = cp
    if making[slot] == this then making[slot] = nil end
    if this.restore then M.restore(cp) end
    files.beside(lfs.mkdirs, M.Dir)
    return M.text(cp)
  end, function(ok)
    if making[slot] == this then making[slot] = nil end
    if not ok then fault.warn("checkpoint", file .. ": not written (kept until the next reset)") end
  end)
end

function M.load(slot)
  local file
  slot, file = path(slot)
  if not slot then return nil, file end
  if making[slot] then                  -- (asked for right after the save: that one)
    making[slot].restore = true
    return true
  end
  local cp = slots[slot]
  if not cp then
    local text, err = datafile.read(file)
    if not text then return nil, ("%s: %s"):format(file, tostring(err)) end
    cp, err = datafile.run(text, file, {})
    if not cp then return nil, err end
    local ok, why = M.restore(cp)
    if ok then slots[slot] = cp end     -- (one that is no checkpoint may be mended yet)
    return ok, why
  end
  return M.restore(cp)
end

return M
