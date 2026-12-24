-- menu/layout.lua: the menus' data, apart from menu.lua's engine: the menus
-- themselves (M.Menus) and how values step and show (M.Looks). Change them
-- from SD:/lua/startup.lua, which runs before the menus are built:
--
--   local layout = require "menu.layout"
--   table.insert(layout.Menus.tg, 3, { "Bend", "pitch_bend.range" })
--   layout.Menus.main[2][1] = "FX"
--   layout.Looks.pan = nil                  -- (as a number)
--
-- or with a copy of this file as SD:/lua/menu/layout.lua, which replaces it.
-- Scripts can also change the menus built (the menu.build hook).
--
--   layout.Menus              the menus, by name (below)
--   layout.TGGroup            Tone's TG menus in groups of this many
--   layout.Looks              how a target's value steps and shows, by its name,
--                             where the default will not do (below)
--   layout.Format             the formats by name: fn(v [, get]) -> text.
--                             get(name), for an operator's, gives its other
--                             parameters (the frequency's formats)
--   layout.Labels, .ShapeNames   names as shown
--   layout.EmptyVoices        voice names the program steps pass over
--   layout.range_of(t)        the { min, max, step, format, ... } a target
--                             (targets.lua) is stepped by; nil if it cannot be
--   layout.to_number(p, v), layout.from_number(p, n)   a value as the
--                             number a menu steps, and back
--   layout.labels(menu)       [target's name] = its item's name in menu
--   layout.build(H)           the menus, made of M.Menus: { root = , main = ,
--                             tg = , ... }, each a list of items as menu.lua
--                             has them: { name, handler, menu, path, param }

local native = require "native"
local card = require "card"
local voices = require "voices"
local channels = require "channels"
local fault = require "fault"
local perfs = require "performance"
local perf = require "perffile"
local config = require "config"
local display = require "display"
local fx = require "fx"
local waves = require "waves"
local synth = require "synth"
local util = require "util"

local M = {}

M.MaxVoiceBank, M.VoicesPerBank = voices.MaxBank, voices.PerBank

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
  overdrive = { format = F.db },
  ["compressor.pre_gain"] = { format = F.db }, ["compressor.threshold"] = { format = F.db },
  ["compressor.ratio"] = { format = F.ratio }, ["compressor.attack"] = { format = F.ms },
  ["compressor.release"] = { step = 10, format = F.ms },
  ["tempo.source"] = { format = names(config.row("tempo.source").choices) },    -- (as the file has them)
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

---------------------------------------------------------------------------
-- Names the menus show

-- The response shapes (response.Shapes; another shows its own name)
M.ShapeNames = { linear = "Linear", soft = "Soft", hard = "Hard", ["s-curve"] = "S-Curve" }

-- Voice names that mean an empty slot (the program steps pass over them)
M.EmptyVoices = {
  ["EMPTY     "] = true, ["          "] = true,
  ["----------"] = true, ["~~~~~~~~~~"] = true,
}

---------------------------------------------------------------------------
-- The menus

-- Tone's TG menus are in groups of this many (TG1-8, TG9-16, ...)
M.TGGroup = 8

-- Tone: the TGs' menus; more than TGGroup, in groups (first: a group's
-- first TG. One whose TGs are not in use is passed over)
local function tone()
  local tgs, groups = native.md_tg_max(), {}
  for first = 1, tgs, M.TGGroup do
    local last = math.min(first + M.TGGroup - 1, tgs)
    local group = {}
    for tg = first, last do group[#group + 1] = { "TG" .. tg, menu = "tg", param = tg } end
    if tgs <= M.TGGroup then return group end
    groups[#groups + 1] = { first == last and "TG" .. first or ("TG%d-%d"):format(first, last),
                            menu = group, first = first }
  end
  return groups
end

-- The effects: each one's parameters, then those whose settings are in its
-- section (the reverb's: Dattorro's)
local function effects(section)
  local list = {}
  for _, effect in ipairs(fx.effects) do
    if effect.section:match("^(.*)%.[%w_]+$") == section then
      -- ("compressor.ratio" is a TG's: targets.lua)
      local menu = { prefix = (effect.name == "compressor" and "master." or "") .. effect.name .. "." }
      for i, param in ipairs(effect.params) do menu[i] = { fx.label(param.name), param.name } end
      for _, other in ipairs(effects(effect.section)) do menu[#menu + 1] = other end
      list[#list + 1] = { fx.label(effect.name), menu = menu }
    end
  end
  return list
end

-- Each menu is a list of items (or a function that makes one, as the menus
-- are built):
--   { "Cutoff", "cutoff" }      edits a target (targets.lua: a TG setting, a
--                               voice or an effect's parameter, a setting):
--                               the menu's prefix, then this. {tg} in it is
--                               the TG whose menu it is in; {op}, {ctl} (any
--                               other name) its list's param
--   "level"                     the same, with the target's own name
--   { "Store", "@store", param }   a screen of its own: a handler of menu.lua's
--                               (menu.handlers), which has the param
--   { "Filter", menu = "filter", param = }   opens a menu: by its name here,
--                               or a list
-- and it may have
--   path = "display.show_cc_edits"   a target whatever the prefix
--   multi = true                only on a Pi that plays several TGs
--   locked = true               only while the SD card is read-only (boot.mode)
--   alone = true                its name alone on line 1
--   detail = fn() -> text       shown on line 1 while it is highlighted
--   handler = "note_key"        for a target with a handler of its own
-- wrap = true: Down from the first item goes to the last, and back.
M.Menus = {
  root = { { "MiniDexed", menu = "main" } },            -- (where the menus start)
  main = { wrap = true,
    { "Tone", menu = "tone" }, { "Effects", menu = "effects", multi = true },
    { "Master Volume", "master_volume", alone = true }, { "Performance", menu = "performance" },
    { "All TGs", menu = "all_tgs", multi = true }, { "MIDI", menu = "midi" },
    { "Problems", "@problems" },
    { "SD Card", "@card", locked = true },
  },
  tone = tone,
  effects = effects,

  tg = { prefix = "tg{tg}.",
    { "Voice", "@program" }, { "Bank", "@voice_bank" }, { "Volume", "volume" },
    { "Pan", "pan", multi = true }, { "Reverb-Send", "reverb_send", multi = true },
    { "Delay-Send", "delay_send", multi = true }, { "Detune", "detune" },
    { "Overdrive", "overdrive" },
    { "Cutoff", "cutoff" }, { "Resonance", "resonance" }, { "Filter", menu = "filter" },
    { "Pitch Bend", menu = "pitch_bend" }, { "Portamento", menu = "portamento" },
    { "Poly/Mono", "mono" }, { "Polyphony", "polyphony" }, { "Phase", "phase" },
    { "Modulation", menu = "modulation" }, { "Channel", "channel" }, { "Device", "@device" },
    { "Edit Voice", menu = "edit_voice" }, { "Note Limits", menu = "note_limits" },
    { "Unison", menu = "unison", multi = true }, { "Delay", "delay_ms" },
    { "Compressor", menu = "compressor" }, { "Response", menu = "response" },
  },
  filter = { prefix = "tg{tg}.",
    { "Mode", "filter.mode" }, { "Cutoff", "cutoff" }, { "Resonance", "resonance" },
    { "Drive", "filter.drive" }, { "Output", "filter.output" }, { "Poles", "filter.poles" },
  },
  pitch_bend = { prefix = "tg{tg}.pitch_bend.", { "Bend Range", "range" }, { "Bend Step", "step" } },
  portamento = { prefix = "tg{tg}.portamento.",
    { "Mode", "mode" }, { "Glissando", "glissando" }, { "Time", "time" },
  },
  modulation = {
    { "Mod. Wheel", menu = "modulation_parameters", param = "mod_wheel" },
    { "Foot Control", menu = "modulation_parameters", param = "foot_control" },
    { "Breath Control", menu = "modulation_parameters", param = "breath_control" },
    { "Aftertouch", menu = "modulation_parameters", param = "aftertouch" },
  },
  modulation_parameters = { prefix = "tg{tg}.{ctl}.",
    { "Range", "range" }, { "Pitch", "pitch" }, { "Amplitude", "amplitude" }, { "EG Bias", "eg_bias" },
  },
  note_limits = { prefix = "tg{tg}.",           -- (Low, High and Split: Select learns a key)
    { "Low", "note_low", handler = "note_key", param = "low" },
    { "High", "note_high", handler = "note_key", param = "high" }, { "Shift", "note_shift" },
    { "Filter", "note_filter.every" }, { "Filter Pos", "note_filter.offset" },
    { "Split", "@split" }, { "Vel Low", "velocity_low" }, { "Vel High", "velocity_high" },
  },
  unison = {
    { "Voices", "@unison", "voices" }, { "Detune", "@unison", "detune" }, { "Spread", "@unison", "spread" },
  },
  compressor = { prefix = "tg{tg}.compressor.",
    { "On", "enabled" }, { "Pre-gain", "pre_gain" }, { "Threshold", "threshold" },
    { "Ratio", "ratio" }, { "Attack", "attack" }, { "Release", "release" },
  },
  response = {
    { "Velocity", "@response", "velocity" }, { "Mod. Wheel", "@response", "mod_wheel" },
    { "Foot Control", "@response", "foot_control" }, { "Breath Control", "@response", "breath_control" },
    { "Aftertouch", "@response", "aftertouch" },
  },

  -- (the voice editor's names are voices.lua's fields')
  edit_voice = { prefix = "tg{tg}.voice.",
    { "OP1", menu = "operator", param = 1 }, { "OP2", menu = "operator", param = 2 },
    { "OP3", menu = "operator", param = 3 }, { "OP4", menu = "operator", param = 4 },
    { "OP5", menu = "operator", param = 5 }, { "OP6", menu = "operator", param = 6 },
    "algorithm", "feedback", "pitch_eg.rate1", "pitch_eg.rate2", "pitch_eg.rate3", "pitch_eg.rate4",
    "pitch_eg.level1", "pitch_eg.level2", "pitch_eg.level3", "pitch_eg.level4", "osc_sync",
    "lfo.speed", "lfo.delay", "lfo.pitch_depth", "lfo.amp_depth", "lfo.sync", "lfo.wave",
    "pitch_mod_sens", "transpose", "random_pitch", "pitch_eg_range", "pitch_eg_velocity",
    { "Name", "@text", "voice_name" }, { "Store", "@store" }, { "Randomize", "@randomize", "voice" },
  },
  operator = { prefix = "tg{tg}.op{op}.",
    "level", "wave", "p1", "p2", "amount_velocity", "coarse", "fine", "detune", "mode",
    "tx81z.mode", "tx81z.coarse", "tx81z.fine", "tx81z.range", "eg_shift", "key_curve",
    "rate1", "rate2", "rate3", "rate4", "level1", "level2", "level3", "level4", "breakpoint",
    "left_depth", "right_depth", "left_curve", "right_curve", "rate_scaling", "amp_mod_sens",
    "velocity_sens", "on",
  },

  performance = {
    { "Load", "@performance", "load" }, { "Save", menu = "save" }, { "Delete", "@performance", "delete" },
    { "Bank", "@perf_bank" }, { "PCCH", "performance.select_channel" },
    { "Randomize", "@randomize", "every_tg" },
  },
  save = {
    { "Overwrite", "@save", "overwrite", detail = function() return perfs.name(perfs.current()) end },
    { "New", "@text", "performance_name" }, { "Save as default", "@save", "default" },
    { "Export JSON", "@save", "export" },
  },
  -- (set on every TG at once; named as in the TG's menu)
  all_tgs = { prefix = "all.",
    { "Voice", "@all_voice", "voice" }, { "Bank", "@all_voice", "bank" }, "volume", "pan",
    "reverb_send", "detune", "cutoff", "resonance", "pitch_bend.range", { "Porta Time", "portamento.time" },
    "mono", "channel", "delay_send", { "Compressor", "compressor.enabled" }, "polyphony", "phase",
  },
  midi = {                      -- (a second thru route's: "2.from", "2.to")
    { "Thru In", "@thru", "1.from" }, { "Thru Out", "@thru", "1.to" },
    { "Learn CC", "@learn", "learn" }, { "Learn Mode", "@learn", "mode" },
    { "Learnt CCs", "@learn", "list" }, { "Forget CCs", "@learn", "forget" },
  },
}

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

-- The name of an item that has none: a voice parameter's label, an effect
-- parameter's, or the TG menu's name for it (tg: the TG menu)
local function own_name(path, tg)
  local field = voices.OpField[path:match("%.op{op}%.(.+)$") or ""]
                or voices.VoiceField[path:match("%.voice%.(.+)$") or ""]
  return field and field[3] or tg and M.labels(tg)[path:match("^all%.(.+)$")] or path
end

function M.build(H)
  local menus = {}
  local multi, locked = native.md_tg_max() > 1, card.locked()
  local menu_of
  local function item(x, prefix)
    if type(x) == "string" then x = { false, x } end
    local it, what = { name = x[1], param = x[3] }, x[2] or ""
    for k, v in pairs(x) do if type(k) == "string" then it[k] = v end end
    local handler = what:match("^@(.+)$")
    if x.menu then
      it.handler, it.menu = H.menu, menu_of(x.menu)
      if not it.menu then handler = "menu " .. tostring(x.menu) end
    else
      if not handler then it.path = x.path or prefix .. what end
      handler = x.handler or handler or "target"
      it.handler = H[handler]
    end
    if not it.handler or x.menu and not it.menu then    -- (a user's table)
      fault.warn("menu.layout", ("%s: no %s"):format(tostring(x[1]), handler))
      return nil
    end
    it.name = it.name or own_name(it.path, menus.tg)
    return it
  end
  local function fill(menu, list)
    if type(list) == "function" then list = list() end
    menu.wrap = list.wrap
    for _, x in ipairs(list) do
      local o = type(x) == "table" and x or {}
      if (multi or not o.multi) and (locked or not o.locked) then
        menu[#menu + 1] = item(x, list.prefix or "")
      end
    end
    return menu
  end
  function menu_of(m)           -- by its name (made once), or a list
    if type(m) == "table" then return fill({}, m) end
    if not menus[m] and M.Menus[m] then
      menus[m] = {}
      fill(menus[m], M.Menus[m])
    end
    return menus[m]
  end
  menu_of "tg"                  -- (first: the names of all_tgs')
  for name in pairs(M.Menus) do menu_of(name) end
  return menus
end

return M
