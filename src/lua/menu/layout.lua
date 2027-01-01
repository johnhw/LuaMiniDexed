-- menu/layout.lua: the menus' data, apart from menu.lua's engine: the menus
-- themselves (M.Menus) and how values step and show (M.Looks). Change them
-- from SD:/lua/startup.lua, which runs before the menus are built:
--
--   local layout = require "menu.layout"
--   table.insert(layout.Menus.tg, 3, { "Bend", "pitch_bend.range" })
--   layout.Menus.main[3][1] = "FX"
--   layout.Looks.pan = nil                  -- (as a number)
--
-- or with a copy of this file as SD:/lua/menu/layout.lua, which replaces it.
-- Scripts can also change the menus built (the menu.build hook).
--
--   layout.Menus              the menus, by name (below)
--   layout.insert(menu, after, item, ...), layout.remove(menu, what)   items put
--                             in after another, or one taken out: named by what it edits
--   layout.TGGroup            Tone's TG menus in groups of this many
--   layout.Looks              how a target's value steps and shows, by its name,
--                             where the default will not do (below)
--   layout.Format             the formats by name: fn(v [, get]) -> text.
--                             get(name), for a part of the voice (an operator),
--                             gives its other parameters (the frequency's formats)
--   layout.Labels, .ShapeNames   names as shown
--   layout.EmptyVoices        voice names the program steps pass over
--   layout.range_of(t)        the { min, max, step, format, ... } a target
--                             (targets.lua) is stepped by; nil if it cannot be
--   layout.shown(p, t, tg, v, get)   a target's value as it shows: its range now,
--                             its number, its text (get: layout.part_getter's, for a part)
--   layout.to_number(p, v), layout.from_number(p, n)   a value as the
--                             number a menu steps, and back
--   layout.labels(menu)       [target's name] = its item's name in menu
--   layout.build(H)           the menus, made of M.Menus: { root = , main = ,
--                             tg = , ... }, each a list of items as menu.lua
--                             has them: { name, handler, menu, path, param }
--   layout.of(core)           the layout for the TGs that play that synth core (cores.lua): this
--                             one, for the first; for another one like it, with Menus, Looks and
--                             EmptyVoices of its own, made of these as this file has them (a
--                             script changes it as this one: layout.of(cores.by.pad).Menus)

local ffi = require "ffi"
local native = require "native"
local card = require "card"
local cores = require "cores"
local kinds = require "kinds"
local channels = require "channels"
local fault = require "fault"
local modmatrix = require "modmatrix"
local perfs = require "performance"
local perf = require "perffile"
local config = require "config"
local display = require "display"
local fx = require "fx"
local synth = require "synth"
local util = require "util"

local M = {}

---------------------------------------------------------------------------
-- Value formatting

local Block = "\255"                    -- the block character

-- The number, then a bar of what is left of the line between the arrows (10 on a 16-column display)
local function to_volume(v)
  local length = math.max(display.columns() - 6, 1)
  local filled = math.floor((v * length + 63) / 127)
  return ("%-3d "):format(v) .. (Block):rep(filled) .. ("."):rep(length - filled)
end

-- L16, C or R16, then a marker on a line, ":" at the centre
local function to_pan(v)
  local length = math.max(display.columns() - 7, 3)
  local half = math.floor(length / 2)
  local marker = ("."):rep(half) .. ":" .. ("."):rep(length - half - 1)
  local i = math.min(math.floor(v * length / 127), length - 1)
  local side = v == 64 and "C" or (v < 64 and "L" or "R") .. math.abs(v - 64)
  return ("%-3s "):format(side) .. marker:sub(1, i) .. Block .. marker:sub(i + 2)
end

-- A channel by its place in channels.All (1-18: 1-16, omni, off)
local function to_midi_channel(n) return channels.name(channels.All[n]) end

local function names(list)
  return function(v) return list[v + 1] or tostring(v) end
end

local to_on_off = names { "Off", "On" }

-- A name of a list (a file's: "full_time", "saw_down") as the menus show
-- it, in words ("Full time", "Saw down"); M.Labels: where the words differ
M.Labels = { sample_hold = "Sample/Hold", midi = "MIDI", svf = "SVF", pre_gain = "Pre-gain", enabled = "On" }
local function label(name) return M.Labels[name] or fx.label(name) end
-- (an item's: each word with a capital)
local function title(name) return M.Labels[name] or kinds.title(name) end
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
  transpose = function(v) return to_note(v + 60) end,         -- (0: C3)
  detune = to_signed,
  poly_mono = names { "Poly", "Mono" },
  mono_priority = names { "As the synth", "Last", "Highest", "Lowest" },
  polyphony = function(v) return v == 0 and "Default" or tostring(v) end,  -- (0: engine.polyphony)
  note = to_note,
  signed = to_signed,
  every = function(v) return v == 1 and "All" or "1 in " .. v end,
  db = function(v) return to_signed(v) .. " dB" end,
  ms = function(v) return v .. " ms" end,
  semitones = function(v) return kinds.with_unit(tostring(v), "st") end,
  ratio = function(v) return v .. ":1" end,
}
local F = M.Format
M.names, M.choice = names, choice       -- (for a core's menus)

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

-- How a target's value steps and shows, by its name (targets.lua's; one key for
-- all of several parts alike, an operator's "op.level"), unless as a number by 1, a switch as Off and
-- On, a choice by its names, a voice parameter as its field says
-- (voices.lua), an effect's as fx.lua does:
--   format = fn(v [, get]) -> text
--   step = n, or fn() -> n
--   next = fn(v, up) -> v, for steps that are not even
--   range = fn(p, tg, n, get) -> p, the range now, if another value decides it
--           (n: which part, an operator's number)
--   to_number, from_number   (above)
--   shown_by = 100, shown_from = 1   the number in the text is the value times this, and this more: so it is typed
--           (menukeys.lua) and on a segment display
local CentsFormats = {}         -- [cents a step] = its format
local function volume_step() return synth.VolumeStep end        -- (a constant a user may change)
M.Looks = {
  master_volume = { step = volume_step, format = F.volume },
  volume = { step = volume_step, format = F.volume },
  pan = { step = volume_step, format = F.pan },
  mono = { format = F.poly_mono }, mono_priority = { format = F.mono_priority }, polyphony = { format = F.polyphony },
  overdrive = { format = F.db },
  detune = { range = function(p, tg)            -- (in steps, of as many cents as the TG's synth has them)
    local cents = cores.of(tg).DetuneCents
    p.format = CentsFormats[cents] or function(v) return kinds.with_unit(to_signed(v * cents), "ct") end
    CentsFormats[cents] = p.format
    p.shown_by = cents
    return p
  end },
  ["pitch_bend.range"] = { format = F.semitones }, ["pitch_bend.step"] = { format = F.semitones },
  delay_ms = { next = delay_next, format = F.ms_fine },
  note_low = { format = F.note }, note_high = { format = F.note }, note_shift = { format = F.signed },
  ["note_filter.every"] = { format = F.every },
  ["note_filter.offset"] = { range = function(p, tg)
    local every = synth.get(tg, "note_filter.every")
    p.max = every - 1
    p.format, p.shown_from = function(v) return ("%d of %d"):format(v + 1, every) end, 1
    return p
  end },
  synth = { format = function(i)
    local c = cores.list[i + 1]
    return c and c.Label or tostring(i)
  end },
  ["tempo.source"] = { format = choice(config.row("tempo.source").choices, 0) },
}

-- A macro by its own name, if the performance gives it one
for n = 1, modmatrix.Macros do
  M.Looks["macro" .. n] = { name = "Macro " .. n, range = function(p)
    local _, name = modmatrix.macro(n)
    p.label = name ~= "" and name or nil
    return p
  end }
end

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
local function make_range(L, t, name)
  local p = { min = t.min, max = t.max, step = 1 }
  local _, field = L.core.functions.voice_field(t.name:match("^voice%.(.+)$") or t.name)
  if t.row and not t.numbers then
    if not row_range(p, t.row) then return false end
    -- (the default's value, not its number: to_number; a TG's channel has
    -- none here: "off" would silence it)
    if t.kind == "config" then p.default = config.default(t.path)
    elseif t.name ~= "channel" then p.default = t.row[3] end
    if t.kind == "script" then          -- (named and written as its menu item is: items.lua, setting_item)
      local row = t.row
      p.name = row.label or title(row[1])
      p.format = function(n) return kinds.row_text(row, perf.from_number(row, n)) end
    end
  elseif t.kind == "effect" or t.kind == "venue" then
    local param = fx.by_name[t.effect or "eq"].by[t.param]
    -- (a log step is a ratio, not a step of the grid)
    p.step, p.default, p.name = not param.log and param.step or nil, param.default, title(t.param)
    p.next = function(v, up) return fx.step(param, v, up) end
    p.format = param.name == "ratio" and function(v) return F.ratio(fx.text(param, v)) end or function(v) return fx.text(param, v) end
    p.shown_by = fx.percent(param) and 100 or nil
  elseif field then
    p.name, p.format = field[3], F[field.format] or type(field.format) == "function" and field.format or nil
    p.step = field.step or p.step
  end
  if not p.min or not p.max then return false end
  local look = L.Looks[name] or {}
  if look.next then p.step = nil end
  for k, v in pairs(look) do p[k] = v end
  if type(p.step) == "function" then
    p.step_now, p.step = p.step, nil
    setmetatable(p, Step)
  end
  return p
end

-- The p of target t (one for all TGs, and for the parts alike: t.key); its name = the
-- parameter's own, if it has one (a voice's, an effect's); label = what the
-- operator's wave calls it, if it does
M.ranges = {}                   -- [a name of Looks] = its p (or false)
function M.range_of(t)
  local name, L = t.key or t.name, t.core and M.of(t.core) or M
  if t.kind == "script" then return make_range(L, t, name) or nil end   -- (another once it is loaded again)
  if L.ranges[name] == nil then L.ranges[name] = make_range(L, t, name) end
  return L.ranges[name] or nil
end

-- A target's value v (as its get gives it; of TG tg) as it shows: its range now (some depend
-- on another value: get, below), the number it is stepped as, and its text
function M.shown(p, t, tg, v, get)
  if p.range then p = p.range(p, tg, t.part and t.part.n, get) end
  v = M.to_number(p, v)
  return p, v, p.format and p.format(v, get) or tostring(v)
end

-- The other parameters of a part of TG tg's voice (prefix: "op2."): get(name), for the
-- formats and ranges that need them
function M.part_getter(tg, prefix)
  local paths = {}
  return function(name)
    local path = paths[name]
    if not path then
      path = prefix .. name
      paths[name] = path
    end
    return synth.voice_number(tg, path)
  end
end

---------------------------------------------------------------------------
-- Names the menus show

-- The response shapes (response.Shapes; another shows its own name)
M.ShapeNames = { linear = "Linear", soft = "Soft", hard = "Hard", ["s-curve"] = "S-curve" }

-- Voice names that mean an empty slot (the program steps pass over them): the
-- core's (its menus)
M.EmptyVoices = {}

---------------------------------------------------------------------------
-- The menus

-- Tone's TG menus are in groups of this many (TG1-8, TG9-16, ...)
M.TGGroup = 8

-- Tone: the TGs' menus; more than TGGroup, in groups (first: a group's
-- first TG. One whose TGs are not in use is passed over)
local function tone()
  local tgs, groups = native.md_tg_count(), {}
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

-- The effects, in the order of the default route (where the sound goes through them first), then
-- the rest: each one's parameters, then those whose settings are in its section (the reverb's:
-- Dattorro's)
local function in_route_order()
  local order, seen = {}, {}
  for _, step in ipairs(fx.DefaultRoute) do
    local e = fx.by_name[step.effect]
    if e and not seen[e] then order[#order + 1], seen[e] = e, true end
  end
  for _, e in ipairs(fx.effects) do
    if not seen[e] then order[#order + 1] = e end
  end
  return order
end

local function effects(section)
  local list = {}
  for _, effect in ipairs(in_route_order()) do
    if effect.section:match("^(.*)%.[%w_]+$") == section then
      -- ("compressor.ratio" is a TG's: targets.lua)
      local menu = { prefix = (effect.name == "compressor" and "master." or "") .. effect.name .. "." }
      local when = fx.When[effect.name] or {}
      for _, param in ipairs(effect.params) do
        local i = param.name == "enabled" and 1 or #menu + 1            -- (its switch first)
        table.insert(menu, i, { title(param.name), param.name, was = fx.label(param.name), when = when[param.name] and { effect.name, when[param.name] } })
        if menu[i].when then menu.fill = "fx_fill" end
      end
      for _, other in ipairs(effects(effect.section)) do       -- (Dattorro's: only while it is the reverb's type)
        other.when, menu.fill = { effect.name, { type = other.effect } }, "fx_fill"
        menu[#menu + 1] = other
      end
      list[#list + 1] = { fx.label(effect.name), menu = menu, effect = effect.name }
    end
  end
  return list
end

-- Each menu is a list of items (or a function that makes one, as the menus
-- are built):
--   { "Cutoff", "cutoff" }      edits a target (targets.lua: a TG setting, a
--                               voice or an effect's parameter, a setting):
--                               the menu's prefix, then this. {tg} in it is
--                               the TG whose menu it is in; {op}, {ctl}, {n}
--                               (any other name) its list's param
--   "level"                     the same, with the target's own name
--   { "Store", "@store", param }   what menu.lua has by that name (menu.handlers:
--                               "What an item is"), which has the param
--   { "Filter", menu = "filter", param = }   opens a menu: by its name here,
--                               or a list
-- and it may have
--   path = "display.show_cc_edits"   a target whatever the prefix
--   multi = true                only on a Pi that plays several TGs
--   uses = "detune"             only if the TG's synth core obeys that control (its
--                               description's uses)
--   several = true              only if there is more than one synth core (cores.lua)
--   when = fn(tg, n) -> bool    only while that is so (n: which part, an operator's number), in a menu
--                               with fill = "fx_fill"
--   inside = true               a menu whose items were in this one up to lua-1.6: "goto:/MIDI/Learn CC"
--                               still finds them
--   same = true                 a menu of the same part as the list that it is in (a page of it): the param is that one's
--   locked = true               only if the SD card is read-only (boot.mode) or goes to RAM (boot.sdram)
--   screen = true               only if there is an HDMI screen
--   writes = true               it writes to the SD card: refused, and marked, in its list while that is
--                               read-only; where the card is in RAM and stays so, it says till when it lasts
--   kept = true                 what is changed there is kept on the card by itself: the same is said
--                               where it cannot be
--   alone = true                its name alone on line 1
--   was = "Save as default"     its name before: menu.go, and a goto of the settings, still knows it
--   detail = fn() -> text       shown on line 1 while it is highlighted
--   handler = "note_key"        for a target that does more than step
--   when = { effect, { choice = value } }   an effect's parameter, shown only while the
--                               effect's choice has that value (fx.When; its menu's fill is fx_fill)
-- A menu may have
--   fill = "library_fill"       a function of menu.handlers' that makes its items, fn(menu, param, tg),
--                               each time it is opened
--   siblings = { NAME, ... }    the lists that the parts of this one go on in: press and turn goes through them all
--   wrap = false                it stops at its ends: else Down from the first item goes to the
--                               last, and back
--   part = "OP%d"               it is one of several alike, its param their number:
--                               line 1 has this, and press and turn goes from one
--                               to the next
M.Menus = {
  root = { { "MiniDexed", menu = "main" } },            -- (where the menus start)
  main = { wrap = true,
    { "Performance", menu = "performance" },            -- (whole sounds: what most look for first)
    { "Tone", menu = "tone" }, { "Effects", menu = "effects", multi = true },
    { "Master Volume", "master_volume", alone = true, kept = true },
    { "All TGs", menu = "all_tgs", multi = true }, { "MIDI", menu = "midi" },
    { "Venue EQ", menu = "venue_eq", kept = true }, { "Screen", menu = "screen", screen = true, kept = true },
    { "Undo", "@undo", detail = function()
      local name = require("menu").undo_name()
      return name ~= "" and name or "Nothing to undo"
    end }, { "Panic", "@panic" },
    { "Problems", "@problems" }, { "Lock", "@lock" },
    { "SD Card", "@card", locked = true },
  },
  tone = tone,
  effects = effects,
  library = { fill = "library_fill" },  -- (in a TG's menu if its synth core has one: synthcore.lua)

  tg = { prefix = "tg{tg}.",
    { "Voice", "@program" }, { "Bank", "@voice_bank" }, { "Synth", "synth", several = true },
    { "Edit Voice", menu = "edit_voice" }, { "Volume", "volume" },
    { "Mute/Solo", "@mute_solo", multi = true }, { "Pan", "pan", multi = true }, { "Reverb Send", "reverb_send", was = "Reverb-Send", multi = true },
    { "Delay Send", "delay_send", was = "Delay-Send", multi = true }, { "Detune", "detune", uses = "detune" },
    { "Overdrive", "overdrive", uses = "overdrive" }, { "Scale", "@tuning", uses = "tuning" },
    { "Pitch Bend", menu = "pitch_bend", uses = "pitch_bend" },
    { "Portamento", menu = "portamento", uses = "portamento" },
    { "Poly/Mono", "mono", uses = "mono" }, { "Drone", "drone" }, { "Polyphony", "polyphony" },
    { "Modulation", menu = "modulation", uses = "controllers" }, { "Channel", "channel" }, { "Device", "@device" },
    { "Note Limits", menu = "note_limits" },
    { "Unison", menu = "unison", multi = true }, { "Output Delay", "delay_ms", was = "Delay" },
    { "Response", menu = "response" },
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
  note_limits = { prefix = "tg{tg}.", fill = "fx_fill",         -- (Low, High and Split: Select learns a key)
    { "Low", "note_low", handler = "note_key", param = "low" },
    { "High", "note_high", handler = "note_key", param = "high" }, { "Shift", "note_shift" },
    { "Every Nth", "note_filter.every", was = "Filter" },
    { "Which Nth", "note_filter.offset", was = "Filter Pos", when = function(tg) return synth.get(tg, "note_filter.every") > 1 end },
    { "Split", "@split" }, { "Fade", "note_fade.width" }, { "Fade Curve", "note_fade.curve" },
    { "Priority", "mono_priority", uses = "mono", when = function(tg) return synth.get(tg, "mono") end },
    { "Vel Low", "velocity_low" }, { "Vel High", "velocity_high" },
    { "Vel Fade", "velocity_fade.width" }, { "Vel Curve", "velocity_fade.curve" },
  },
  unison = {
    { "Voices", "@unison", "voices" }, { "Detune", "@unison", "detune", uses = "detune" }, { "Spread", "@unison", "spread" },
  },
  response = {
    { "Velocity", "@response", "velocity" },
    { "Mod. Wheel", "@response", "mod_wheel", uses = "controllers" },
    { "Foot Control", "@response", "foot_control", uses = "controllers" },
    { "Breath Control", "@response", "breath_control", uses = "controllers" },
    { "Aftertouch", "@response", "aftertouch", uses = "controllers" },
  },

  venue_eq = { prefix = "venue_eq." },  -- (the output's, for the room: venue.lua)
  screen = { fill = "screen_fill",      -- (the HDMI screen's: menu/screen.lua)
    { "Dashboard", "@screen", "dashboard" }, { "Theme", "@screen", "theme" }, { "Blank After", "@screen", "blank" },
    { "Side Margin", "@screen", "side" }, { "Top Margin", "@screen", "top" },
  },
  macros = { fill = "macros_fill" },    -- (named as the performance has them)
  scripts = { fill = "scripts_fill" },  -- (the card's, for this performance)

  performance = { fill = "fx_fill",
    { "Load", "@performance", "load" }, { "Macros", menu = "macros" }, { "Save", menu = "save", writes = true },
    { "Delete", "@performance", "delete", writes = true },
    { "Bank", "@perf_bank" }, { "PC Channel", "performance.select_channel", was = "PCCH", kept = true },
    { "Echoes Go On", "performance.tails", kept = true },
    { "Scripts", menu = "scripts" }, { "Randomize", "@randomize", "every_tg" }, { "Take TGs", menu = "take", multi = true },
    { "USB Drive", menu = "stick", when = function() return #require("stick").drives() > 0 end },
  },
  stick = { fill = "stick_fill" },      -- (a drive with sounds on it: menu/stick.lua)
  take = {                      -- (some of another performance's TGs: menu/take.lua)
    { "From", "@take", "from" }, { "TG", "@take", "tg" }, { "To", "@take", "to" }, { "Take", "@take", "take" },
  },
  save = {
    { "Overwrite", "@save", "overwrite", detail = function() return perfs.file_name() end },
    { "New", "@text", "performance_name" },
    -- (what the box starts with now: a sound that was saved is not it by that)
    { "Use at start", "@save", "default", was = "Save as default", detail = function() return "Now: " .. perfs.startup_name() end },
    { "Export JSON", "@save", "export" },
  },
  -- (set on every TG at once; named as in the TG's menu)
  all_tgs = { prefix = "all.", fill = "all_fill",
    { "Voice", "@all_voice", "voice" }, { "Bank", "@all_voice", "bank" },
    { "Synth", "synth", several = true }, "volume", "pan",
    { false, "reverb_send", was = "Reverb-Send" }, { false, "delay_send", was = "Delay-Send" }, { false, "detune", uses = "detune" },
    { false, "pitch_bend.range", uses = "pitch_bend" },
    { "Porta Time", "portamento.time", uses = "portamento" },
    { false, "mono", uses = "mono" }, "polyphony", "channel", { "Every TG Heard", "@all_heard" },
  },
  midi = {                      -- (a second thru route's: "2.from", "2.to")
    { "Thru In", "@thru", "1.from" }, { "Thru Out", "@thru", "1.to" },
    { "Learn", menu = "learn", inside = true },
  },
  learn = { fill = "fx_fill",
    { "Learn CC", "@learn", "learn", kept = true }, { "Learn Mode", "@learn", "mode", kept = true },
    { "Learnt CCs", "@learn", "list", kept = true }, { "Forget CCs", "@learn", "forget", kept = true },
    { "Save as File", "@learn", "file", when = function()       -- (of what a USB device taught)
      for _, e in ipairs(require("learn").list()) do if e.usb then return true end end
      return false
    end },
    { "Knob Pickup", "midi.learn_pickup", kept = true },
  },
}

for _, param in ipairs(fx.by_name.eq.params) do      -- (as Effects > EQ has them: its switch first)
  table.insert(M.Menus.venue_eq, param.name == "enabled" and 1 or #M.Menus.venue_eq + 1, { title(param.name), param.name, was = fx.label(param.name) })
end
for n = 1, modmatrix.Macros do M.Menus.macros[n] = { "Macro " .. n, "macro" .. n } end

-- Puts items in a list (M.Menus.tg, say) after the one that is after: what it
-- edits, "detune", its screen, "@program" (with its param: "@save overwrite"), or the menu it opens, "response"; not its
-- name, which may change (nil: at the list's end)
local function place(menu, what)
  for i, x in ipairs(menu) do
    local is = type(x) ~= "table" and x or x.menu or x[2]
    if what and (is == what or type(x) == "table" and x[3] and is .. " " .. tostring(x[3]) == what) then return i end
  end
end
function M.insert(menu, after, ...)
  local at = place(menu, after)
  if after and not at then fault.warn("menu.layout", ("no item %s to put others after"):format(after)) end
  at = at or #menu
  for i = 1, select("#", ...) do table.insert(menu, at + i, (select(i, ...))) end
end

-- Takes the item that edits what ("volume") out of a list: true if it was there
function M.remove(menu, what)
  local at = place(menu, what)
  if at then table.remove(menu, at) return true end
  fault.warn("menu.layout", ("no item %s to take out"):format(tostring(what)))
  return false
end

-- Each synth core's: its voice editor, its TG settings, how they look
M.core = cores.first
do
  local layouts, base = { [cores.first] = M }, nil
  if cores.several then base = { Menus = util.copy(M.Menus), Looks = util.copy(M.Looks) } end
  function M.of(core)
    if layouts[core] then return layouts[core] end
    local L = setmetatable({ core = core, Menus = util.copy(base.Menus), Looks = util.copy(base.Looks),
                             EmptyVoices = {}, ranges = {} }, { __index = M })
    layouts[core] = L
    core.menus(L)
    return L
  end
  cores.first.menus(M)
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

-- The name of an item that has none: a voice parameter's label, an effect
-- parameter's, or the TG menu's name for it (tg: the TG menu)
local function own_name(L, path, tg)
  local name = path:gsub("^tg{tg}%.", ""):gsub("^voice%.", ""):gsub("{%w+}", "1")     -- (a part's: the first's)
  local _, field = L.core.functions.voice_field(name)
  return field and field[3] or tg and M.labels(tg)[path:match("^all%.(.+)$")] or path
end

-- (L: a layout, M.of's; nil: this one)
function M.build(H, L)
  L = L or M
  local menus = {}
  local multi, locked = native.md_tg_max() > 1, card.mode() ~= "normal" or config.get("boot.sdram")
  local info = ffi.new("md_screen_info")
  native.md_screen_stats(info, 0)
  local has_screen = info.columns > 0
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
    it.name = it.name or own_name(L, it.path, menus.tg)
    return it
  end
  local function fill(menu, list)
    if type(list) == "function" then list = list() end
    menu.wrap, menu.part, menu.short = list.wrap, list.part, list.short
    menu.siblings = list.siblings and function()          -- (the menus of those names)
      local all = {}
      for k, name in ipairs(list.siblings) do all[k] = menus[name] end
      return all
    end
    menu.fill = type(list.fill) == "function" and list.fill or H[list.fill]      -- (a core's own is a function)
    for _, x in ipairs(list) do
      local o = type(x) == "table" and x or {}
      if (multi or not o.multi) and (locked or not o.locked) and (has_screen or not o.screen) and (cores.several or not o.several) and (not o.uses or L.core.uses(o.uses)) then
        menu[#menu + 1] = item(x, list.prefix or "")
      end
    end
    return menu
  end
  function menu_of(m)           -- by its name (made once), or a list
    if type(m) == "table" then return fill({}, m) end
    if not menus[m] and L.Menus[m] then
      menus[m] = {}
      fill(menus[m], L.Menus[m])
    end
    return menus[m]
  end
  menu_of "tg"                  -- (first: the names of all_tgs')
  for name in pairs(L.Menus) do menu_of(name) end
  menus.tg.of_tg = true                 -- (a TG's: whichever of them it is)
  return menus
end

return M
