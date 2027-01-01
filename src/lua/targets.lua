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
--   "brighter", "longer"           what every synth has, by whichever of its parameters (0-99, added
--                                  to the voice's own, never saved: coreasked.lua's feel)
--   "macro1" ... "macro8"          a macro (0-127: modmatrix.lua's; its name is not one)
--   "tg3.cutoff", "all.cutoff"     TG 3's, every TG's (any of the above)
--   "mod.lfo1.rate"                the matrix's LFO 1's rate (Hz; not of one that goes by the beat, but for a route)
--   "mod.route3.depth"             the performance's route 3's depth, in that route's units
--   "tempo"                        the tempo that plays, in beats a minute: the performance's own, where
--                                  "tempo.bpm" is the setting for those that have none
--   "reverb.size", "eq.low_gain"   an effect parameter (fx.lua); the master
--                                  compressor's: "master.compressor.ratio"
--                                  ("compressor.ratio" is a TG's)
--   "venue_eq.low_gain"            the venue EQ's (venue.lua)
--   "performance.select_channel"   a setting (configschema.lua), as
--                                  config.set changes it
--   "-cutoff"                      any of these for a CC (midi.cc, a synth's own CCs), the
--                                  other way round: 0 is the most
--   "script.arpeggio.gate"         a script's setting (performance.script_settings:
--                                  scriptdata.lua), by the name the script gave its
--                                  settings, as its menu item sets it. Found again at each
--                                  use, so a CC map or a learnt CC read before the script
--                                  loads moves it once the script is there (and does
--                                  nothing meanwhile). A modulation route moves a number
--
-- Every name means the same, in the same units, wherever it is used: a
-- CC, MIDI learn, an action, a curve (curves.lua: the targets with an
-- audio-rate form: every numeric TG setting the engine takes, pitch_bend,
-- the amounts, master_volume, the effects' parameters) and a modulation
-- route (modmatrix.lua: any numeric target).
--
--   targets.find(path)    a target, or nil and why: { path, name, kind =
--                         "setting", "control", "engine", "voice",
--                         "effect", "venue", "macro", "lfo", "depth", "tempo", "script" or "config", tg = n | "all" | nil
--                         (per-TG kinds), row = { name, kind, default,
--                         min =, max =, choices =, ... } (kinds.lua: what its values
--                         are; none: a playing control), numbers (true: get
--                         gives, and set takes, a value's number, a choice's place, and
--                         not the value as a file has it), min, max (numbers: their range), whole and
--                         choice (the row says: integers; a switch or one of a
--                         list), step (it has only the values so far apart: the phaser's stages), curve (the audio-rate form),
--                         fixed (true: a modulation route may not move it), later (true: what it names is not
--                         there yet, a script or a route),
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
--                         before t.min, t.max, t.whole, t.curve, t.row or t.from_cc are used for a TG, or
--                         of a target that was kept: a script's setting has there what the script says now
--   targets.script_row(path)   the row of a script's setting ("script.NAME.KEY") now; nil if no script has it, or
--                         it is no such name
--   targets.missing(path)   for a script's setting ("script.NAME.KEY"), why no script has it now (a
--                         sentence), else nil: a name spelt wrong in the settings (actions.check)
--   targets.of_cores(names)   a target that is another on each synth: names[core] = its path there
--   targets.value(t, tg [, v])   t's value as a file has it ("lowpass", true),
--                         where get gives a voice's and an effect's as a
--                         number (v: that number, if it is known)
--   targets.from_file(t, v)   the other way: what t.set takes for v, as a file
--                         has it, kept to its range; nil and why if v is not a
--                         value of it. (A number is no choice's place here.)
--   targets.from_unit(t, x [, of])   the value a part x of its range is, as t.set takes it, x from 0
--                         to 1 (a CC's 0 to 127, with of = 127: kinds.from_unit); nil if it has no range
--   targets.to_unit(t, v [, of])   the other way (v: as t.get gives it)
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
--                         notes must end, or a CC that was one is learnt); both are synth.lua's

local native = require "native"
local channels = require "channels"
local config = require "config"
local curves = require "curves"
local fault = require "fault"
local hooks = require "hooks"
local kinds = require "kinds"
local perffile = require "perffile"
local util = require "util"
local cores = require "cores"
local scriptdata = require "scriptdata"
local synth = require "synth"
local fx = require "fx"
local response = require "response"
local venue = require "venue"
-- Modmatrix is required where used, as it requires this module.

local floor = math.floor
local M = {}

M.Control, M.Pedals = synth.Control, synth.Pedals
local C = M.Control
local md_tg_control = native.md_tg_control

-- x from in_lo..in_hi spread over lo..hi, to the nearest whole number
-- (a CC's 0-127 to a parameter's range: the ends meet the ends)
local function spread(x, in_lo, in_hi, lo, hi)
  return floor(lo + (x - in_lo) * (hi - lo) / (in_hi - in_lo) + 0.5)
end
M.spread = spread

-- The handlers get more arguments than the C functions take (an error for
-- the FFI): these take just (tg, value)
local function tgv(name)
  return function(tg, v) synth[name](tg, v) end
end
local function param(name)              -- an engine parameter (synth.param)
  return function(tg, v) synth.param(tg, name, v) end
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
    synth.param(tg, "detune", v == 0 and 0 or spread(v, 1, 127, detune.min, detune.max))
  end,
}

-- A value from a part of a target's range, and back: kinds.lua's, in the form that t.set takes
function M.from_unit(t, x, of)
  local v = t.row and kinds.from_unit(t.row, x, of)
  if t.numbers and v ~= nil then return kinds.to_number(t.row, v) end
  return v
end

function M.to_unit(t, v, of)
  if not t.row then return nil end
  if t.numbers then v = kinds.from_number(t.row, v) end         -- (not "and/or": false)
  return kinds.to_unit(t.row, v, of)
end

-- The audio-rate form of an engine target (curves.lua, src/audio/curves.h):
-- { id = , param = , scale = } (the target's own units are the curve's
-- times scale), or nil. Every engine parameter of a TG (synth.params,
-- core/tgparam.h) has one, in its own units; param is its id
local function curve_of(name, scale)
  local p = synth.params[name]
  if p then return { id = curves.TargetTGParam, param = p.id, scale = scale or 1 } end
  local id = curves.Targets[name]
  return id and { id = id, scale = scale or 1 }
end
-- A voice parameter's, by the engine's number for it (nil: it has none)
local function voice_curve(n) return n and { id = curves.TargetVoiceParam, param = n, scale = 1 } end

-- The kinds of target, each from the name (after any tgN. or all.):
-- a target's fields, or nil
local Kinds = {}

function Kinds.setting(name, core)      -- a TG setting of the performance file
  local schema = perffile.schemas[core]
  local row = schema.by_path[name]
  if not row then return nil end
  local numeric = row[2] == "number" or row[2] == "real"
  local own, fixed = core.setting_moves(name, voice_curve)
  return { kind = "setting", row = row, core = schema.mine[name] and core or nil, per_tg = true,
     min = numeric and row.min or nil, max = numeric and row.max or nil,
     -- (polyphony: the engine takes none from a curve, as each change ends notes)
     curve = numeric and name ~= "polyphony" and (own or name == "delay_ms" and curve_of("delay", 0.01) or curve_of(name)) or nil,
     fixed = fixed or nil,
     get = function(tg) return synth.get(tg, name) end,
     set = function(tg, v) return synth.set(tg, name, v) end,
     move = numeric and function(tg, v) synth.move(tg, name, v) end or nil,
     applied = function(tg) return synth.applied(tg, name) end }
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
    return { kind = "engine", per_tg = true, row = { name, "real", 0, min = -1, max = 1 }, min = -1, max = 1, curve = c,
       from_cc = function(v) return (v - 64) / (v >= 64 and 63 or 64) end,
       get = function(tg)               -- (-8192 is -1 too)
        local v = curve_value(c, tg)
        return v and clamp(v, -1, 1)
       end,
       set = function(tg, v)
        if type(v) ~= "number" then return nil, name .. ": a number" end
        v = clamp(v, -1, 1)
        synth.param(tg, "pitch_bend", floor(v * (v < 0 and 8192 or 8191) + 0.5))
        return true
       end }
  end
  if name == "master_volume" then               -- (sound.master_volume's range)
    local row = config.row("sound.master_volume")
    return { kind = "engine", row = row, min = row.min, max = row.max,
       curve = curve_of(name, row.max),
       get = function() return synth.master_volume() end,
       set = function(_, v)
        if type(v) ~= "number" then return nil, name .. ": a number" end
        synth.set_master_volume(v)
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
  local t = core.voice_target(name, voice_curve)
  if t then t.core = core end
  return t
end

-- What every synth has under one name: "brighter", "longer" (core.feel_target)
function Kinds.feel(name, core)
  local t = core.feel_target(name)
  if t then t.core = core end
  return t
end

function Kinds.effect(name)             -- an effect's parameter
  -- ("compressor.threshold" is the TGs': the master's by a name of its own)
  local e, p = name:gsub("^master%.compressor%.", "compressor."):match("^([%w_]+)%.(.+)$")
  local effect, param = fx.find(e, p)
  if not param then return nil end
  e, p = effect.name, param.name
  return { kind = "effect", effect = e, param = p, row = param, min = param.min, max = param.max, numbers = true,
     step = param.whole and param.step or nil,
     curve = { id = curves.TargetFX, arg = effect.id * 256 + param.id, scale = 1 },
     get = function() return fx.get(e, p) end,
     set = function(_, v)
      local ok, err = fx.set(e, p, v)
      if ok == nil then return nil, err end
      return true
     end }
end

function Kinds.venue(name)              -- the venue EQ's (venue.lua): the unit's, so no performance's route moves it
  local p = name:match("^venue_eq%.([%w_]+)$")
  local param = p and venue.by[p]
  if not param then return nil end
  return { kind = "venue", param = p, row = param, min = param.min, max = param.max, numbers = true, fixed = true,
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
  return { kind = "macro", macro = n, row = { name, "real", 0, min = 0, max = 127 }, min = 0, max = 127,
     get = function() return (matrix.macro(n)) end,
     set = function(_, v) return matrix.set_macro(n, v) end,
     move = function(_, v) matrix.move_macro(n, v) end,
     applied = function() return matrix.value("macro" .. n) * 127 end }
end

-- What a target's row says of its values
local function by_row(t, row)
  local kind = row and row[2]
  t.whole = row and kind ~= "real"
  t.choice = row and (kind == "bool" or kind == "choice" or row.names ~= nil) or nil
end

-- The matrix's own: an LFO's rate, and the depth of a route of the performance's
function Kinds.lfo(name)
  local n = tonumber(name:match("^mod%.lfo(%d+)%.rate$"))
  local matrix = n and require "modmatrix"
  if not n or n < 1 or n > matrix.LFOs then return nil end
  local lo, hi = matrix.LFORates[1], matrix.LFORates[2]
  return { kind = "lfo", lfo = n, row = { name, "real", 1, min = lo, max = hi, log = true, unit = "Hz" }, min = lo, max = hi,
     get = function() return (matrix.lfo_rate(n)) end,
     set = function(_, v) return matrix.set_lfo_rate(n, v) end,
     move = function(_, v) matrix.move_lfo_rate(n, v) end,
     applied = function() return (select(2, matrix.lfo_rate(n))) end }
end

local MostDepth = 1e6           -- (a route may go past its target's range, and a route to a depth too)
function Kinds.depth(name)
  local n = tonumber(name:match("^mod%.route(%d+)%.depth$"))
  local matrix = n and require "modmatrix"
  if not n or n < 1 or n > matrix.Routes then return nil end
  -- (a knob's range: its target's, each way; the route may be another by then, or not there yet)
  local function renew(t)
    local span = matrix.depth_span(n)
    if t.row and t.row.max == span then return end
    t.row = span and { name, "real", 0, min = -span, max = span } or nil
    by_row(t, t.row)
  end
  return { kind = "depth", route = n, min = -MostDepth, max = MostDepth, renew = renew,
     get = function() return (matrix.depth(n)) end,
     set = function(_, v) return matrix.set_depth(n, v) end,
     move = function(_, v) matrix.move_depth(n, v) end,
     applied = function() return (select(2, matrix.depth(n))) end,
     from_cc = function(v)
      local span = matrix.depth_span(n)
      return span and (v - 64) / (v >= 64 and 63 or 64) * span
     end }
end

-- The tempo that plays. (No route: what goes by the beat would chase it)
function Kinds.tempo(name)
  if name ~= "tempo" then return nil end
  local tempo = require "tempo"
  local row = config.row("tempo.bpm")
  return { kind = "tempo", row = { name, "real", row[3], min = row.min, max = row.max, unit = "bpm" }, min = row.min, max = row.max,
     fixed = true,
     get = function() return tempo.bpm() end,
     set = function(_, v) return tempo.set_bpm(v) end,
     from_cc = function(v) return floor(row.min + (row.max - row.min) * v / 127 + 0.5) end }
end

function Kinds.config(name)             -- a setting (configschema.lua)
  local row = config.row(name)
  if not row then return nil end
  return { kind = "config", row = row,
     get = function() return config.get(name) end,
     set = function(_, v) return config.set(name, v) end }
end

-- A script's setting: what is found is looked up again at each use, by the script's name.
-- Its row and settings now, or nil and why
local function script_setting(script, key)
  local cfg, why = scriptdata.find(script)
  if not cfg then return nil, why end
  local row = scriptdata.row(cfg, key)
  if not (row and kinds.ranged(row)) then
    return nil, ("%s has no setting %s that a knob can move"):format(script, key)
  end
  return row, cfg
end
local function script_path(path) return path:match("^script%.(.+)%.([%w_]+)$") end

function M.script_row(path)
  local script, key = script_path(path)
  if not script then return nil end
  return (script_setting(script, key))
end

function M.missing(path)
  local script, key = script_path(path)
  if not script then return nil end
  local row, why = script_setting(script, key)
  if row then return nil end
  return why
end

function Kinds.script(name)
  local script, key = script_path(name)
  if not script then return nil end
  local function row_now() return script_setting(script, key) end
  local function of_cfg(fn)             -- (nothing while the script is not there)
    return function(_, v)
      local cfg = scriptdata.find(script)
      if cfg then return fn(cfg, key, v) end
    end
  end
  local function renew(t)               -- (the script may have come, gone, or been loaded again: M.at)
    local row = row_now()
    t.later = not row and scriptdata.find(script) == nil or nil
    if row == t.row then return end
    local number = row and (row[2] == "number" or row[2] == "real")
    t.row, t.min, t.max = row, number and row.min or nil, number and row.max or nil
    by_row(t, row)
  end
  return { kind = "script", script = script, renew = renew,
     get = of_cfg(scriptdata.value), move = of_cfg(scriptdata.move),
     applied = of_cfg(function(cfg) return cfg[key] end),
     set = function(_, v)
      local cfg, why = scriptdata.find(script)
      if not cfg then return nil, why end
      return scriptdata.put(cfg, key, v)
     end,
     from_cc = function(v)
      local row = row_now()
      return row and kinds.from_unit(row, v, 127)
     end }
end

-- In this order: a name that is both a setting and a control is the setting
-- (find), the control for a CC (M.cc)
local Order = { "setting", "control", "engine", "voice", "feel", "effect", "venue", "macro", "lfo", "depth", "tempo", "script", "config" }

function M.find(path)
  if type(path) ~= "string" then return nil, "not a name" end
  if path:sub(1, 1) == "-" then         -- (the other way round, for a CC)
    local t, why = M.find(path:sub(2))
    if not t then return nil, why end
    t.path, t.turned = path, true
    for _, x in pairs(t.variants or {}) do x.turned = true end
    return t
  end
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
      if here.renew then here.renew(here) end
      local t, row = here, here.row
      if row then
        by_row(t, row)
        if not t.from_cc and kinds.ranged(row) then t.from_cc = function(v) return M.from_unit(t, v, 127) end end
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
    return nil, path .. " is not a TG setting, a control, a voice parameter, an effect's parameter, a script's setting or a setting"
  end
  return found
end

function M.at(t, tg)
  if t.renew then t.renew(t) end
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
  if t.numbers then return kinds.from_number(t.row, v) end
  return v
end

function M.from_file(t, v)
  local row, x = t.row, v
  if t.from_file then x = t.from_file(v)        -- (remote.lua's own: a voice's name, a route)
  elseif row and (t.kind ~= "config" or kinds.check[row[2]])
     and (row[2] ~= "response" or v == "linear" or response.Named[v]) then
    if type(v) == "number" and v == v and t.whole and not t.choice then x = util.round(v) end
    x = perffile.check(row, x)
    if t.numbers and x ~= nil then x = kinds.to_number(row, x) end
  else x = nil end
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
-- the engine, scaled from 0-127 to its range; nil: another, as synth.set takes it
local function setting_cc(t)
  local row = t.row
  if not synth.params[row[1]] then return nil end
  local set = synth.setter(row[1])
  if row.min == 0 and row.max == 127 then return function(tg, v) set(tg, v) end end
  return function(tg, v) set(tg, kinds.to_number(row, kinds.from_unit(row, v, 127))) end
end

function M.position(t)
  if not t.get then return nil end
  t = M.at(t, t.tg == "all" and 1 or t.tg or 1)
  if not t then return nil end
  local tg = t.tg == "all" and 1 or t.tg or 1
  local ok, v = fault.call("target " .. tostring(t.path or t.name), t.get, tg)
  if not ok or v == nil then return nil end
  local x = M.to_unit(t, v, 127)
  if not x then return nil end
  if t.turned then x = 127 - x end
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
    return t.turned and function(v) set(nil, from(127 - v)) end or function(v) set(nil, from(v)) end
  end
  local function setter(x)
    local set = x.control or (x.kind == "setting" and setting_cc(x))
    if not set and x.from_cc then set = function(tg, v) x.set(tg, x.from_cc(v)) end end
    if not set or not x.turned then return set end
    return function(tg, v, ...) set(tg, 127 - v, ...) end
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
