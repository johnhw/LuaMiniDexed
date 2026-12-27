-- targets.lua: what a CC (midi.cc), MIDI learn, an action (set:PATH) or a
-- script can move, named one way:
--
--   "cutoff", "pitch_bend.range"   a TG setting of the performance file
--                                  (perf.tg_schema), on the TGs in question
--   "sustain", "mod_wheel", ...    a performance control (M.Controls), 0-127
--   "voice.algorithm", "op3.level" a parameter of the TG's voice, as the
--                                  synth core names them (dx7voice.lua: in a
--                                  voice table's numbers, algorithm
--                                  1-32, op1.detune -7..7); a switch 0 or
--                                  1, a choice its place from 0, or by
--                                  name with set ("op1.mode=fixed")
--   "pitch_bend", "op2.amount",    the engine's own (no setting): the wheel
--   "master_volume"                (-1 to 1), the core's (a wave's amount moved
--                                  from the voice's, -99 to 99), the master
--                                  volume (0-127)
--   "macro1" ... "macro8"          a macro (0-127: modmatrix.lua's; its name is not one)
--   "tg3.cutoff", "all.cutoff"     TG 3's, every TG's (any of the above)
--   "reverb.size", "eq.low_gain"   an effect parameter (fx.lua); the master
--                                  compressor's: "master.compressor.ratio"
--                                  ("compressor.ratio" is a TG's)
--   "venue_eq.low_gain"            the venue EQ's (venue.lua)
--   "performance.select_channel"   a setting (configschema.lua), as
--                                  config.set changes it
--
-- Every name means the same, in the same units, wherever it is used: a
-- CC, MIDI learn, an action, a curve (curves.lua: the targets with an
-- audio-rate form: every numeric TG setting the engine takes, pitch_bend,
-- the amounts, master_volume, the effects' parameters) and a modulation
-- route (modmatrix.lua: any numeric target).
--
--   targets.find(path)    a target, or nil and why: { path, name, kind =
--                         "setting", "control", "engine", "voice",
--                         "effect", "venue", "macro" or "config", tg = n | "all" | nil
--                         (per-TG kinds), min, max (numbers: their range;
--                         whole: integers; log: its steps are ratios; choice: a
--                         switch, or a place in a list), curve (the audio-rate form),
--                         fixed (true: a modulation route may not move it),
--                         part (a parameter of one of several parts alike of the
--                         voice: { n, label = "OP2", prefix = "op2." }) and key
--                         (one name for that parameter of them all, "op.level",
--                         layout.Looks'),
--                         get = fn(tg) -> value, the setting, always; set = fn(tg, value) ->
--                         true or nil, why; move = fn(tg, value), if a route can move it and it
--                         has no curve: heard, and seen by no get, menu or file, until value nil;
--                         a set ends it too, and what goes on moving it moves it again; from_cc = fn(v 0-127) -> value }
--                         (tg is ignored by the kinds that are not per
--                         TG). A name may be both a setting and a control
--                         ("detune"): a CC moves the control, set:PATH the
--                         setting.
--   targets.at(t, tg)     t as it is on that TG: a parameter of the synth it plays, with its
--                         own range (two synths may have one of the same name); t itself, if it is
--                         the same on all. nil and why, if that synth has none. find gives
--                         that of the TG its path names, else that of the first synth that has it: ask at
--                         before t.min, t.max, t.whole, t.curve, from_file or from_cc are used for a TG
--   targets.of_cores(names)   a target that is another on each synth: names[core] = its path there
--   targets.value(t, tg [, v])   t's value as a file has it ("lowpass", true),
--                         where get gives a voice's and an effect's as a
--                         number (v: that number, if it is known)
--   targets.from_file(t, v)   the other way: what t.set takes for v, as a file
--                         has it, kept to its range; nil and why if v is not a
--                         value of it. (A number is no choice's place here.)
--                         A target of these kinds has to_file and from_file
--   targets.from_unit(t, x [, of])   the value a part x of 0 to 1 (0 to of) of its range is, as
--                         t.set takes it; nil if it has no range
--   targets.to_unit(t, v [, of])   the other way, for a number (v: as t.get gives it)
--   targets.applied(t, tg)   t's value as it is heard now, a curve or a move and all (nil: not known)
--   targets.curve(t, tg)  t's audio-rate form: the curve's id, the
--                         engine's argument and the scale; nil if none
--   targets.cc(t)         t moved by a CC's value (0-127): fn(tg, v,
--                         tg_channel, channel) for a TG target of the CC's
--                         channel, else fn(v); nil if a CC cannot move it
--   targets.position(t)   t's value now as a CC's 0-127 (the value a CC
--                         would set it to), or nil if it is not known
--                         (a control: the engine keeps it); TG 1's for
--                         "all."
--   targets.moved(t, tg)  a CC (the CC map, MIDI learn) moved t, on TG tg
--                         (nil: not a TG's; "all"): runs the hook point
--                         target.moved (t, tg) (the menus show it), unless
--                         t is a playing control (the mod wheel, a pedal:
--                         t.control) or the pitch bend
--   targets.Control       the engine's performance control ids
--                         (md_tg_control), by name: sustain, sostenuto,
--                         hold, panic, notes_off, mod_wheel,
--                         breath_control, foot_control, aftertouch, refresh
--   targets.Pedals        the controls that hold notes: { "sustain",
--                         "sostenuto", "hold" } (released when a TG's
--                         notes must end, or a CC that was one is learnt)

local ffi = require "ffi"
local native = require "native"
local channels = require "channels"
local config = require "config"
local curves = require "curves"
local fault = require "fault"
local hooks = require "hooks"
local perffile = require "perffile"
local util = require "util"
local cores = require "cores"
-- Fx, synth, venue and modmatrix are required where used, as they require this module.

local floor = math.floor
local M = {}

-- The control ids, from C++ (CMiniDexed::TTGControl)
M.Control = {}
do
  local i = 0
  while true do
    local name = native.md_tg_control_name(i)
    if name == nil then break end
    M.Control[ffi.string(name)] = i
    i = i + 1
  end
end
local C = M.Control
local md_tg_control = native.md_tg_control

M.Pedals = { "sustain", "sostenuto", "hold" }

local function S() return require "synth" end   -- (synth.lua requires midi.lua, which requires this)

-- x from in_lo..in_hi spread over lo..hi, to the nearest whole number
-- (a CC's 0-127 to a parameter's range: the ends meet the ends)
local function spread(x, in_lo, in_hi, lo, hi)
  return floor(lo + (x - in_lo) * (hi - lo) / (in_hi - in_lo) + 0.5)
end
M.spread = spread

-- The handlers get more arguments than the C functions take (an error for
-- the FFI): these take just (tg, value)
local function tgv(name)
  return function(tg, v) S()[name](tg, v) end
end
local function param(name)              -- an engine parameter (synth.param)
  return function(tg, v) S().param(tg, name, v) end
end
local function control(kind)
  return function(tg, v) md_tg_control(tg, kind, v) end
end
local function refresh(kind)            -- a controller the voice follows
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
  mod_wheel = refresh(C.mod_wheel),
  breath_control = refresh(C.breath_control),
  foot_control = refresh(C.foot_control),
  expression = param "expression",
  bank_msb = tgv "bank_msb",
  bank_lsb = tgv "bank_lsb",
  sustain = switch(control(C.sustain)),
  sostenuto = switch(control(C.sostenuto)),
  hold = switch(control(C.hold)),
  ["portamento.switch"] = switch(param "portamento.switch"),
  detune = function(tg, v)      -- 0 is none; 1..127 is -99..99 cents
    local detune = perffile.by_path.detune   -- (its range)
    S().param(tg, "detune", v == 0 and 0 or spread(v, 1, 127, detune.min, detune.max))
  end,
}

-- A value from a CC's 0-127, for a row of a schema ({ path, kind, default,
-- min, max, choices }: perffile.lua's, configschema.lua's): a number scaled to
-- its range, a switch on from 64, a choice or a channel spread over the
-- values; nil if a CC cannot give it one
local function from_cc(row)
  local kind = row[2]
  if kind == "bool" then
    return function(v) return v >= 64 end
  elseif kind == "choice" then
    local list = row.choices
    return function(v) return list[floor(v * #list / 128) + 1] end
  elseif kind == "channel" then
    local list = channels.All
    return function(v) return list[floor(v * #list / 128) + 1] end
  elseif (kind == "number" or kind == "voice" or kind == "real") and row.min and row.max then
    local range = { min = row.min, max = row.max, whole = kind ~= "real" }
    return function(v) return M.from_unit(range, v, 127) end
  end
end

-- A value from a part of a target's range, and back: the one place for it, but for a CC's switches and
-- choices of a setting (above: each choice has as many of the 128 values as any other) and the few
-- targets with a centre (their from_cc)
function M.from_unit(t, x, of)
  of = of or 1
  local kind = t.row and t.row[2]
  if kind == "bool" then return x >= of / 2 end
  if kind == "choice" or kind == "channel" then
    local list = kind == "choice" and t.row.choices or channels.All
    return list[floor(x * (#list - 1) / of + 0.5) + 1]
  end
  if not t.min or not t.max then return nil end
  local v = t.log and t.min * (t.max / t.min) ^ (x / of) or t.min + x * (t.max - t.min) / of
  return t.whole and floor(v + 0.5) or v
end

function M.to_unit(t, v, of)
  if type(v) ~= "number" or not t.min or not t.max or t.max <= t.min then return nil end
  if t.log then return math.log(v / t.min) / math.log(t.max / t.min) * (of or 1) end
  return (v - t.min) * (of or 1) / (t.max - t.min)
end

-- The audio-rate form of an engine target (curves.lua, src/audio/curves.h):
-- { id = , param = , scale = } (the target's own units are the curve's
-- times scale), or nil. Every engine parameter of a TG (synth.params,
-- core/tgparam.h) has one, in its own units; param is its id. (A voice parameter's is
-- the synth core's: core.voice_target.)
local function curve_of(name, scale)
  local p = S().params[name]
  if p then return { id = curves.TargetTGParam, param = p.id, scale = scale or 1 } end
  local id = curves.Targets[name]
  return id and { id = id, scale = scale or 1 }
end

-- The kinds of target, each from the name (after any tgN. or all.):
-- a target's fields, or nil
local Kinds = {}

function Kinds.setting(name, core)      -- a TG setting of the performance file
  local schema = perffile.schemas[core]
  local row = schema.by_path[name]
  if not row then return nil end
  local numeric = row[2] == "number" or row[2] == "real"
  local own, fixed = core.setting_moves(name)
  return { kind = "setting", row = row, core = schema.mine[name] and core or nil, per_tg = true, from_cc = from_cc(row),
     min = numeric and row.min or nil, max = numeric and row.max or nil,
     whole = row[2] == "number", choice = row[2] == "bool" or row[2] == "choice" or nil,
     -- (polyphony: the engine takes none from a curve, as each change ends notes)
     curve = numeric and name ~= "polyphony" and (own or name == "delay_ms" and curve_of("delay", 0.01) or curve_of(name)) or nil,
     fixed = fixed or nil,
     get = function(tg) return S().get(tg, name) end,
     set = function(tg, v) return S().set(tg, name, v) end,
     move = numeric and function(tg, v) S().move(tg, name, v) end or nil,
     applied = function(tg) return S().applied(tg, name) end,
     to_file = function(v) return v end,
     from_file = function(v)
      if row[2] == "response" and v ~= "linear" and not require("response").Named[v] then return nil end
      if type(v) == "number" and v == v and row[2] ~= "real" then v = util.round(v) end
      return (perffile.check(row, v))
     end }
end

-- The targets that are the engine's only (no setting): pitch_bend (the
-- wheel, -1 to 1, as the modulation source), master_volume (0-127, as
-- synth.master_volume) and the synth core's (core.engine_target: a level moved
-- from the voice's own, say)
local function curve_value(c, tg, applied)
  return curves.value(c.id, tg, c.param or 0, c.scale, applied)
end
function Kinds.engine(name, core)
  local clamp = util.clamp
  if name == "pitch_bend" then
    local c = curve_of(name, 1 / 8191)          -- (the engine's -8192..8191)
    return { kind = "engine", per_tg = true, min = -1, max = 1, curve = c,
       from_cc = function(v) return (v - 64) / (v >= 64 and 63 or 64) end,
       get = function(tg)               -- (-8192 is -1 too)
        local v = curve_value(c, tg)
        return v and clamp(v, -1, 1)
       end,
       set = function(tg, v)
        if type(v) ~= "number" then return nil, name .. ": a number" end
        v = clamp(v, -1, 1)
        S().param(tg, "pitch_bend", floor(v * (v < 0 and 8192 or 8191) + 0.5))
        return true
       end }
  end
  if name == "master_volume" then               -- (sound.master_volume's range)
    local row = config.row("sound.master_volume")
    return { kind = "engine", min = row.min, max = row.max, whole = true,
       curve = curve_of(name, row.max),
       get = function() return S().master_volume() end,
       set = function(_, v)
        if type(v) ~= "number" then return nil, name .. ": a number" end
        S().set_master_volume(v)
        return true
       end }
  end
  local t = core.engine_target(name, { curve_of = curve_of, curve_value = curve_value })
  if t then t.core = core end
  return t
end

function Kinds.control(name)            -- a performance control (0-127)
  local fn = M.Controls[name]
  if not fn then return nil end
  return { kind = "control", control = fn, per_tg = true,
     from_cc = function(v) return v end,
     set = function(tg, v)
      if type(v) ~= "number" then return nil, name .. ": a control takes 0..127" end
      fn(tg, util.clamp(v, 0, 127), channels.Omni, 0)
      return true
     end }
end

-- A parameter of the TG's voice: a path the core knows (core.voice_target)
function Kinds.voice(name, core)
  local t = core.voice_target(name)
  if t then t.core = core end
  return t
end

function Kinds.effect(name)             -- an effect's parameter
  -- ("compressor.threshold" is the TGs': the master's by a name of its own)
  local e, p = name:gsub("^master%.compressor%.", "compressor."):match("^([%w_]+)%.(.+)$")
  local effect, param = require("fx").find(e, p)
  if not param then return nil end
  local fx = require "fx"
  e, p = effect.name, param.name
  return { kind = "effect", effect = e, param = p, min = param.min, max = param.max,
     log = param.log and param.min > 0 or nil, whole = param.choices ~= nil, choice = param.choices and true,
     curve = { id = curves.TargetFX, arg = effect.id * 256 + param.id, scale = 1 },
     get = function() return fx.get(e, p) end,
     set = function(_, v)
      local ok, err = fx.set(e, p, v)
      if ok == nil then return nil, err end
      return true
     end,
     to_file = function(v) return fx.to_file(param, v) end,
     from_file = function(v)
      if param.choices and type(v) == "number" then return nil end
      return (fx.to_number(param, v))
     end }
end

function Kinds.venue(name)              -- the venue EQ's (venue.lua): the unit's, so no performance's route moves it
  local p = name:match("^venue_eq%.([%w_]+)$")
  local venue = p and require "venue"
  local param = venue and venue.by[p]
  if not param then return nil end
  return { kind = "venue", param = p, min = param.min, max = param.max, fixed = true,
     log = param.log and param.min > 0 or nil, whole = param.choices ~= nil, choice = param.choices and true,
     get = function() return venue.get(p) end,
     set = function(_, v)
      local ok, err = venue.set(p, v)
      if ok == nil then return nil, err end
      return true
     end }
end

function Kinds.macro(name)              -- a macro of the performance's (modmatrix.lua)
  local n = tonumber(name:match("^macro(%d+)$"))
  local matrix = n and require "modmatrix"
  if not n or not matrix.macro(n) then return nil end
  return { kind = "macro", macro = n, min = 0, max = 127,
     get = function() return (matrix.macro(n)) end,
     set = function(_, v) return matrix.set_macro(n, v) end,
     move = function(_, v) matrix.move_macro(n, v) end,
     applied = function() return matrix.value("macro" .. n) * 127 end }
end

function Kinds.config(name)             -- a setting (configschema.lua)
  local row = config.row(name)
  if not row then return nil end
  return { kind = "config", row = row, choice = row[2] == "bool" or row[2] == "choice" or nil, from_cc = from_cc(row),
     get = function() return config.get(name) end,
     set = function(_, v) return config.set(name, v) end }
end

-- In this order: a name that is both a setting and a control is the setting
-- (find), the control for a CC (M.cc)
local Order = { "setting", "control", "engine", "voice", "effect", "venue", "macro", "config" }

function M.find(path)
  if type(path) ~= "string" then return nil, "not a name" end
  local tg, name = path:match("^tg(%d+)%.(.+)$")
  if tg then
    tg = tonumber(tg)
  else
    name = path:match("^all%.(.+)$")
    if name then tg = "all" else name = path end
  end
  local found, variants, other
  for _, core in ipairs(cores.list) do
    local here
    for _, k in ipairs(Order) do
      local t = Kinds[k](name, core)
      if t and (t.per_tg or tg == nil) then
        if here then
          here.control = here.control or t.control      -- ("detune": both)
        else
          here = t
        end
      end
    end
    if here then
      here.path, here.name = path, name
      if here.min and not here.from_cc then
        local t = here
        t.from_cc = function(v) return M.from_unit(t, v, 127) end
      end
      if here.per_tg then here.tg = tg end
      if here.core then
        found, variants = found or here, variants or {}
        variants[core] = here
      else
        other = here
        if here.per_tg then break end   -- (the same for them all)
      end
    end
  end
  found = found or other                -- ("compressor.ratio": a synth's before the master's)
  if cores.several and variants then
    if type(tg) == "number" then found = variants[cores.of(tg)] or found end
    found.variants = variants
  end
  if not found then
    return nil, path .. " is not a TG setting, a control, a voice parameter, an effect's parameter or a setting"
  end
  return found
end

function M.at(t, tg)
  if not t.variants or not tg then return t end
  local own = t.variants[cores.of(tg)]
  if own then return own end
  return nil, ("TG%s plays %s, which has no %s"):format(tostring(tg), cores.of(tg).Label, t.name)
end

function M.of_cores(names)
  local variants = {}
  for core, name in pairs(names) do
    local t = M.find(name)
    variants[core] = t and t.variants and t.variants[core] or t
  end
  return { per_tg = true, variants = variants }
end

function M.value(t, tg, v)
  if v == nil then v = t.get(tg) end
  if t.to_file then return t.to_file(v) end
  return v
end

function M.from_file(t, v)
  local x
  if t.from_file then x = t.from_file(v)
  elseif t.min and type(v) == "number" and v == v then
    x = util.clamp(t.whole and util.round(v) or v, t.min, t.max)
  end
  if x == nil then return nil, ("%s: %s is not a value of it"):format(t.name, tostring(v)) end
  return x
end

function M.applied(t, tg)
  local c = t.curve
  if c then return curves.value(c.id, t.per_tg and tg or 0, c.param or c.arg or 0, c.scale, true) end
  return t.applied and t.applied(tg)
end

-- A target's curve (curves.lua) for TG tg (per-TG targets): the curve's
-- target id, its TG (0: none), the engine's argument (a TG parameter's
-- id, an effect parameter's, or 0) and the scale (own units = the
-- curve's * scale); nil if it has no audio-rate form
function M.curve(t, tg)
  local c = t.curve
  if not c then return nil end
  return c.id, t.per_tg and tg or 0, c.param or c.arg or 0, c.scale
end

-- A TG setting a CC moves: an engine parameter (synth.params) straight to
-- the engine, scaled from 0-127 to its range, a switch (or one of two
-- choices) off below 64; another setting as synth.set takes it
local function setting_cc(t)
  local row = t.row
  if not S().params[row[1]] then
    local from, set = t.from_cc, t.set
    if not from then return nil end
    return function(tg, v) set(tg, from(v)) end
  end
  local set = S().setter(row[1])
  if row[2] == "bool" or (row[2] == "choice" and #row.choices == 2) then
    return switch(set)
  elseif row[2] == "number" and row.min == 0 and row.max == 127 then
    return function(tg, v) set(tg, v) end
  elseif row[2] == "number" then
    local lo, hi = row.min, row.max
    return function(tg, v) set(tg, spread(v, 0, 127, lo, hi)) end
  end
end

function M.position(t)
  if not t.get then return nil end
  t = M.at(t, t.tg == "all" and 1 or t.tg or 1)
  if not t then return nil end
  local tg = t.tg == "all" and 1 or t.tg or 1
  local ok, v = fault.call("target " .. tostring(t.path or t.name), t.get, tg)
  if not ok or v == nil then return nil end
  if type(v) == "boolean" then return v and 127 or 0 end
  local row = t.row
  if type(v) == "string" and row and row.choices then   -- a choice: its slice's middle
    for i, c in ipairs(row.choices) do
      if c == v then return floor((i - 0.5) * 128 / #row.choices) end
    end
    return nil
  end
  local x = M.to_unit(t.min and t or row or t, v, 127)
  if not x then return nil end
  x = floor(x + 0.5)
  return x < 0 and 0 or x > 127 and 127 or x
end

function M.moved(t, tg)
  if not t.control and t.name ~= "pitch_bend" then hooks.run("target.moved", t, tg) end
end

function M.cc(t)
  if not t.per_tg then
    local from, set = t.from_cc, t.set
    if not from then return nil end
    return function(v) set(nil, from(v)) end
  end
  local function setter(x)
    local set = x.control or (x.kind == "setting" and setting_cc(x))
    if set or not x.from_cc then return set end
    return function(tg, v) x.set(tg, x.from_cc(v)) end
  end
  local set
  if t.variants then                    -- (as it is on the TG, and none where its synth has none)
    local own = {}
    for core, x in pairs(t.variants) do own[core] = setter(x) end
    set = next(own) and function(tg, ...)
      local f = own[cores.of(tg)]
      if f then f(tg, ...) end
    end
  else
    set = setter(t)
  end
  if not set then return nil end
  if t.tg == nil then return set end
  local Omni = channels.Omni
  if t.tg == "all" then
    return function(v)
      for tg = 1, native.md_tg_count() do set(tg, v, Omni, 0) end
    end
  end
  local tg = t.tg
  return function(v)
    if tg <= native.md_tg_count() then set(tg, v, Omni, 0) end
  end
end

return M
