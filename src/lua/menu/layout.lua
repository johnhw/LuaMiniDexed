-- menu/layout.lua: the menus' data, apart from menu.lua's engine: how values
-- show, the range of each editable value, and the menus themselves
-- (M.build). The voice parameters are voices.lua's fields. A card's
-- SD:/lua/menu/layout.lua replaces this file: change it there to reorder,
-- rename or leave out items without copying the engine (scripts can also
-- add items: the menu.build hook).
--
--   layout.Format             the formats by name: fn(v [, get]) -> text
--   layout.Looks              how a target's value steps and shows, by its name,
--                             where the default will not do (below)
--   layout.range_of(t)        the { min, max, step, format, ... } a target
--                             (targets.lua) is stepped by; nil if it cannot be
--   layout.to_number(p, v), layout.from_number(p, n)   a value as the
--                             number a menu steps, and back
--   layout.VoiceItems, .OpItems   the voice editor's items, in order
--   layout.Labels, .ControllerLabels, .ShapeNames   names as shown
--   layout.EmptyVoices        voice names the program steps pass over
--   layout.AllTGItems         the settings All TGs sets on every TG
--   layout.TGGroup            Tone's TG menus in groups of this many
--   layout.ThruRoutes         the thru routes the MIDI menu sets
--   layout.labels(menu)       [target's name] = its item's name in menu
--   layout.build(E)           the menus (below)
--
-- A format is fn(value [, get]) -> the text shown: get(name), for an
-- operator's, gives its other parameters (the frequency's formats).
--
-- An item that edits a value names its target (targets.lua: a TG setting, a
-- voice parameter, an effect's parameter, a setting):
--   { name = "Volume", handler = H.target, path = "tg{tg}.volume" }
-- {tg}: the TG whose menu the item is in; {op}, {ctl} (or any other name):
-- the param of its list (an operator's list: its number). alone = true: its
-- name alone on line 1. The handlers are menu.lua's (menu.handlers); a
-- submenu's handler is H.menu, with menu = { item, ... }.

local native = require "native"
local voices = require "voices"
local channels = require "channels"
local perfs = require "performance"
local perf = require "perffile"
local config = require "config"
local display = require "display"
local fx = require "fx"
local waves = require "waves"
local response = require "response"
local synth = require "synth"
local util = require "util"

local M = {}

M.MaxVoiceBank, M.VoicesPerBank = voices.MaxBank, voices.PerBank
local Handlers                          -- build's

---------------------------------------------------------------------------
-- Value formatting

local Block = "\255"                    -- the block character

-- A bar of columns - 2 characters (14 on a 16-column display)
local function to_volume(v)
  local length = math.max(display.columns() - 2, 1)
  local filled = math.floor((v * length + 63) / 127)
  local t = {}
  for i = 0, length - 1 do t[#t + 1] = i < filled and Block or "." end
  return table.concat(t)
end

-- A marker on a line of columns - 3 characters, ":" at the centre
local function to_pan(v)
  local length = math.max(display.columns() - 3, 3)
  local half = math.floor(length / 2)
  local marker = ("."):rep(half) .. ":" .. ("."):rep(length - half - 1)
  local i = math.floor(v * length / 127)
  if i == length then i = length - 1 end
  return marker:sub(1, i) .. Block .. marker:sub(i + 2)
end

-- A channel by its place in channels.All (1-18: 1-16, omni, off)
local function to_midi_channel(n) return channels.name(channels.All[n]) end

local function names(list)
  return function(v) return list[v + 1] or tostring(v) end
end

local to_on_off = names { "Off", "On" }

-- A name of a list (a file's: "full_time", "saw_down") as the menus show
-- it, in words ("Full time", "Saw down"); M.Labels: where the words differ
M.Labels = { sample_hold = "Sample/Hold" }
local function label(name) return M.Labels[name] or fx.label(name) end
-- The format of a value that is the number of a name in list (first: the
-- number of list[1], 0 or 1)
local function choice(list, first)
  return function(v)
    local name = list[v - first + 1]
    return name and label(name) or tostring(v)
  end
end

local function to_signed(v)
  return v > 0 and "+" .. v or tostring(v)
end

local to_note = util.note_name

M.Format = {
  volume = to_volume,
  pan = to_pan,
  midi_channel = to_midi_channel,
  on_off = to_on_off,
  algorithm = function(v)               -- (33-128: a script's, with its name)
    local name = v > 32 and package.loaded.algorithms and package.loaded.algorithms.name(v)
    return name and ("%d %s"):format(v, name) or tostring(v)
  end,
  lfo_wave = choice(voices.Waves, 1),     -- (Waves[0]: triangle)
  transpose = function(v) return to_note(v + 60) end,         -- (0: C3)
  breakpoint = function(v) return to_note(v + 21) end,        -- (0: A-1)
  curve = choice(voices.Curves, 1),
  osc_mode = names { "Ratio", "Fixed" },
  detune = to_signed,
  poly_mono = names { "Poly", "Mono" },
  polyphony = function(v) return v == 0 and "Default" or tostring(v) end,  -- (0: engine.polyphony)
  note = to_note,
  signed = to_signed,
  every = function(v) return v == 1 and "All" or "1 in " .. v end,
  op_wave = function(i)                 -- (by its place in the list)
    local w = waves.List[i]
    return w and (w.label or tostring(w.id)) or tostring(i)
  end,
  freq_system = names { "DX7", "TX81Z Ratio", "TX81Z Fixed" },
  eg_shift = names { "Off", "48dB", "24dB", "12dB" },
  peg_range = names { "8 Oct", "2 Oct", "1 Oct", "1/2 Oct" },
  key_curve = function(v) return v == 0 and "DX7" or "Curve " .. v end,   -- (synth.key_curve)
  db = function(v) return to_signed(v) .. " dB" end,
  ms = function(v) return v .. " ms" end,
  ratio = function(v) return v .. ":1" end,
}
local F = M.Format

-- An operator's frequency (a format of coarse and fine: get(name) gives
-- the operator's other parameters): its ratio, or its fixed frequency
local FixedMultiplier = { [0] = 1, 10, 100, 1000 }
function F.op_coarse(v, get)
  if get("mode") == 0 then return v == 0 and "0.50" or v .. ".00" end
  return tostring(FixedMultiplier[v % 4])
end
function F.op_fine(v, get)                      -- (a half rounds up: 0.605 is 0.61)
  local coarse = get("coarse")
  if get("mode") == 0 then
    return ("%.2f"):format((coarse == 0 and 0.5 or coarse) * (1 + v / 100) + 1e-9)
  end
  return ("%.3fHz"):format(FixedMultiplier[coarse % 4] * 1.023293 ^ v + 1e-9)
end
-- The TX81Z's (tx81z.lua), as its system is set: a ratio unless fixed
local function tx81z_text(get)
  local tx81z = require "tx81z"
  local fixed = get("tx81z.mode") == tx81z.System.fixed
  local x = tx81z.frequency(fixed and tx81z.System.fixed or tx81z.System.ratio,
          get("tx81z.coarse"), get("tx81z.fine"), get("tx81z.range"))
  return fixed and ("%dHz"):format(x) or ("%.2f"):format(x)
end
function F.tx81z_freq(_, get) return tx81z_text(get) end
function F.tx81z_range(v, get) return v .. " " .. tx81z_text(get) end

-- { min, max, step, format, to_number, from_number }: an editable value.
-- The menus step a number from min to max; a value that is not a number
-- (a channel's "omni", a switch's true) has to_number(value) and
-- from_number(n), and format(n) shows the number.

-- The number a menu steps for a value, and back
function M.to_number(p, v)
  if p.to_number then return p.to_number(v) end
  return v
end

function M.from_number(p, n)            -- (not "and/or": a switch's value can be false)
  if p.from_number then return p.from_number(n) end
  return n
end

-- The TG's output delay, ms (a layered TG a little behind another). Steps
-- of 0.1 ms below 1 ms, 1 ms up to 20, then 5 ms; a value between steps
-- (from a file or a script) goes to the next step. The steps are counted
-- in hundredths of a ms, so that they are exact.
local function hundredths(ms) return math.floor(ms * 100 + 0.5) end
local function delay_next(ms, up)
  local h, step = hundredths(ms), nil
  if up then
    step = h < 100 and 10 or h < 2000 and 100 or 500
    return (math.floor(h / step) + 1) * step / 100
  end
  step = h <= 100 and 10 or h <= 2000 and 100 or 500
  return (math.ceil(h / step) - 1) * step / 100
end
function F.ms_fine(ms)
  local h = hundredths(ms)
  if h % 100 == 0 then return ("%d ms"):format(h / 100) end
  return (("%.2f"):format(h / 100):gsub("0$", "")) .. " ms"
end

-- Tone's TG menus are in groups of this many (TG1-8, TG9-16, ...)
M.TGGroup = 8

-- An operator's wave parameter (slot 1 or 2): the range and the name its
-- wave gives it
local wave_params = setmetatable({}, { __mode = "k" })  -- [a wave's parameter] = its p
local function wave_param(slot)
  return function(p, _, _, get)
    local prm = waves.param(waves.find(get "wave"), slot)
    if not prm then return p end
    local wp = wave_params[prm]
    if not wp then
      wp = { min = prm.min or 0, max = prm.max, step = 1, label = prm.label }
      wave_params[prm] = wp
    end
    return wp
  end
end

-- How a target's value steps and shows, by its name (targets.lua's, an
-- operator's as "op.level"), unless as a number by 1, a switch as Off and
-- On, a choice by its names, a voice parameter as its field says
-- (voices.lua), an effect's as fx.lua does:
--   format = fn(v [, get]) -> text
--   step = n, or fn() -> n
--   next = fn(v, up) -> v, for steps that are not even
--   range = fn(p, tg, op, get) -> p, the range now, if another value decides it
--   to_number, from_number   (above)
local function volume_step() return synth.VolumeStep end        -- (a constant a user may change)
M.Looks = {
  master_volume = { step = volume_step, format = F.volume },
  volume = { step = volume_step, format = F.volume },
  pan = { step = volume_step, format = F.pan },
  mono = { format = F.poly_mono }, polyphony = { format = F.polyphony },
  delay_ms = { next = delay_next, format = F.ms_fine },
  note_low = { format = F.note }, note_high = { format = F.note }, note_shift = { format = F.signed },
  ["note_filter.every"] = { format = F.every },
  ["note_filter.offset"] = { range = function(p, tg)
    p.max = synth.get(tg, "note_filter.every") - 1
    return p
  end },
  ["compressor.pre_gain"] = { format = F.db }, ["compressor.threshold"] = { format = F.db },
  ["compressor.ratio"] = { format = F.ratio }, ["compressor.attack"] = { format = F.ms },
  ["compressor.release"] = { step = 10, format = F.ms },
  ["op.wave"] = {                       -- (stepped through waves.List: scripts may add some)
    range = function(p)
      p.min, p.max = 1, #waves.List
      return p
    end,
    to_number = function(id) return waves.index_of(id) or 1 end,
    from_number = function(i) return waves.List[i] and waves.List[i].name end,
  },
  ["op.p1"] = { range = wave_param(1) }, ["op.p2"] = { range = wave_param(2) },
}

-- A setting's (row: perffile.lua's, configschema.lua's), into p: false if
-- it is not one to step
local function row_range(p, row)
  local kind = row[2]
  if kind == "bool" then
    p.min, p.max, p.format = 0, 1, F.on_off
  elseif kind == "choice" then
    p.min, p.max, p.format = 0, #row.choices - 1, choice(row.choices, 0)
  elseif kind == "channel" then         -- (1-16, omni, off)
    p.min, p.max, p.format = 1, #channels.All, F.midi_channel
  else
    p.min, p.max = row.min, row.max
    if kind == "real" and row.min and row.max then      -- (a step of 1, 0.1, ...: 50 or more)
      p.step = 10 ^ math.floor(math.log10((row.max - row.min) / 50))
      p.format = function(v) return ("%.6g"):format(v) end
    end
    return row.min ~= nil and row.max ~= nil
  end
  p.to_number = function(v) return perf.to_number(row, v) end
  p.from_number = function(n) return perf.from_number(row, n) end
  return true
end

local Step = { __index = function(p, k) if k == "step" then return p.step_now() end end }
local ranges = {}               -- [a name of Looks] = its p (or false)
local function make_range(t, name)
  local p = { min = t.min, max = t.max, step = 1 }
  local field = voices.OpField[name:match("^op%.(.+)$") or ""]
                or voices.VoiceField[name:match("^voice%.(.+)$") or ""]
  if t.row then
    if not row_range(p, t.row) then return false end
    -- (the default's value, not its number: to_number; a TG's channel has
    -- none here: "off" would silence it)
    if t.kind == "config" then p.default = config.default(t.path)
    elseif t.name ~= "channel" then p.default = t.row[3] end
  elseif t.kind == "effect" then
    local param = fx.by_name[t.effect].by[t.param]
    -- (a log step is a ratio, not a step of the grid)
    p.step, p.default, p.name = not param.log and param.step or nil, param.default, fx.label(t.param)
    p.next = function(v, up) return fx.step(param, v, up) end
    p.format = function(v) return fx.text(param, v) end
  elseif field then
    p.name, p.format = field[3], F[field.format]
  end
  if not p.min or not p.max then return false end
  local look = M.Looks[name] or {}
  if look.next then p.step = nil end
  for k, v in pairs(look) do p[k] = v end
  if type(p.step) == "function" then
    p.step_now, p.step = p.step, nil
    setmetatable(p, Step)
  end
  return p
end

-- The p of target t (one for all TGs and operators); its name = the
-- parameter's own, if it has one (a voice's, an effect's); label = what the
-- operator's wave calls it, if it does
function M.range_of(t)
  local name = t.name:gsub("^op%d%.", "op.")
  if ranges[name] == nil then ranges[name] = make_range(t, name) end
  return ranges[name] or nil
end

-- The voice editor's items, in order: voices.lua's field names (their
-- labels are the fields')
M.VoiceItems = { "algorithm", "feedback", "pitch_eg.rate1", "pitch_eg.rate2",
  "pitch_eg.rate3", "pitch_eg.rate4", "pitch_eg.level1", "pitch_eg.level2",
  "pitch_eg.level3", "pitch_eg.level4", "osc_sync", "lfo.speed", "lfo.delay",
  "lfo.pitch_depth", "lfo.amp_depth", "lfo.sync", "lfo.wave", "pitch_mod_sens", "transpose",
  "random_pitch", "pitch_eg_range", "pitch_eg_velocity" }
M.OpItems = { "level", "wave", "p1", "p2", "amount_velocity", "coarse", "fine", "detune", "mode",
  "tx81z.mode",
  "tx81z.coarse", "tx81z.fine", "tx81z.range", "eg_shift", "key_curve", "rate1", "rate2", "rate3",
  "rate4", "level1", "level2", "level3", "level4", "breakpoint", "left_depth",
  "right_depth", "left_curve", "right_curve", "rate_scaling", "amp_mod_sens",
  "velocity_sens", "on" }

---------------------------------------------------------------------------
-- Names the menus show

-- The controllers (perf.Controllers) and response sources
-- (response.Sources), and the response shapes (response.Shapes; another
-- shows its own name)
M.ControllerLabels = { velocity = "Velocity", mod_wheel = "Mod. Wheel",
  foot_control = "Foot Control", breath_control = "Breath Control", aftertouch = "Aftertouch" }
M.ShapeNames = { linear = "Linear", soft = "Soft", hard = "Hard", ["s-curve"] = "S-Curve" }

-- Voice names that mean an empty slot (the program steps pass over them)
M.EmptyVoices = {
  ["EMPTY     "] = true, ["          "] = true,
  ["----------"] = true, ["~~~~~~~~~~"] = true,
}

-- The TG settings of All TGs, set on every TG at once: a path, or
-- { path, label } (else the label is the TG menu's)
M.AllTGItems = { "volume", "pan", "reverb_send", "detune", "cutoff", "resonance",
  "pitch_bend.range", { "portamento.time", "Porta Time" }, "mono", "channel",
  "delay_send", { "compressor.enabled", "Compressor" }, "polyphony", "phase" }

-- How many MIDI thru routes the MIDI menu sets (config.platform.ThruRoutes at most)
M.ThruRoutes = 1

---------------------------------------------------------------------------
-- The menus

-- A menu of items with one handler: { { name, param }, ... }
local function items(handler, list)
  local menu = {}
  for i, it in ipairs(list) do menu[i] = { name = it[1], handler = handler, param = it[2] } end
  return menu
end

local function edit(name, path) return { name = name, handler = Handlers.target, path = path } end
-- A menu of items that edit targets: { { name, path }, ... }
local function edits(list)
  local menu = {}
  for i, it in ipairs(list) do menu[i] = edit(it[1], it[2]) end
  return menu
end
-- An item for each voice field named in names (fields: by name), prefix
-- before it
local function field_items(prefix, names, fields)
  local menu = {}
  for i, name in ipairs(names) do menu[i] = edit(fields[name][3], prefix .. name) end
  return menu
end

local function item(name, handler, param)
  return { name = name, handler = handler, param = param or 0 }
end
local function submenu(name, menu, param)
  return { name = name, handler = Handlers.menu, menu = menu, param = param or 0 }
end

-- A menu of items, less those whose when is false: { item, ... }
local function list(t)
  local out = {}
  for _, it in ipairs(t) do
    if it.when ~= false then
      it.when = nil
      out[#out + 1] = it
    end
  end
  return out
end

-- The names of the items in menu, at any depth, that edit a target: [its
-- name, without the TG] = the first's name
function M.labels(menu)
  local labels, seen = {}, {}
  local function walk(m)
    if seen[m] then return end
    seen[m] = true
    for _, it in ipairs(m) do
      local name = it.path and it.path:gsub("^tg{tg}%.", "")
      if name and not labels[name] then labels[name] = it.name end
      if type(it.menu) == "table" then walk(it.menu) end
    end
  end
  walk(menu)
  return labels
end

-- The menus: { root = , main = , tg = , ... } (menu.lua keeps them as
-- menu.menus; root is the one it starts at). H: the engine's handlers
function M.build(H)
  Handlers = H
  local Root, Main, TGMenu, Effects, EditVoice, Operator, Save
  local PitchBend, Portamento, Filter, Compressor, Performance, Modulation, ModulationParameters
  local NoteLimits, Unison, AllTGs, MIDIMenu, Response
  local multi = native.md_tg_max() > 1

  PitchBend = edits {
    { "Bend Range", "tg{tg}.pitch_bend.range" }, { "Bend Step", "tg{tg}.pitch_bend.step" },
  }
  Portamento = edits {
    { "Mode", "tg{tg}.portamento.mode" }, { "Glissando", "tg{tg}.portamento.glissando" },
    { "Time", "tg{tg}.portamento.time" },
  }
  Filter = edits {
    { "Mode", "tg{tg}.filter.mode" }, { "Cutoff", "tg{tg}.cutoff" }, { "Resonance", "tg{tg}.resonance" },
    { "Drive", "tg{tg}.filter.drive" }, { "Output", "tg{tg}.filter.output" },
    { "Poles", "tg{tg}.filter.poles" },
  }
  Compressor = edits {
    { "On", "tg{tg}.compressor.enabled" }, { "Pre-gain", "tg{tg}.compressor.pre_gain" },
    { "Threshold", "tg{tg}.compressor.threshold" }, { "Ratio", "tg{tg}.compressor.ratio" },
    { "Attack", "tg{tg}.compressor.attack" }, { "Release", "tg{tg}.compressor.release" },
  }
  ModulationParameters = edits {        -- ({ctl}: Modulation's param)
    { "Range", "tg{tg}.{ctl}.range" }, { "Pitch", "tg{tg}.{ctl}.pitch" },
    { "Amplitude", "tg{tg}.{ctl}.amplitude" }, { "EG Bias", "tg{tg}.{ctl}.eg_bias" },
  }
  Modulation = {}
  for _, c in ipairs(perf.Controllers) do
    Modulation[#Modulation + 1] = submenu(M.ControllerLabels[c] or c, ModulationParameters, c)
  end

  Operator = field_items("tg{tg}.op{op}.", M.OpItems, voices.OpField)

  EditVoice = {}
  for op = 1, 6 do EditVoice[#EditVoice + 1] = submenu("OP" .. op, Operator, op) end
  for _, it in ipairs(field_items("tg{tg}.voice.", M.VoiceItems, voices.VoiceField)) do
    EditVoice[#EditVoice + 1] = it
  end
  EditVoice[#EditVoice + 1] = item("Name", H.text, "voice_name")
  EditVoice[#EditVoice + 1] = item("Store", H.store)
  EditVoice[#EditVoice + 1] = item("Randomize", H.randomize, "voice")

  NoteLimits = {                        -- (Low, High and Split: Select learns a key)
    { name = "Low", handler = H.note_key, param = "low", path = "tg{tg}.note_low" },
    { name = "High", handler = H.note_key, param = "high", path = "tg{tg}.note_high" },
    edit("Shift", "tg{tg}.note_shift"), edit("Filter", "tg{tg}.note_filter.every"),
    edit("Filter Pos", "tg{tg}.note_filter.offset"), item("Split", H.split),
    edit("Vel Low", "tg{tg}.velocity_low"), edit("Vel High", "tg{tg}.velocity_high"),
  }
  Unison = items(H.unison, { { "Voices", "voices" }, { "Detune", "detune" }, { "Spread", "spread" } })
  Response = {}
  for _, source in ipairs(response.Sources) do
    Response[#Response + 1] = item(M.ControllerLabels[source] or source, H.response, source)
  end

  TGMenu = list {
    item("Voice", H.program),
    item("Bank", H.voice_bank),
    edit("Volume", "tg{tg}.volume"),
    { name = "Pan", handler = H.target, path = "tg{tg}.pan", when = multi },
    { name = "Reverb-Send", handler = H.target, path = "tg{tg}.reverb_send", when = multi },
    { name = "Delay-Send", handler = H.target, path = "tg{tg}.delay_send", when = multi },
    edit("Detune", "tg{tg}.detune"),
    edit("Cutoff", "tg{tg}.cutoff"),
    edit("Resonance", "tg{tg}.resonance"),
    submenu("Filter", Filter),
    submenu("Pitch Bend", PitchBend),
    submenu("Portamento", Portamento),
    edit("Poly/Mono", "tg{tg}.mono"),
    edit("Polyphony", "tg{tg}.polyphony"),
    edit("Phase", "tg{tg}.phase"),
    submenu("Modulation", Modulation),
    edit("Channel", "tg{tg}.channel"),
    { name = "Device", handler = H.device, param = 0 },
    submenu("Edit Voice", EditVoice),
    submenu("Note Limits", NoteLimits),
    { name = "Unison", handler = H.menu, menu = Unison, param = 0, when = multi },
    edit("Delay", "tg{tg}.delay_ms"),
    submenu("Compressor", Compressor),
    submenu("Response", Response),
  }

  -- each effect: its parameters, then the effects whose settings are in
  -- its section (the reverb's: Dattorro's)
  local function effect_item(effect)
    local menu = {}
    for i, param in ipairs(effect.params) do
      menu[i] = edit(fx.label(param.name), effect.name .. "." .. param.name)
    end
    for _, other in ipairs(fx.effects) do
      if other.section:match("^(.*)%.[%w_]+$") == effect.section then menu[#menu + 1] = effect_item(other) end
    end
    return submenu(fx.label(effect.name), menu)
  end
  Effects = {}
  for _, effect in ipairs(fx.effects) do
    if not effect.section:match("%.") then Effects[#Effects + 1] = effect_item(effect) end
  end

  Save = {
    item("Overwrite", H.save, "overwrite"),
    item("New", H.text, "performance_name"),
    item("Save as default", H.save, "default"),
    item("Export JSON", H.save, "export"),
  }
  Save[1].detail = function() return perfs.name(perfs.current()) end
  Performance = {
    item("Load", H.performance, "load"),
    submenu("Save", Save),
    item("Delete", H.performance, "delete"),
    item("Bank", H.perf_bank),
    edit("PCCH", "performance.select_channel"),
    item("Randomize", H.randomize, "every_tg"),
  }
  -- All TGs: the TG menu's settings (their labels there, at any depth)
  local labels = M.labels(TGMenu)
  AllTGs = {
    item("Voice", H.all_voice, "voice"), item("Bank", H.all_voice, "bank"),
  }
  for _, x in ipairs(M.AllTGItems) do
    local path, label = x, nil
    if type(x) == "table" then path, label = x[1], x[2] end
    AllTGs[#AllTGs + 1] = edit(label or labels[path] or path, "all." .. path)
  end
  -- the thru routes: param "N.from", "N.to"
  MIDIMenu = {}
  for route = 1, M.ThruRoutes do
    local n = route > 1 and tostring(route) or ""
    MIDIMenu[#MIDIMenu + 1] = item("Thru" .. n .. " In", H.thru, route .. ".from")
    MIDIMenu[#MIDIMenu + 1] = item("Thru" .. n .. " Out", H.thru, route .. ".to")
  end
  MIDIMenu[#MIDIMenu + 1] = item("Learn CC", H.learn, "learn")
  MIDIMenu[#MIDIMenu + 1] = item("Learn Mode", H.learn, "mode")
  MIDIMenu[#MIDIMenu + 1] = item("Learnt CCs", H.learn, "list")
  MIDIMenu[#MIDIMenu + 1] = item("Forget CCs", H.learn, "forget")

  -- Tone: the TGs' menus, in groups of M.TGGroup (TG1-8, TG9-16, ...;
  -- none if they all fit in one); a group whose TGs are not in use is
  -- passed over (first: its first TG)
  local tgs = native.md_tg_max()
  local Tone = {}
  if tgs <= M.TGGroup then
    for tg = 1, tgs do Tone[#Tone + 1] = submenu("TG" .. tg, TGMenu, tg) end
  else
    for first = 1, tgs, M.TGGroup do
      local last = math.min(first + M.TGGroup - 1, tgs)
      local group = {}
      for tg = first, last do group[#group + 1] = submenu("TG" .. tg, TGMenu, tg) end
      local it = submenu(first == last and "TG" .. first or ("TG%d-%d"):format(first, last), group)
      it.first = first
      Tone[#Tone + 1] = it
    end
  end
  Main = { submenu("Tone", Tone) }
  for _, it in ipairs(list {
    { name = "Effects", handler = H.menu, menu = Effects, param = 0, when = multi },
    { name = "Master Volume", handler = H.target, path = "master_volume", alone = true },
    submenu("Performance", Performance),
    { name = "All TGs", handler = H.menu, menu = AllTGs, param = 0, when = multi },
    submenu("MIDI", MIDIMenu),
    item("Problems", H.problems),
  }) do Main[#Main + 1] = it end
  Main.wrap = true      -- Down from the first item goes to the last, and back
  Root = { submenu("MiniDexed", Main) }

  local m = {}
  m.root, m.main, m.tg, m.effects = Root, Main, TGMenu, Effects
  m.tone = Tone
  m.edit_voice, m.operator, m.save = EditVoice, Operator, Save
  m.pitch_bend, m.portamento, m.performance = PitchBend, Portamento, Performance
  m.modulation, m.modulation_parameters = Modulation, ModulationParameters
  m.note_limits, m.unison, m.all_tgs, m.midi = NoteLimits, Unison, AllTGs, MIDIMenu
  m.response = Response
  return m
end

return M
