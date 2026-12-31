-- venue.lua: the venue EQ: an equalizer of the output for the room, after everything else.
--
-- It is the unit's, not a performance's: none changes it and none saves it. It comes after
-- the effects, the master volume and the recorder, so a recording is as it would be with none. The bands
-- are the effect eq's (audio/effect_eq.h): a low shelf, three peaks and a high shelf, each off at
-- 0 dB; with every one off it is out of the path. It is in the menus (Venue EQ), and each value is a target,
-- "venue_eq.low_gain" (targets.lua), for a CC or MIDI learn; not for a performance's modulation.
-- (On the headphones, the DAC and HDMI alike; not on a quad DAC's eight channels.)
--
--   venue.params          { name, min, max, default, step, unit, log, ... } each: fx.lua's of the eq, and
--                         "enabled", a switch: false plays without it, and keeps its values
--   venue.get(name), venue.set(name, v)   a value in its units (enabled: 0 or 1): what it is now; nil and why
--   venue.flat()          every gain 0 dB
--   venue.start()         the boot: as it was left
--
-- What is set is kept in M.File, M.SaveMs after the last change (not on a read-only card): a table,
-- { low_gain = -3, ... }, what is not at its default. One with a mistake in it is not lost: ownfile.lua.

local card = require "card"
local datafile = require "datafile"
local fault = require "fault"
local fx = require "fx"
local kinds = require "kinds"
local native = require "native"
local ownfile = require "ownfile"
local sched = require("sched").own
local synth = require "synth"

local M = {}

M.File = "SD:/venue-eq.lua"
M.SaveMs = 2000

M.params = {}
M.by = {}
local values = {}
for _, p in ipairs(fx.by_name.eq.params) do
  M.params[#M.params + 1], M.by[p.name], values[p.name] = p, p, p.default
end

-- To the audio core: with it switched off every band is flat
local function apply()
  for _, p in ipairs(M.params) do
    if p.name ~= "enabled" then
      local flat = values.enabled == 0 and p.name:match("_gain$")
      native.md_venue_eq_set(p.id, flat and 0 or values[p.name])
    end
  end
end

local saving
local function save()
  saving = nil
  if card.locked() then return end
  local t = {}
  for _, p in ipairs(M.params) do
    if values[p.name] ~= p.default then t[p.name] = kinds.from_number(p, values[p.name]) end
  end
  ownfile.save(M.File, "-- The venue EQ (venue.lua): an equalizer of the output for the room\nreturn "
    .. datafile.serialize(t, "") .. "\n")
end
local function changed()
  if saving then saving:cancel() end
  saving = sched.after(M.SaveMs, save)
  synth.parameter_changed()
end

-- What waits to be saved is so next (a reboot, which waits for it: card.lua)
function M.finish()
  if not saving then return end
  saving:cancel()
  save()
end

function M.get(name) return values[name] end

function M.set(name, v)
  local p = M.by[name]
  if not p then return nil, ("venue_eq.%s: no such value"):format(tostring(name)) end
  local x = fx.to_number(p, v)
  if x == nil then return nil, ("venue_eq.%s: %s is not a value of it"):format(name, tostring(v)) end
  if x == values[name] then return x end
  values[name] = x
  if name == "enabled" then apply()
  elseif values.enabled ~= 0 or not name:match("_gain$") then native.md_venue_eq_set(p.id, x) end
  changed()
  return x
end

function M.flat()
  for _, p in ipairs(M.params) do
    if p.name:match("_gain$") then M.set(p.name, 0) end
  end
end

function M.start()
  local t, why = ownfile.load(M.File, M.start)
  if why then fault.warn("venue", M.File .. ": " .. tostring(why)) end
  for _, p in ipairs(M.params) do
    local v = t and t[p.name]
    local x = v ~= nil and fx.to_number(p, v) or nil
    if v ~= nil and x == nil then
      ownfile.keep(M.File)
      fault.warn("venue", ("%s: %s = %s is not a value of it"):format(M.File, p.name, tostring(v)))
    end
    values[p.name] = x or p.default
  end
  for name in pairs(t or {}) do
    if not M.by[name] then
      ownfile.keep(M.File)
      fault.warn("venue", ("%s: %s: no such value"):format(M.File, tostring(name)))
    end
  end
  apply()
end

return M
