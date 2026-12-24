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
--     tunings = { [tg] = { [0] = Hz, ..., [127] = Hz } },   TGs not in
--                               equal temperament (tuning.set)
--     settings = { ["midi.program_change"] = false, ... } }   the settings
--                               changed since boot (config.set); restoring
--                               sets those and puts the others back as the
--                               settings file has them (what a script set
--                               is not kept, and stays while it is loaded)
--
--   checkpoint.take([o])         the configuration now. o.performance =
--                                false: all but its performance (the slow
--                                part, tens of ms with many TGs: a caller
--                                adds performance.capture() as
--                                cp.performance later, as the menus' undo
--                                does from the load job)
--   checkpoint.restore(cp [, done])   applies one: the performance over the
--                                next main-loop passes (as loading a file, with
--                                its fade; then done(ok, why)), the rest at once
--   checkpoint.save(slot)        take(), kept as slot (a number or a name)
--                                and written to SD:/checkpoints/<slot>.lua
--                                over the next main-loop passes (one
--                                being loaded: once it is)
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
local performance = require "performance"
local sched = require "sched"
local synth = require "synth"
local tuning = require "tuning"
local util = require "util"

local M = {}

M.Dir = "SD:/checkpoints"

local slots = {}                -- [slot] = a checkpoint, as kept

function M.take(o)
  local cp = {
    performance = not (o and o.performance == false) and performance.capture() or nil,
    master_volume = synth.master_volume(),
    tune_offset = tuning.offset(),
    settings = config.changes(),
  }
  for tg = 1, native.md_tg_count() do
    local t = tuning.custom(tg)
    if t then
      cp.tunings = cp.tunings or {}
      cp.tunings[tg] = t
    end
  end
  return cp
end

function M.restore(cp, done)
  if type(cp) ~= "table" or type(cp.performance) ~= "table" then
    return nil, "not a checkpoint"
  end
  for _, why in ipairs(config.restore(type(cp.settings) == "table" and cp.settings or {})) do
    fault.warn("checkpoint", why)
  end
  if type(cp.master_volume) == "number" then
    synth.set_master_volume(math.floor(cp.master_volume))
  end
  if type(cp.tune_offset) == "number" then tuning.set_offset(cp.tune_offset) end
  local tunings = type(cp.tunings) == "table" and cp.tunings or {}
  for tg = 1, native.md_tg_count() do
    local ok, why = tuning.set(tg, type(tunings[tg]) == "table" and tunings[tg] or nil)
    if not ok then fault.warn("checkpoint", ("TG%d's tuning: %s"):format(tg, tostring(why))) end
  end
  -- (a copy: scripts keep and change what they are given)
  performance.apply_table(util.copy(cp.performance), cp.where, done)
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
  if performance.loading() then         -- (half of each now: once it is loaded)
    sched.after(20, M.save, slot).keep = true
    return true
  end
  local cp = M.take()
  slots[slot] = cp
  lfs.mkdirs(M.Dir)
  -- a sector per main-loop pass (a card write can stall: performance.lua)
  performance.write_file(file, M.text(cp), function(ok)
    if not ok then fault.warn("checkpoint", file .. ": not written (kept until the next reset)") end
  end)
  return true
end

function M.load(slot)
  local file
  slot, file = path(slot)
  if not slot then return nil, file end
  local cp = slots[slot]
  if not cp then
    local text, err = datafile.read(file)
    if not text then return nil, ("%s: %s"):format(file, tostring(err)) end
    cp, err = datafile.run(text, file, {})
    if not cp then return nil, err end
    slots[slot] = cp
  end
  return M.restore(cp)
end

return M
