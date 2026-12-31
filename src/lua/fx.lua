-- fx.lua: the effects (src/core/effects.h) by name.
--
-- Each effect's parameters come from C++'s tables (audio/effect_param.h):
-- a name, range, default, menu step and unit, and for a choice its names
-- ("type": "plate" or "dattorro"; "enabled": a switch, "off,on"). Values
-- are in the parameter's own units (ms, Hz, dB, 0..1).
--
--   fx.get("delay", "level")           the value (nil: no such parameter)
--   fx.set("delay", "level", 0.3)      clamped, kept and applied; returns it
--                                      (nil and why: no such parameter, or
--                                      not a value of it). A choice takes
--                                      its name or number, a switch
--                                      true/false too.
--   fx.set_unit("delay", "level", x)   set from x, 0..1 across the range
--                                      (logarithmically for a log one):
--                                      a CC (midi.cc) or MIDI learn
--   fx.value("reverb", "type")         as a file has it: "plate", true, 0.3
--   fx.effects, fx.find(e, p)          the effects: { name, section, routed (in the
--                                      route), insert (from a bus to the same bus), params,
--                                      by = { [name] = param } }; a param:
--                                      { name, min, max, default, step, unit,
--                                      choices, log, switch, whole (it has the menu's steps
--                                      only: the phaser's stages) }, and a row of
--                                      kinds.lua's: { name, kind, default as a file has it }
--   fx.When[effect][param]             { choice = value }: the parameter does something only
--                                      while the effect's choice has that value (the
--                                      phaser's freq: while its type is "phaser"); the menus
--                                      show it only then
--   fx.label(name)                     a name as the menus show it
--                                      ("high_damp": "High damp"; M.Labels)
--   fx.text(param, v)                  a value as the menus show it
--   fx.step(param, v, up)              the next value up or down
--
-- The settings (each effect's section of config's: reverb, reverb.dattorro, delay
-- and so on) are the defaults; a performance overrides what it lists:
--
--   effects = { reverb = { size = 0.8, dattorro = { predelay = 20 } },
--               delay = { level = 0.3 } }
--
--   fx.start(cfg)           the route and the settings, applied (the boot)
--   fx.configure(cfg)       the settings, applied
--   fx.apply(over)          the settings with a performance's overrides
--   fx.overrides()          what differs from the settings
--   fx.saved()              what a save writes: what differs from the settings or from the
--                           built-in defaults (so it sounds the same on a Pi with other
--                           settings), with what the performance's file had that is not
--                           understood (kept.lua), unless it was set since
--   fx.watch()              looks every M.WatchMs for an effect the audio core
--                           had to clear, and says so
--
-- The route: the effects in order, each from one bus to another
-- (effects.h). The settings set it at the start (sound.effects_route), and
-- Lua at any time (a script may offer it in a menu):
--
--   fx.route {                         as fx.DefaultRoute is:
--       { effect = "drive", from = "main", to = "main" },
--       { effect = "reverb", from = "reverb", to = "main" },
--       ...
--   }
--   fx.route()              the route now, in that form
--   fx.DefaultRoute         the route without sound.effects_route

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local kinds = require "kinds"
local util = require "util"
local keep = require "kept"
local synth = require "synth"
local config = require "config"
local fault = require "fault"
local sched = require("sched").own
local log = util.logger("fx")

local M = {}

local FlagLog, FlagWhole = native.constants.FXFlagLog, native.constants.FXFlagWhole   -- (audio/effect_param.h)

M.When = {
  phaser = { freq = { type = "phaser" }, stages = { type = "phaser" }, delay = { type = "flanger" } },
}

M.DefaultRoute = {
  { effect = "drive", from = "main", to = "main" },
  { effect = "phaser", from = "main", to = "main" },
  { effect = "chorus", from = "main", to = "main" },
  { effect = "delay", from = "delay", to = "main" },
  { effect = "reverb", from = "reverb", to = "main" },
  { effect = "eq", from = "main", to = "main" },
  { effect = "stereo", from = "main", to = "main" },
  { effect = "compressor", from = "main", to = "main" },
}

-- floats from C++, as the tables wrote them (0.95f is 0.949999988)
local function tidy(x)
  return tonumber(("%.7g"):format(x))
end

local function split(s)
  local t = {}
  for part in s:gmatch("[^,]+") do t[#t + 1] = part end
  return t
end

M.effects = {}
M.by_name = {}
M.buses = {}                            -- [name] = id
M.bus_names = {}                        -- [id] = name

local values = {}                       -- [effect][param] = value (the setting)
local settings = {}                     -- [effect][param] = the settings' value

do
  local info = ffi.new("md_fx_param")
  local e = 0
  while true do
    local name = native.md_fx_name(e)
    if name == nil then break end
    local effect = { id = e, name = ffi.string(name),
         section = ffi.string(native.md_fx_section(e)), params = {}, by = {},
         routed = bit.band(native.md_fx_kind(e), 1) ~= 0, insert = bit.band(native.md_fx_kind(e), 2) ~= 0 }
    local p = 0
    while native.md_fx_param_info(e, p, info) ~= 0 do
      local param = {
        id = p, name = ffi.string(info.name),
        min = tidy(info.min), max = tidy(info.max), default = tidy(info.def),
        step = tidy(info.step), unit = ffi.string(info.unit),
        log = bit.band(info.flags, FlagLog) ~= 0, whole = bit.band(info.flags, FlagWhole) ~= 0,
      }
      if info.choices ~= nil then
        param.choices = split(ffi.string(info.choices))
        param.switch = param.choices[1] == "off" and param.choices[2] == "on"
            and #param.choices == 2
      end
      param[1], param[2] = param.name, param.switch and "bool" or param.choices and "choice" or "real"
      param[3] = kinds.from_number(param, param.default)
      effect.params[#effect.params + 1] = param
      effect.by[param.name] = param
      p = p + 1
    end
    M.effects[#M.effects + 1] = effect
    M.by_name[effect.name] = effect
    values[effect.name], settings[effect.name] = {}, {}
    for _, param in ipairs(effect.params) do
      values[effect.name][param.name] = param.default
      settings[effect.name][param.name] = param.default
    end
    e = e + 1
  end
  local b = 0
  while true do
    local name = native.md_fx_bus_name(b)
    if name == nil then break end
    M.buses[ffi.string(name)], M.bus_names[b] = b, ffi.string(name)
    b = b + 1
  end
end

function M.find(e, p)
  local effect = M.by_name[e]
  return effect, effect and effect.by[p]
end

-- The nearest value that param has (of one with whole steps, as C++ takes it: CEffects::Clamp)
local function on_step(param, v)
  if not param.whole then return v end
  return param.min + param.step * math.floor((v - param.min) / param.step + 0.5)
end

-- A value given for param, a file's or its number, as its number (nil: not one)
function M.to_number(param, v)
  if type(v) == "string" and param.switch then v = ({ off = false, on = true })[v:lower()] end
  v = kinds.taken(param, v)
  if v == nil then return nil end
  return on_step(param, kinds.to_number(param, v))
end

local function near(a, b)               -- (floats: equal to a part in 10^9)
  return math.abs(a - b) <= 1e-9 * math.max(1, math.abs(b))
end

function M.get(e, p)
  local _, param = M.find(e, p)
  if not param then return nil end
  return values[e][p]
end

function M.value(e, p)
  local _, param = M.find(e, p)
  if not param then return nil end
  return kinds.from_number(param, values[e][p])
end

-- Set and applied, unless it is the value already (force: applied anyway)
function M.set(e, p, v, force)
  local effect, param = M.find(e, p)
  if not param then return nil, ("%s.%s: not an effect's parameter"):format(tostring(e), tostring(p)) end
  local x = M.to_number(param, v)
  if x == nil then return nil, ("%s.%s: %s is not a value of it"):format(e, p, tostring(v)) end
  v = x
  if force or not near(v, values[e][p]) then
    values[e][p] = v
    native.md_fx_set(effect.id, param.id, v)
    synth.parameter_changed()
  end
  return v
end

function M.set_unit(e, p, x)
  local _, param = M.find(e, p)
  return M.set(e, p, param and kinds.from_unit(param, x))
end

-- A parameter's value as set_unit takes it (0..1), or nil
function M.get_unit(e, p)
  local _, param = M.find(e, p)
  return param and kinds.to_unit(param, M.value(e, p))
end

-- The table at path ("reverb.dattorro") of t, or nil
local function section(t, path)
  local v = util.lookup(t, path)
  return type(v) == "table" and v or nil
end

-- The settings (config.resolve's), applied. Every parameter is set, so
-- that C++ and Lua agree whatever came before.
function M.configure(cfg)
  for _, effect in ipairs(M.effects) do
    local t = section(cfg, effect.section) or {}
    for _, param in ipairs(effect.params) do
      local v = t[param.name] ~= nil and M.to_number(param, t[param.name]) or nil
      if v == nil then v = param.default end
      settings[effect.name][param.name] = v
      M.set(effect.name, param.name, v, true)
    end
  end
end

-- What the performance's effects table has that is not understood, or not as given (a
-- value past its range), for M.saved to put back (kept.lua)
local kept = nil

-- The settings with over's values (a performance's effects table, or
-- nil). Returns what over has that is not a parameter, or not a value of
-- one: { "delay.levle", ... }
function M.apply(over)
  local bad = {}
  kept = nil
  for _, effect in ipairs(M.effects) do
    local t = over and section(over, effect.section) or nil
    for _, param in ipairs(effect.params) do
      local v
      if t and t[param.name] ~= nil then
        local given = t[param.name]
        v = M.to_number(param, given)
        if v == nil then bad[#bad + 1] = effect.section .. "." .. param.name end
        if v == nil or type(given) == "number" and not near(v, on_step(param, given)) then
          kept = keep.add(kept, util.keys_of(effect.section .. "." .. param.name), given)
        end
      end
      M.set(effect.name, param.name, v == nil and settings[effect.name][param.name] or v)
    end
  end
  -- names that are not parameters (nor a section's, as reverb.dattorro)
  local function walk(t, path)
    for k, v in pairs(t) do
      local name = path == "" and tostring(k) or path .. "." .. tostring(k)
      local effect
      for _, e in ipairs(M.effects) do
        if e.section == path and e.by[k] then effect = e end
      end
      if not effect then
        local is_section = false
        for _, e in ipairs(M.effects) do
          if e.section == name then is_section = true end
        end
        if is_section and type(v) == "table" then
          walk(v, name)
        else
          bad[#bad + 1] = name
          local keys = util.keys_of(path)
          keys[#keys + 1] = k
          kept = keep.add(kept, keys, v)
        end
      end
    end
  end
  if type(over) == "table" then walk(over, "") end
  keep.settle(kept, M.overrides() or {})
  table.sort(bad)
  return bad
end

-- The parameters' values as a file has them, those for which fn(value, param, the settings'
-- value) is true: { reverb = { size = 0.8, dattorro = {...} }, ... }
local function values_that(fn)
  local out = {}
  for _, effect in ipairs(M.effects) do
    for _, param in ipairs(effect.params) do
      local v = values[effect.name][param.name]
      if fn(v, param, settings[effect.name][param.name]) then
        util.put(out, effect.section .. "." .. param.name, kinds.from_number(param, v))
      end
    end
  end
  return out
end

-- What differs from the settings, or nil if nothing does
function M.overrides()
  local out = values_that(function(v, _, setting) return not near(v, setting) end)
  return next(out) ~= nil and out or nil
end

-- The performance's own: these, and what its file had that is not understood
local function own()
  local out = M.overrides() or {}
  keep.merge(kept, out)
  return out
end

-- out with the performance's own over it
local function with_own(out)
  local function over(t, from)
    for k, v in pairs(from) do
      if type(t[k]) == "table" then
        if type(v) == "table" then over(t[k], v) end
      else
        t[k] = v
      end
    end
  end
  over(out, own())
  return out
end

-- What a performance saves of them. (What is at a setting that is not the built-in default is
-- written too: another Pi's setting is another)
function M.saved()
  local out = with_own(values_that(function(v, param) return not near(v, param.default) end))
  return next(out) ~= nil and out or nil
end

-- Every parameter's value, and what is not understood: for a program that has not the
-- settings (the patch editor's file)
function M.whole()
  return with_own(values_that(function() return true end))
end

-- The settings' value of a parameter
function M.setting(e, p)
  local _, param = M.find(e, p)
  if not param then return nil end
  return settings[e][p]
end

-- The longest route: each effect once at most
M.MaxRouteSteps = 0
for _, e in ipairs(M.effects) do
  if e.routed then M.MaxRouteSteps = M.MaxRouteSteps + 1 end
end
M.Fixed = { MaxRouteSteps = true }      -- (modules may not set it: main.set_constants)
local route_buf = ffi.new("uint8_t[?]", 3 * M.MaxRouteSteps)

-- Sets the route (steps: { { effect = , from = , to = }, ... }) and
-- returns true, or returns nil and why not; with no steps, returns the
-- route now
function M.route(steps)
  local max = M.MaxRouteSteps
  if steps == nil then
    local n = native.md_fx_route_get(route_buf, max)
    local out = {}
    for i = 0, math.min(n, max) - 1 do
      local e = M.effects[route_buf[3 * i] + 1]
      out[#out + 1] = { effect = e and e.name or tostring(route_buf[3 * i]),
            from = M.bus_names[route_buf[3 * i + 1]],
            to = M.bus_names[route_buf[3 * i + 2]] }
    end
    return out
  end
  if type(steps) ~= "table" or #steps > max then return nil, ("up to %d steps"):format(max) end
  for i, s in ipairs(steps) do
    local ok = type(s) == "table"
    -- (named, or { effect, from, to })
    local effect = ok and M.by_name[s.effect or s[1]]
    local from, to = ok and M.buses[s.from or s[2]], ok and M.buses[s.to or s[3]]
    if not effect or not from or not to then
      local names = {}
      for b = 0, #M.bus_names do names[#names + 1] = M.bus_names[b] end
      return nil, ("step %d: { effect = , from = , to = } or { effect, from, to } (buses: %s)"):format(i, table.concat(names, ", "))
    end
    if not effect.routed then return nil, ("step %d: %s is not in a route (it goes with another)"):format(i, effect.name) end
    if effect.insert and from ~= to then
      return nil, ("step %d: %s changes a bus in place: from a bus to the same bus"):format(i, effect.name)
    end
    for j = 1, i - 1 do
      if route_buf[3 * (j - 1)] == effect.id then return nil, ("step %d: %s is in the route already"):format(i, effect.name) end
    end
    route_buf[3 * (i - 1)], route_buf[3 * (i - 1) + 1], route_buf[3 * (i - 1) + 2] =
      effect.id, from, to
  end
  if native.md_fx_route_set(route_buf, #steps) == 0 then
    return nil, "not a route (core/effects.h)"
  end
  return true
end

-- The route the settings give (sound.effects_route, else M.DefaultRoute).
-- One that is not valid is said; at the start the default is used, later
-- the route stays as it was.
local function apply_route(cfg, start)
  local ok, err = M.route(cfg.sound.effects_route or M.DefaultRoute)
  if ok then return end
  fault.warn("sound.effects_route", err .. (start and ": the default route is used" or ": not changed"))
  if start then M.route(M.DefaultRoute) end
end

-- The boot's (synth.boot): the route and the effects' settings
function M.start(cfg)
  apply_route(cfg, true)
  M.configure(cfg)
end

-- An effect given a sound that is not a number (a fault in it or in the
-- engine), or a TG's filter that made one, would keep it, silent, for ever: the audio core clears it. That is
-- heard as a drop-out, so it is said: a problem the first time, then a line.
M.WatchMs = 10000
local cleared = native.md_fx_not_finite()       -- (the chunks so far; a full reset keeps them)
local watching, told = nil, false

function M.check_cleared()
  local n = native.md_fx_not_finite()
  if n == cleared then return end
  local text = ("an effect or a TG's filter had a sound that is not a number, and was cleared (chunks: %d)"):format(n - cleared)
  cleared = n
  if told then log.warn("%s", text) else fault.warn("fx", text) end
  told = true
end

function M.watch()
  if watching then return end
  watching = sched.every(M.WatchMs, function() fault.call("fx", M.check_cleared) end)
end

-- The settings this module applies at once when they change (config.set)
local on_change = config.on_change
local sections, seen = {}, {}           -- (each effect's top section: reverb.dattorro is reverb's)
for _, e in ipairs(M.effects) do
  local top = e.section:match("^[^.]+")
  if not seen[top] then sections[#sections + 1], seen[top] = top, true end
end
on_change(sections, function(cfg)
  local over = own()            -- the performance's own values stay (not what a save writes:
                                -- a value that is the setting's is to follow it)
  M.configure(cfg)
  M.apply(over)
end)
on_change("sound.effects_route", function(cfg) apply_route(cfg) end)


---------------------------------------------------------------------------
-- How the menus show and step the parameters

M.Labels, M.label = kinds.Labels, kinds.label

-- A value as the display shows it: a choice's name, else the number (as
-- many places as the step has; log steps: 3 figures) and the unit
-- Whether v shows in per cent: an amount, 1 = 100% (the files have the number)
function M.percent(param)
  return not param.switch and not param.choices and not param.log and param.unit == "" and param.step < 1
end

function M.text(param, v)
  if param.switch then return v >= 0.5 and "On" or "Off" end
  if param.choices then return M.label(param.choices[v + 1] or tostring(v)) end
  if M.percent(param) then
    return kinds.with_unit(("%.4g"):format(v * 100), "%")
  end
  local text
  if param.log then
    local a = math.abs(v)
    text = a >= 100 and ("%d"):format(math.floor(v + 0.5))
      or a >= 10 and ("%.1f"):format(v) or ("%.2f"):format(v)
  else
    local places = 0
    local st = param.step
    while places < 4 and math.abs(st - math.floor(st + 0.5)) > 1e-6 do
      st = st * 10
      places = places + 1
    end
    text = ("%." .. places .. "f"):format(v)
  end
  if text:match("%.") then text = text:gsub("0+$", ""):gsub("%.$", "") end
  return kinds.with_unit(text, param.unit)
end

-- The next value up or down: on the step's grid (a value between steps
-- goes to the next one), or (log) times or over the step's ratio, to 3
-- figures; held to the range
function M.step(param, v, up)
  local n
  if param.log then
    n = up and v * param.step or v / param.step
    local r = tonumber(("%.3g"):format(n))
    if (up and r > v) or (not up and r < v) then n = r end
  else
    local q = v / param.step
    n = (up and math.floor(q + 1e-6) + 1 or math.ceil(q - 1e-6) - 1) * param.step
  end
  return util.clamp(n, param.min, param.max)
end

return M
