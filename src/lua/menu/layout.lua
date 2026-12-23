-- menu/layout.lua: the menus' data, apart from menu.lua's engine: how values
-- show, the range of each editable value, and the menus themselves
-- (M.build). The voice parameters are voices.lua's fields. A card's
-- SD:/lua/menu/layout.lua replaces this file: change it there to reorder,
-- rename or leave out items without copying the engine (scripts can also
-- add items: the menu.build hook).
--
--   layout.Format             the formats by name: fn(v [, get]) -> text
--   layout.SettingParameters, .TGParameters, .VoiceParameters,
--     .OPParameters           the editable values' { min, max, step, format }
--   layout.range(min, max, step, format)   a new one
--   layout.to_number(p, v), layout.from_number(p, n)   a value as the
--                             number a menu steps, and back
--   layout.VoiceItems, .OpItems   the voice editor's items, in order
--   layout.Labels, .ControllerLabels, .ShapeNames   names as shown
--   layout.EmptyVoices        voice names the program steps pass over
--   layout.AllTGItems         the settings All TGs sets on every TG
--   layout.TGGroup            Tone's TG menus in groups of this many
--   layout.ThruRoutes         the thru routes the MIDI menu sets
--   layout.tg_labels(menu)    [TG setting path] = its item's name in menu
--   layout.build(E)           the menus (below)
--
-- A format is fn(value [, get]) -> the text shown: get(name), for an
-- operator's, gives its other parameters (the frequency's formats).
--
-- An item is { name = "Volume", handler = H.tg, param = "volume" }: the
-- handlers are menu.lua's (menu.handlers); a submenu's handler is H.menu,
-- with menu = { item, ... }.

local native = require "native"
local voices = require "voices"
local channels = require "channels"
local perfs = require "performance"
local perf = require "perffile"
local display = require "display"
local fx = require "fx"
local waves = require "waves"
local response = require "response"
local synth = require "synth"
local util = require "util"

local M = {}

M.MaxVoiceBank, M.VoicesPerBank = voices.MaxBank, voices.PerBank
local MaxVoiceBank, VoicesPerBank = M.MaxVoiceBank, M.VoicesPerBank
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

local function to_detune(v)             -- (the voice keeps -7..7 as 0..14)
  return to_signed(v - 7)
end

local to_note = util.note_name

