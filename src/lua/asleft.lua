-- asleft.lua: the box starts as it was left: the settings that were changed in the menus (the PCCH, the
-- Clock, how the recorder records) and the master volume, kept on the card in M.File.
--
--   asleft.start()           the boot, before the modules take their settings: what was left, over the
--                            settings file's. Not in a safe boot
--   asleft.set(path, value [, may])   config.set, kept: what a menu does with a setting. "live", "reboot" (that
--                            is not kept), or nil and why. may(): asked once it is set, false if it is not to be
--                            kept (what was kept before is)
--   asleft.finish()          what waits to be written is so next (a reboot, which waits for it: card.lua; a performance
--                            saved, as many a box is turned off just after: performance.lua)
--
-- The later one counts: beside each value is what the settings file had then. When the file has another by the
-- next start, somebody has changed it since: the file's counts, and what was left is forgotten.
--
-- The volume is kept whoever moved it, a knob, MIDI or OSC, once it has stayed the same for M.SettledMs; not 0, which
-- is a box turned off, or a fade's end. The box starts no louder than sound.start_limit, or than
-- sound.master_volume where that is more: a box turned up on one stage is not to hurt in the next room. With
-- a limit of 0 it always starts at sound.master_volume.
--
-- But for finish, the card is written only while no note sounds and none has for M.QuietMs, in steps (ownfile.lua): a card may pause for
-- seconds in a write, and the notes would wait. In such a moment, what could not be written before (any of ownfile.lua's
-- files) is tried again. A power cut leaves the old file or the new. Not in a boot.mode
-- but normal: the box starts as it was left before, what the menus change lasts till power off, and they say so.

local card = require "card"
local config = require "config"
local datafile = require "datafile"
local fault = require "fault"
local native = require "native"
local ownfile = require "ownfile"
local sched = require("sched").own
local synth = require "synth"
local log = require("util").logger "as left"

local M = {}

M.File = "SD:/as-left.lua"
M.LookMs = 1000
M.SettledMs = 10000
M.QuietMs = 5000

local Volume = "sound.master_volume"
local left, instead_of = {}, {}         -- [path] = its value; the settings file's then (nil: it had none)
local started = false                   -- false: a safe boot, which leaves the file as it is
local unwritten = false
local looks                             -- (the task)
local seen, since, loud_at = nil, 0, 0  -- the volume at the last look, since when; when a note last sounded

local function keep(path, value)
  local given = config.given(path)
  if value == given then value = nil end        -- (as the file has it: nothing to keep)
  if value == nil then given = nil end          -- (false is a value)
  if left[path] == value and instead_of[path] == given then return end
  left[path], instead_of[path] = value, given
  unwritten = started
end

function M.set(path, value, may)
  local how, why = config.set(path, value)
  if how == "live" and (not may or may()) then keep(path, config.asked(path)) end
  return how, why
end

local function keep_volume(v)
  if v > 0 and config.get "sound.start_limit" > 0 then keep(Volume, v) end
end

local function text()
  return "-- What was set in the menus, and the volume, as the box was left (asleft.lua). Each counts until minidexed.lua has\n"
    .. "-- another value for it than it had then (instead_of). Without this file, minidexed.lua alone counts.\n"
    .. "return " .. datafile.serialize({ left = left, instead_of = instead_of }, "") .. "\n"
end

local function sounding()
  for tg = 1, native.md_tg_count() do
    if synth.voice_count(tg) > 0 then return true end
  end
  return false
end

-- What is to be written, and what failed before: if that is due again (now: all of it)
-- STEPS: 1 a job is asked for, 2 it writes the file (ownfile.save); cut after 1: the box starts as it was left before; retry: ownfile.again
local function write(now)
  if card.mode() ~= "normal" then return end
  if unwritten then ownfile.save(M.File, text()) end
  unwritten = false
  ownfile.again(now)
end

-- Every M.LookMs
function M.look()
  local now, v = sched.now() / 1000, synth.master_volume()
  if v ~= seen then seen, since = v, now end
  if now - since >= M.SettledMs then keep_volume(v) end
  local loud = sounding()
  if loud then loud_at = now end        -- (also with nothing to write: something may be to, as it ends)
  if not loud and now - loud_at >= M.QuietMs then write() end
end

function M.finish()
  keep_volume(synth.master_volume())
  write(true)
end

function M.start()
  left, instead_of, unwritten = {}, {}, false
  started = native.md_boot_level() == 0 and not native.safe
  if not started then return end
  local t, why = ownfile.load(M.File)
  if why then fault.warn("as left", M.File .. ": " .. tostring(why)) end
  local was = t and type(t.instead_of) == "table" and t.instead_of or {}
  for path, value in pairs(t and type(t.left) == "table" and t.left or {}) do
    if type(path) ~= "string" then
      ownfile.keep(M.File)
      fault.warn("as left", ("%s: [%s]: not a setting's name"):format(M.File, tostring(path)))
    elseif config.given(path) ~= was[path] then
      log("%s: as the settings file has it now, not as it was left (%s)", path, tostring(value))
      unwritten = true
    else
      local v, limit = value, config.get("sound.start_limit")
      if path == Volume and type(v) == "number" then
        v = limit > 0 and math.min(v, math.max(limit, config.given(Volume))) or config.given(Volume)
      end
      local ok, err = config.start_with(path, v)
      if ok then left[path], instead_of[path] = value, was[path]
      else
        ownfile.keep(M.File)
        fault.warn("as left", ("%s: %s"):format(M.File, tostring(err)))
      end
    end
  end
  seen, since = nil, 0
  if looks then looks:cancel() end
  looks = sched.every(M.LookMs, function() fault.call("as left", M.look) end)
end

return M