M.Format = {
  volume = to_volume,
  pan = to_pan,
  midi_channel = to_midi_channel,
  on_off = to_on_off,
  algorithm = function(v)               -- (33-128: a script's, with its name)
    local name = v >= 32 and package.loaded.algorithms and package.loaded.algorithms.name(v + 1)
    return name and ("%d %s"):format(v + 1, name) or tostring(v + 1)
  end,
  lfo_wave = choice(voices.Waves, 1),     -- (Waves[0]: triangle)
  transpose = function(v) return to_note(v + 36) end,         -- (0: C1, 24: C3)
  breakpoint = function(v) return to_note(v + 21) end,        -- (0: A-1)
  curve = choice(voices.Curves, 1),
  osc_mode = names { "Ratio", "Fixed" },
  detune = to_detune,
  poly_mono = names { "Poly", "Mono" },
  polyphony = function(v) return v == 0 and "Default" or tostring(v) end,  -- (0: engine.polyphony)
  note = to_note,
  signed = to_signed,
  every = function(v) return v == 1 and "All" or "1 in " .. v end,
  op_wave = function(v)
    local w = waves.find(v)
    return w and w.label or tostring(v)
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
function M.range(min, max, step, format)
  return { min = min, max = max, step = step or 1, format = format }
end
local range = M.range

-- The number a menu steps for a value, and back
function M.to_number(p, v)
  if p.to_number then return p.to_number(v) end
  return v
end

function M.from_number(p, n)            -- (not "and/or": a switch's value can be false)
  if p.from_number then return p.from_number(n) end
  return n
end

local function channel_range()
  local p = range(1, #channels.All, 1, F.midi_channel)
  p.to_number = function(v) return perf.to_number("channel", v) end
  p.from_number = function(n) return perf.from_number("channel", n) end
  return p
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

-- The settings (configschema.lua's paths) the menus change while running
-- (config.set: from the next boot as the file has them)
M.SettingParameters = {
  ["performance.select_channel"] = channel_range(),
}

-- The TG parameters, by their path in a performance file: the range is
-- the TG setting's (lua/perffile.lua: a switch is 0-1, a choice 0 to the
-- last); here only how they step and show ({ step, format }: by 1, as a
-- number, a switch as on/off, a choice by its names, unless TGLook says)
M.TGParameters = {
  ["bank"] = range(1, MaxVoiceBank),
  ["voice"] = range(1, VoicesPerBank),
  ["channel"] = channel_range(),                -- then omni, off
  ["delay_ms"] = { min = perf.by_path.delay_ms.min, max = perf.by_path.delay_ms.max,
                   next = delay_next, format = F.ms_fine, default = perf.by_path.delay_ms[3] },
}
local TGLook = {
  volume = { "VolumeStep", F.volume }, pan = { "VolumeStep", F.pan },   -- (volume_step)
  mono = { 1, F.poly_mono }, polyphony = { 1, F.polyphony },
  ["compressor.pre_gain"] = { 1, F.db }, ["compressor.threshold"] = { 1, F.db },
  ["compressor.ratio"] = { 1, F.ratio }, ["compressor.attack"] = { 1, F.ms },
  ["compressor.release"] = { 10, F.ms },
}
-- A range stepped by synth.VolumeStep, read at each step (a user may change it)
local VolumeStep = { __index = function(_, k)
  if k == "step" then return synth.VolumeStep end
end }
function M.volume_step(p)
  p.step = nil
  return setmetatable(p, VolumeStep)
end
-- (each setting that is a number, a switch or a choice)
local Editable = { number = true, bool = true, choice = true }
for _, row in ipairs(perf.tg_schema) do
  if Editable[row[2]] and not M.TGParameters[row[1]] then
    local look = TGLook[row[1]] or (row[2] == "bool" and { 1, F.on_off })
                 or (row.choices and { 1, choice(row.choices, 0) }) or {}
    local max = row.max or (row.choices and #row.choices - 1) or 1
    local p = range(row.min or 0, max, look[1], look[2])
    if row.choices or row[2] == "bool" then
      p.to_number = function(v) return perf.to_number(row, v) end
      p.from_number = function(n) return perf.from_number(row, n) end
    end
    if look[1] == "VolumeStep" then M.volume_step(p) end
    p.default = row[3]                  -- (the value, not its number: to_number)
    M.TGParameters[row[1]] = p
  end
end

-- The voice's parameters by name (voices.lua's fields): 0 to the engine's
-- limit, shown as the field's format says
M.VoiceParameters, M.OPParameters = {}, {}
for _, f in ipairs(voices.VoiceFields) do
  M.VoiceParameters[f[1]] = range(0, voices.field_max(f), 1, F[f.format])
end
for _, f in ipairs(voices.OpFields) do
  M.OPParameters[f[1]] = range(0, voices.field_max(f), 1, F[f.format])
end
for _, f in ipairs(voices.ExtFields) do
  M.OPParameters[f[1]] = range(0, voices.field_max(f), 1, F[f.format])
end
for _, f in ipairs(voices.VoiceExtFields) do
  M.VoiceParameters[f[1]] = range(0, voices.field_max(f), 1, F[f.format])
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

-- An item for each voice field named in names (fields: by name)
local function field_items(handler, names, fields)
  local menu = {}
  for i, name in ipairs(names) do
    menu[i] = { name = fields[name][3], handler = handler, param = name }
  end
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

-- The labels of the TG settings in menu (a TG's), at any depth: [path] =
-- the name of the first item that sets it
function M.tg_labels(menu)
  local labels = {}
  local function walk(m, depth)
    for _, it in ipairs(m) do
      if it.handler == Handlers.tg and type(it.param) == "string" and not labels[it.param] then
        labels[it.param] = it.name
      end
      if type(it.menu) == "table" and depth < 8 then walk(it.menu, depth + 1) end
    end
  end
  walk(menu, 1)
  return labels
end

-- The menus: { root = , main = , tg = , ... } (menu.lua keeps them as
-- menu.menus; root is the one it starts at). E: the engine's
-- { H = the handlers, fx_menu }.
function M.build(E)
  local H, fx_menu = E.H, E.fx_menu
  Handlers = H
  local Root, Main, TGMenu, Effects, EditVoice, Operator, Save
  local PitchBend, Portamento, Filter, Compressor, Performance, Modulation, ModulationParameters
  local NoteLimits, Unison, AllTGs, MIDIMenu, Response
  local multi = native.md_tg_max() > 1

  PitchBend = items(H.tg, {
    { "Bend Range", "pitch_bend.range" }, { "Bend Step", "pitch_bend.step" },
  })
  Portamento = items(H.tg, {
    { "Mode", "portamento.mode" }, { "Glissando", "portamento.glissando" },
    { "Time", "portamento.time" },
  })
  Filter = items(H.tg, {
    { "Mode", "filter.mode" }, { "Cutoff", "cutoff" }, { "Resonance", "resonance" },
    { "Drive", "filter.drive" }, { "Output", "filter.output" }, { "Poles", "filter.poles" },
  })
  Compressor = items(H.tg, {
    { "On", "compressor.enabled" }, { "Pre-gain", "compressor.pre_gain" },
    { "Threshold", "compressor.threshold" }, { "Ratio", "compressor.ratio" },
    { "Attack", "compressor.attack" }, { "Release", "compressor.release" },
  })
  -- param: the parameter, after the controller (Modulation's param):
  -- "mod_wheel" .. "." .. "range"
  ModulationParameters = items(H.modulation, {
    { "Range", "range" }, { "Pitch", "pitch" }, { "Amplitude", "amplitude" }, { "EG Bias", "eg_bias" },
  })
  Modulation = {}
  for _, c in ipairs(perf.Controllers) do
    Modulation[#Modulation + 1] = submenu(M.ControllerLabels[c] or c, ModulationParameters, c)
  end

  Operator = field_items(H.op, M.OpItems, voices.OpField)

  EditVoice = {}
  for op = 1, 6 do EditVoice[#EditVoice + 1] = submenu("OP" .. op, Operator, op) end
  for _, it in ipairs(field_items(H.voice, M.VoiceItems, voices.VoiceField)) do
    EditVoice[#EditVoice + 1] = it
  end
  EditVoice[#EditVoice + 1] = item("Name", H.text, "voice_name")
  EditVoice[#EditVoice + 1] = item("Store", H.store)
  EditVoice[#EditVoice + 1] = item("Randomize", H.randomize, "voice")

  NoteLimits = items(H.notes, {
    { "Low", "low" }, { "High", "high" }, { "Shift", "shift" }, { "Filter", "filter" },
    { "Filter Pos", "filter_pos" }, { "Split", "split" },
  })
  NoteLimits[#NoteLimits + 1] = item("Vel Low", H.tg, "velocity_low")
  NoteLimits[#NoteLimits + 1] = item("Vel High", H.tg, "velocity_high")
  Unison = items(H.unison, { { "Voices", "voices" }, { "Detune", "detune" }, { "Spread", "spread" } })
  Response = {}
  for _, source in ipairs(response.Sources) do
    Response[#Response + 1] = item(M.ControllerLabels[source] or source, H.response, source)
  end

  TGMenu = list {
    item("Voice", H.program),
    item("Bank", H.voice_bank),
    item("Volume", H.tg, "volume"),
    { name = "Pan", handler = H.tg, param = "pan", when = multi },
    { name = "Reverb-Send", handler = H.tg, param = "reverb_send", when = multi },
    { name = "Delay-Send", handler = H.tg, param = "delay_send", when = multi },
    item("Detune", H.tg, "detune"),
    item("Cutoff", H.tg, "cutoff"),
    item("Resonance", H.tg, "resonance"),
    submenu("Filter", Filter),
    submenu("Pitch Bend", PitchBend),
    submenu("Portamento", Portamento),
    item("Poly/Mono", H.tg, "mono"),
    item("Polyphony", H.tg, "polyphony"),
    item("Phase", H.tg, "phase"),
    submenu("Modulation", Modulation),
    item("Channel", H.tg, "channel"),
    { name = "Device", handler = H.device, param = 0 },
    submenu("Edit Voice", EditVoice),
    submenu("Note Limits", NoteLimits),
    { name = "Unison", handler = H.menu, menu = Unison, param = 0, when = multi },
    item("Delay", H.tg, "delay_ms"),
    submenu("Compressor", Compressor),
    submenu("Response", Response),
  }

  -- each effect in the route (those in another's section are in its
  -- menu: Dattorro's in the reverb's)
  Effects = {}
  for _, effect in ipairs(fx.effects) do
    if not effect.section:match("%.") then
      Effects[#Effects + 1] = { name = fx.label(effect.name), handler = H.menu,
              menu = fx_menu(effect), param = 0 }
    end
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
    item("PCCH", H.setting, "performance.select_channel"),
    item("Randomize", H.randomize, "every_tg"),
  }
  -- All TGs: the TG menu's settings (their labels there, at any depth)
  local labels = M.tg_labels(TGMenu)
  AllTGs = {
    item("Voice", H.all_voice, "voice"), item("Bank", H.all_voice, "bank"),
  }
  for _, x in ipairs(M.AllTGItems) do
    local path, label = x, nil
    if type(x) == "table" then path, label = x[1], x[2] end
    AllTGs[#AllTGs + 1] = item(label or labels[path] or path, H.all, path)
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
    item("Master Volume", H.master_volume),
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
