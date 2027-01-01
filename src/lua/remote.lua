-- remote.lua: the synth asked over MIDI what it has, by a patch editor, a DAW's script or any
-- other program: its parameters, their values, a value set, and each change told as it is
-- made. It is the same for every synth core. (The messages' form is upload.lua's.)
--
-- The description (GET, what 1) is JSON, one object:
--   { "format": "minidexed", "kind": "description", "version": 1,
--     "core": { "name": "sid", "label": "Quad SID", ... }, "build": "lua-1.6", "tgs": 16,
--     "groups": [ { "of": "voice", "name": "osc", "label": "Osc {n}", "count": 3,
--                   "prefix": "tg{tg}.voice.osc{n}.", "rows": [ ... ] }, ... ],
--     "lists": { "fonts": [ "", "grand.sf2" ] } }
-- A group is of the "voice", the "tg", the "effects", the "host" (the whole synth), the "mod"
-- (the performance's modulation matrix), or "moved": what only a route can move (tg1.op1.gain, a script's
-- number), not asked for. A row:
--   { "path": "width", "label": "Width", "kind": "number" (whole), "real", "bool", "choice"
--     or "string", "default", "min", "max", "step", "unit", "log", "choices", "list" (what a
--     string may be: one of lists), "size", "init" (what a new voice has), "doc", "names" (the choices'
--     as people read them), "made" (true: only what a string of its group names is made of it),
--     "target" (true: its choices are what a route may move, by path),
--     "fixed" (true: no route can move it) }
-- each but path and kind only if there is something to say; default is a list, one for each
-- of the group, if they differ. The user's synth.params are in it. A parameter's name is the
-- group's prefix, with the TG for {tg} and which of the group for {n}, then the row's path:
-- "tg1.voice.osc2.width". A row of the matrix is of a kind of its own: "lfo", "eg" or "route"
-- (mod.route1: as modmatrix.lua has one, a table; false for none, and to take it out), and
--   "mod": { "sources": [ "mod_wheel", ... ], "shapes": [ "sine", ... ] }
-- has what else they may name. With more than one synth core, "synths" has each as "core" has the
-- first, and a group with a "synth" is of the TGs that play that one: what they have now is
-- the choice "tg1.synth". The others' names are
-- targets.lua's, so a script's and OSC's too.
--
-- The voices of a bank (GET, what 2, and the bank's number): { "bank": 3, "name": "Leads",
-- "voices": [ "Saw", ... ], "banks": [ [1, "Factory"], ... ] } (banks: every one there is). A synth's
-- place in synths, from 1, as one byte more: that one's
--
-- A request (ASK) is one of these, and its answer:
--   { "get": [ "tg1.volume", ... ] }           up to M.MostPaths
--   { "set": [ "tg1.volume", 90, ... ] }       names and values, set in that order, as in
--                             the menus: each kept to its range, and a step to undo there
--     { "values": { "tg1.volume": 90 }, "texts": { "tg1.op1.fine": "1.05" },
--       "ranges": { "tg1.op1.p1": { "min": 1, "max": 8, "label": "Harmonic" } },
--       "errors": { "tg1.volumes": "why" } }
--     A value is as a performance file has it (true, "lowpass"), and as it was set, not where
--     the matrix has moved it. texts: as the menus show it, where that is not the value;
--     ranges: where another value gives it a range or a name of its own
--   { "watch": [ "tg1.", "reverb.size" ], "text": true, "seconds": 10 }
--     { "watching": 330 }     then an answer in the form of get's, with this request's
--                             number, with the values now, a part at a time, and then with
--                             each that changes, whatever changed it: the last value only, at
--                             M.Rate. A name that ends with a dot is all that begin with it.
--                             text: the texts and ranges too. The same request again within
--                             seconds (10, up to 60) makes it go on; [] ends it, as a reset
--                             does. One a link (a device and its cable); what the link itself
--                             sets is not told back to it.
--   "page": 5127              in any request, a number of its own: several ask on one link (two
--                             pages open on a port), and each has its own watch, up to M.MostPages.
--                             It is in each answer to it
--   { "error": "why" }        for what is not a request
--
--   remote.description([step])   the description, as a table. step(): called often, to yield
--   remote.groups()           its groups alone, without what is fixed marked (that
--                             takes most of the time): for the names (complete.lua)
--   remote.bank(n [, i])      the voices of bank n (of the i-th synth), as a table; nil: no such bank
--   remote.ask(device, cable, number, text)   a request (upload.lua): nil, or a status
--                             of upload.Status by its name if it is not taken ("ok": it is, and
--                             answered later: a watch of thousands of values)
--   remote.look_again()       what is watched is looked up again (a TG plays another synth)
--   remote.reset()            every watch ended

local ffi = require "ffi"
local config = require "config"
local cores = require "cores"
local describe = require "describe"
local fault = require "fault"
local fx = require "fx"
local hooks = require "hooks"
local json = require "json"
local layout = require "menu.layout"
local menu = require "menu"
local midi = require "midi"
local modmatrix = require "modmatrix"
local perf = require "perffile"
local performance = require "performance"
local response = require "response"
local sched = require "sched"
local scriptdata = require "scriptdata"
local upload = require "upload"
local spec_of = require "corespec"
local synth = require "synth"
local targets = require "targets"
local util = require "util"

local M = {}

M.MostPaths = 16                -- names in a get or a set
M.MostWatched = 12000           -- values in a watch (16 TGs of the synth with the most, the drums, have some 8500)
M.Rate = 12000                  -- bytes a second of what is watched, to a link
M.Rates = { ttyS1 = 2400 }      -- and to a slow one (a 5-pin cable: 3125 in all)
M.MessageBytes = 400            -- about the most of it in a message
M.MostPages = 4                 -- watches on a link: one more, and the one asked for longest ago ends
M.StepMs = 10                   -- how often the values watched are looked at,
M.PerStep = 32                  -- and how many of them (a Pi 4: 3 us each)

---------------------------------------------------------------------------
-- What there is

-- What only a route moves: the wheel, and the core's (a level moved from the voice's)
local function wheel_group(add)
  add({ of = "moved", name = "", label = "TG", prefix = "tg{tg}." }).rows[1] = {
    path = "pitch_bend", kind = "real", min = -1, max = 1, label = "Pitch Bend" }
end
local function moved_groups(add, core)
  local rows
  for _, x in ipairs(core.Live) do
    if not x.group and not rows then rows = add({ of = "moved", name = "", label = "TG", prefix = "tg{tg}." }).rows end
    local into = x.group and add({ of = "moved", name = x.group, label = fx.label(x.group) .. (x.count and " {n}" or ""),
      count = x.count, prefix = "tg{tg}." .. x.group .. (x.count and "{n}." or ".") }).rows or rows
    for _, row in ipairs(x.group and x or { x }) do
      into[#into + 1] = { path = row[1], kind = row[2], min = row.min, max = row.max,
                          label = row.label or fx.label(row[1]), doc = row.doc }
    end
  end
end

-- The performance's matrix: what of it is not a target
local Matrix = { lfo = { "LFO {n}", modmatrix.LFOs }, eg = { "Envelope {n}", modmatrix.EGs },
                 route = { "Route {n}", modmatrix.Routes } }
local LevelTimes = { "level_attack", "level_release" }
local function matrix_groups(add)
  add { of = "mod", name = "macro", label = "Macro {n}", count = modmatrix.Macros, prefix = "macro{n}",
    rows = { { path = "", kind = "number", default = 0, min = 0, max = 127, label = "Value" },
             { path = ".name", kind = "string", default = "", size = modmatrix.MacroNameSize, label = "Name" } } }
  for _, kind in ipairs { "lfo", "eg", "route" } do
    add { of = "mod", name = kind, label = Matrix[kind][1], count = Matrix[kind][2], prefix = "mod." .. kind .. "{n}",
      rows = { { path = "", kind = kind, default = false, label = fx.label(kind) } } }
  end
  local rows = add({ of = "mod", name = "level", label = "TG Levels", prefix = "mod." }).rows
  for i, k in ipairs(LevelTimes) do
    rows[i] = { path = k, kind = "number", default = modmatrix.level_time(k), min = 0, max = 5000, unit = "ms",
                label = fx.label(k) }
  end
end

-- What else only a route moves: the matrix's own, and the numbers of the scripts' settings. (A depth has no range
-- here: it is its route's target's)
local function other_moved(add)
  local hz = modmatrix.LFORates
  add { of = "moved", name = "lfo", label = "LFO {n}", count = modmatrix.LFOs, prefix = "mod.lfo{n}.",
    rows = { { path = "rate", kind = "real", min = hz[1], max = hz[2], unit = "Hz", log = true, label = "Rate" } } }
  add { of = "moved", name = "route", label = "Route {n}", count = modmatrix.Routes, prefix = "mod.route{n}.",
    rows = { { path = "depth", kind = "real", label = "Depth" } } }
  for _, s in ipairs(scriptdata.numbers()) do
    local rows = {}
    for i, row in ipairs(s.rows) do
      rows[i] = { path = row[1], kind = row[2], min = row.min, max = row.max, label = row.label or fx.label(row[1]) }
    end
    add { of = "moved", name = "script", label = s.name, prefix = ("script.%s."):format(s.name), rows = rows }
  end
end

-- Each row no route can move, marked so
local function mark_fixed(g, step)
  if g.of == "moved" or g.of == "mod" then return end
  for _, row in ipairs(g.rows) do
    if step then step() end
    local t = targets.find((g.prefix .. row.path):gsub("^tg{tg}%.", ""):gsub("{n}", "1"))
    t = t and t.variants and t.variants[g.synth and cores.by[g.synth] or cores.first] or t
    if row.kind ~= "string" and not (t and modmatrix.movable(t)) then row.fixed = true end
  end
end

-- own: what is the core's alone; or not: what every TG has
local function tg_groups(add, core, own)
  -- (a label is the TG menu's own for it; an item of a menu within has one that needs its menu's
  -- name, "Low", and a switch's may name both its ends, "Poly/Mono": then its name in words)
  local labels, groups = {}, {}
  for _, item in ipairs(menu.menus.tg) do
    if item.path then labels[item.path] = item.name end
  end
  local function into(name)
    if not groups[name] then
      groups[name] = add { of = "tg", name = name, prefix = "tg{tg}." .. (name == "" and "" or name .. "."),
                           label = name == "" and "TG" or name == core.Name and core.Label or fx.label(name) }
    end
    return groups[name].rows
  end
  local schema, rows = perf.schemas[core], into ""
  if own ~= false then
    rows[1] = { path = "voice_name", kind = "string", default = "", size = core.NameSize, label = "Voice Name" }
  end
  for _, row in ipairs(schema) do
    local name, kind = row[1], row[2]
    if own ~= nil and own ~= (schema.mine[name] == true) or name == "synth" and not cores.several then goto continue end
    local group, last = name:match("^(.-)%.([^.]+)$")
    group, last = group or "", last or name
    local obeyed, label = describe.obeyed(core.spec, name)
    label = label or kind ~= "bool" and labels["tg{tg}." .. name] or nil
    if obeyed and not core.VoiceKeys[name] then
      local choices = row.choices
      if kind == "response" then kind, choices = "choice", response.Shapes
      elseif kind == "voice" then kind = "number"
      elseif kind == "channel" then
        kind, choices = "choice", {}
        for i = 1, 16 do choices[i] = i end
        for _, ch in ipairs(row.channels or { "omni", "off" }) do choices[#choices + 1] = ch end
      end
      rows = into(group)
      rows[#rows + 1] = { path = last, label = label or fx.label(last), kind = kind, default = row[3],
        min = row.min, max = row.max, choices = choices, doc = row.doc }
    end
    ::continue::
  end
end

local function effect_groups(add)
  for _, e in ipairs(fx.effects) do
    -- ("compressor.ratio" is a TG's: targets.lua)
    local g = add { of = "effects", name = e.name, label = fx.label(e.name),
                    prefix = (e.name == "compressor" and "master." or "") .. e.name .. "." }
    for i, p in ipairs(e.params) do
      g.rows[i] = { path = p.name, label = fx.label(p.name), default = p[3],
        kind = p[2], choices = not p.switch and p.choices or nil }
      if not p.choices then
        local r = g.rows[i]
        r.min, r.max, r.unit, r.log = p.min, p.max, p.unit ~= "" and p.unit or nil, p.log or nil
        if not p.log then r.step = p.step end           -- (a log one's is a ratio)
      end
    end
  end
end

function M.groups()
  local list = {}
  local function add(g)
    g.rows = g.rows or {}
    list[#list + 1] = g
    return g
  end
  -- (one synth: what is its own is among the rest. More: apart, each group with whose it is)
  local function each(fn, ...)
    for _, core in ipairs(cores.list) do
      fn(function(g)
        g.synth = cores.several and core.Name or nil
        return add(g)
      end, core, ...)
    end
  end
  each(function(add_to, core) describe.voice(add_to, core.spec) end)
  if cores.several then
    tg_groups(add, cores.first, false)
    each(tg_groups, true)
  else tg_groups(add, cores.first) end
  effect_groups(add)
  local row = config.row("sound.master_volume")
  add({ of = "host", name = "", label = "Master", prefix = "" }).rows[1] = { path = "master_volume",
    label = "Volume", kind = "number", default = row[3], min = row.min, max = row.max }
  matrix_groups(add)
  wheel_group(add)
  each(moved_groups)
  other_moved(add)
  return list
end

function M.description(step)
  local lists, synths, groups = {}, {}, M.groups()
  for _, g in ipairs(groups) do mark_fixed(g, step) end
  for i, core in ipairs(cores.list) do
    for _, p in ipairs((spec_of.params(core.spec.voice))) do
      local list = p.row.list
      if list and not lists[list] then lists[list] = core.names(list) end
    end
    synths[i] = { name = core.Name, label = core.Label, draft = core.spec.draft, per_bank = core.PerBank }
  end
  local built, build = pcall(require, "buildinfo")      -- (made at build time)
  return { format = "minidexed", kind = "description", version = 1,
    core = synths[1], synths = cores.several and synths or nil,
    build = built and build.describe or nil, tgs = synth.tg_count(),
    mod = { sources = modmatrix.source_names(), shapes = modmatrix.Shapes }, groups = groups, lists = json.object(lists) }
end

local function trimmed(name) return (name:gsub("%s+$", "")) end

function M.bank(n, number)
  local core = cores.list[number or 1]
  local of = core and core.functions
  if not of or not of.bank_valid(n) then return nil end
  local out = { bank = n, name = of.bank_name(n), voices = {}, banks = {} }
  for i = 1, core.PerBank do out.voices[i] = trimmed(of.bank_voice_name(n, i)) end
  for i, b in ipairs(of.bank_numbers()) do out.banks[i] = { b, of.bank_name(b) } end
  return out
end

---------------------------------------------------------------------------
-- A value by its name

-- [the name without its TG] = { name, t = its target, set = what sets it (menu.put, if nil),
-- group = the name up to its last dot }, or { why }
local places = {}

-- (the voice's name is no target: nothing moves it)
places.voice_name = { name = "voice_name", group = "", t = { name = "voice_name", per_tg = true,
  get = function(tg) return trimmed(synth.voice_name(tg)) end,
  from_file = function(v) return type(v) == "string" and v or nil end },
  set = function(tg, v)
    local ok, why = synth.set_voice_name(tg, v)
    synth.display_changed()
    return ok, why
  end }

-- The matrix's: a part of it as a table or false, its times, a macro's name (its value is a target)
local function matrix_place(name)
  local kind, n = name:match("^mod%.(%l+)(%d+)$")
  n = tonumber(n)
  if kind and Matrix[kind] and n >= 1 and n <= Matrix[kind][2] then
    return { get = function() return modmatrix.part(kind, n) end,
             from_file = function(v) if type(v) == "table" or v == false then return v end end },
           function(_, v) return modmatrix.set_part(kind, n, v) end
  end
  local k = name:match("^mod%.(level_%l+)$")
  if k == LevelTimes[1] or k == LevelTimes[2] then
    return { get = function() return modmatrix.level_time(k) end,
             from_file = function(v) return type(v) == "number" and v or nil end },
           function(_, v) return modmatrix.set_level_time(k, v) end
  end
  n = tonumber(name:match("^macro(%d+)%.name$"))
  if n and modmatrix.macro(n) then
    return { get = function() return (select(2, modmatrix.macro(n))) end,
             from_file = function(v) return type(v) == "string" and v or nil end },
           function(_, v)
             synth.display_changed()
             return modmatrix.set_macro_name(n, v)
           end
  end
end

local Asked = { setting = true, voice = true, effect = true, macro = true, tempo = true }
local function place(name)
  local at = places[name]
  if at then return at end
  local own, set = matrix_place(name)
  if own then
    own.name = name
    at = { name = name, t = own, set = set, group = name }
    places[name] = at
    return at
  end
  local t, why = targets.find(name)
  if not t then return { why = why } end                -- (not kept: a script's wave may come)
  if not (Asked[t.kind] or name == "master_volume") or perf.VoicePaths[name] and name ~= "bank" and name ~= "voice" then
    return { why = name .. ": not one that is asked for over MIDI" }
  end
  at = { name = name, t = t, group = name:match("^(.-)[^.]*$") }
  places[name] = at
  return at
end

-- "tg2.cutoff": its place and its TG (nil: not a TG's); or nil and why
local function find(path)
  if type(path) ~= "string" then return nil, "not a name" end
  local tg, name = path:match("^tg(%d+)%.(.+)$")
  local at = place(name or path)
  if not at.t then return nil, at.why end
  if at.t.per_tg and not tg then return nil, ("which TG: tg1.%s"):format(path) end
  if tg and not at.t.per_tg then return nil, ("no TG has it: %s"):format(name) end
  tg = tonumber(tg)
  if tg and (tg < 1 or tg > synth.tg_count()) then return nil, ("TG%d is not playing"):format(tg) end
  local there, why = targets.at(at.t, tg)
  if not there then return nil, why end
  return at, tg
end

-- Its value as a file has it, and as its target's get gives it
local function value(at, tg)
  local t = targets.at(at.t, tg)
  if not t then return nil end          -- (the TG plays another synth by now)
  local n = t.get(tg)
  return targets.value(t, tg, n), n
end

-- How value v (n: as get gives it) shows: its text, if that is not v's own, and its range, if
-- it is not the description's
local getters = {}                      -- [tg][a part's prefix] = layout.part_getter's
local function look(at, tg, v, n)
  local t = targets.at(at.t, tg)
  local p = t and t.kind and layout.range_of(t)
  if not p then return nil end
  local get
  if t.part then
    getters[tg] = getters[tg] or {}
    get = getters[tg][t.part.prefix] or layout.part_getter(tg, t.part.prefix)
    getters[tg][t.part.prefix] = get
  end
  local text, _
  p, _, text = layout.shown(p, t, tg, n, get)
  -- (a bar, drawn for the LCD in a character of its own, is no text)
  if text == tostring(v) or text:find("\255", 1, true) then text = nil end
  local range
  if t.min and (p.label or p.min ~= t.min or p.max ~= t.max) and type(v) == "number" then
    range = { min = p.min, max = p.max, label = p.label }
  end
  return text, range
end

---------------------------------------------------------------------------
-- Answers

local MostText = 4000                   -- (a message is 4104 bytes: CMIDIParser::MaxSysEx)
local buf = ffi.new("uint8_t[?]", MostText + 9)

-- Sends t as the answer to request number on a link: how many bytes; or nil and why
local function say(link, number, t)
  t.page = link.page
  local text = json.ascii(json.encode(t))
  if #text > MostText then return nil, "too_big" end
  upload.put_header(buf)
  buf[4], buf[5] = upload.Commands.send, upload.Commands.ask
  buf[6], buf[7] = number % 128, math.floor(number / 128) % 128
  ffi.copy(buf + 8, text, #text)
  buf[8 + #text] = 0xF7
  local ok, why = midi.send(link.device, buf, #text + 9, link.cable)
  if not ok then return nil, why end
  return #text + 9
end

-- An answer being made: a value put in it, how it shows if asked, or why there is none
local function put(answer, part, path, v)
  if not answer[part] then answer[part] = json.object {} end
  answer[part][path] = v
end

---------------------------------------------------------------------------
-- What is watched: values looked at in turn, and told if they are not as last told

local watches = {}                      -- [link's key] = a watch
local prepare, looked_up                -- (below)
local task                              -- sched's, while there is one

-- What a value last told looked like (its text, its range), as one text
local function signature(text, range)
  return (text or "") .. "\0" .. (range and ("%s\0%s\0%s"):format(range.min, range.max, range.label or "") or "")
end

-- What is not as last told, from the values next in turn: told
local function tell(w)
  local answer, size = {}, 0
  local count = #w.paths
  for _ = 1, math.min(M.PerStep, count) do
    local i = w.at + 1
    if i > count then i, w.round = 1, w.round + 1 end
    w.at = i
    local at, tg, path = w.places[i], w.tgs[i] or nil, w.paths[i]
    local v, n = value(at, tg)
    local changed = v ~= nil and not util.same(v, w.last[i])
    if changed then
      w.last[i] = v
      put(answer, "values", path, v)
      size = size + #path + (type(v) == "table" and #json.encode(v) or #tostring(v)) + 8
      -- (how others of its group show may hang on it: looked at for a round more)
      w.dirty[w.groups[i]] = w.round + 1
    end
    if w.text and v ~= nil and (changed or (w.dirty[w.groups[i]] or -1) >= w.round) then
      local text, range = look(at, tg, v, n)
      local now = signature(text, range)
      if changed or now ~= w.looks[i] then
        w.looks[i] = now
        put(answer, "texts", path, text or tostring(v))
        size = size + #path + #(text or tostring(v)) + 8
        if range then
          put(answer, "ranges", path, range)
          size = size + #path + 50
        end
      end
    end
    if size >= M.MessageBytes then break end
  end
  if size == 0 then return 0 end
  return say(w.link, w.number, answer)
end

local function step()
  if next(watches) == nil then
    task = nil
    return false                        -- (sched: no more)
  end
  if performance.busy() then return end -- (told as it is, once it is loaded)
  local sharing = {}                    -- (a link's watches have its rate together)
  for key, w in pairs(watches) do
    if w.stale and not w.preparing then
      prepare(w, function(found, why) looked_up(w, found, why) end)
    end
    sharing[w.link.port] = (sharing[w.link.port] or 0) + 1
  end
  local now = sched.now()
  for key, w in pairs(watches) do
    if w.preparing then                 -- (told once its values are known)
    elseif now >= w.ends then watches[key] = nil
    elseif now >= w.next then
      local bytes = tell(w)
      -- (its device is gone, or a script's midi.out hook took it)
      if not bytes then watches[key] = nil
      else w.next = now + bytes * sharing[w.link.port] * 1e6 / (M.Rates[w.link.device] or M.Rate) end
    end
  end
end

-- What is watched of what is asked: its names, all there are; or nil and why (in steps: 32 TGs
-- have thousands)
local function expand(w, asked, step)
  local seen = {}
  local function add(path)
    step()
    if seen[path] then return true end
    local at, tg = find(path)
    if not at then return nil, tg end
    local i = #w.paths + 1
    if i > M.MostWatched then return nil, ("more than %d values: name fewer"):format(M.MostWatched) end
    seen[path] = i
    w.paths[i], w.places[i], w.tgs[i], w.groups[i] = path, at, tg or false, (tg or "") .. at.group
    return true
  end
  local wide = {}
  for _, path in ipairs(asked) do
    if type(path) ~= "string" then return nil, "watch: names" end
    if path == "" or path:sub(-1) == "." then wide[#wide + 1] = path
    else
      local ok, why = add(path)
      if not ok then return nil, why end
    end
  end
  if wide[1] == nil then return seen end
  for _, g in ipairs(M.groups()) do
    for tg = 1, g.prefix:find("{tg}", 1, true) and synth.tg_count() or 1 do
      local theirs = not g.synth or g.synth == synth.synth(tg)
      for n = 1, (g.of == "moved" or not theirs) and 0 or g.count or 1 do
        local prefix = g.prefix:gsub("{tg}", tg):gsub("{n}", n)
        for _, pattern in ipairs(wide) do
          -- (one within the other: all of the group's, or some)
          if prefix:sub(1, #pattern) == pattern or pattern:sub(1, #prefix) == prefix then
            for _, row in ipairs(g.rows) do
              local path = prefix .. row.path
              if path:sub(1, #pattern) == pattern then
                local ok, why = add(path)
                if not ok then return nil, why end
              end
            end
          end
        end
      end
    end
  end
  return seen
end

-- A watch's values, all to be told; nil and why
local function begin(w, step)
  w.paths, w.places, w.tgs, w.groups = {}, {}, {}, {}   -- the values, each at its number
  w.last, w.looks = {}, {}                              -- and as last told
  w.dirty, w.round, w.at = {}, 0, 0
  local why
  w.index, why = expand(w, w.asked, step)
  return w.index, why
end

-- begin, in the passes that it takes: then done(its result). A small one is done at once. w.stale: a TG got another
-- synth since it was begun, so what is watched may be another's: begun again
function prepare(w, done)
  w.index, w.stale = nil, false
  w.preparing = select(2, hooks.as(false, sched.work, function(step) return begin(w, step) end, function(ok, found, why)
    w.preparing = nil
    if w.stale then return prepare(w, done) end
    if not ok then fault.report("watch", found) end
    done(ok and found, ok and why or "failed")
  end))
  w.preparing:go()
end

-- The answer to a watch's request: it goes on from now
local function go_on(w)
  w.ends = sched.now() + w.seconds * 1e6
  if #w.paths == 0 then watches[w.link.key] = nil end
  return { watching = #w.paths }
end

-- A watch's values are known (prepare's result), the first time or again: the requests that came meanwhile are answered
function looked_up(w, found, why)
  if not found then watches[w.link.key] = nil end
  if #w.asking == 0 then return end
  local a = found and go_on(w) or { error = why }
  for _, n in ipairs(w.asking) do say(w.link, n, a) end
  w.asking = {}
end

local function drop(key)
  local w = watches[key]
  if w and w.preparing then w.preparing:cancel() end
  watches[key] = nil
end
-- Room for one more on the link: of too many pages the one that asked longest ago (a page gone, as a rule) ends
local function make_room(link)
  local count, oldest = 0, nil
  for key, w in pairs(watches) do
    if w.link.port == link.port and key ~= link.key then
      count = count + 1
      if not oldest or w.asked_at < watches[oldest].asked_at then oldest = key end
    end
  end
  if count >= M.MostPages then drop(oldest) end
end
-- (a TG plays another synth: what all that begins with "tg2." is, is another)
function M.look_again() for _, w in pairs(watches) do w.stale = true end end
cores.on_change(M.look_again)

local Requests = {}

function Requests.watch(link, number, request, text)
  if type(request.watch) ~= "table" then return { error = "watch: a list of names" } end
  local seconds = util.clamp(tonumber(request.seconds) or 10, 1, 60)
  local w = watches[link.key]
  if w and w.request == text then
    w.number, w.asked_at = number, sched.now()
    if not w.preparing then return go_on(w) end
    w.asking[#w.asking + 1] = number    -- (answered once its values are known)
    return nil, "ok"
  end
  w = { link = link, request = text, asked = request.watch, text = request.text == true, next = 0,
        number = number, seconds = seconds, asked_at = sched.now(), asking = {} }     -- (asking: requests to be answered)
  make_room(link)
  local before = watches[link.key]
  local later, a = false, nil
  prepare(w, function(found, why)
    if later then return looked_up(w, found, why) end
    if found then
      if before and before.preparing then before.preparing:cancel() end
      watches[link.key] = w
      a = go_on(w)
    else
      a = { error = why }
    end
  end)
  if w.preparing then                   -- (its values are known in some passes: then the answer)
    drop(link.key)
    watches[link.key] = w
    w.asking, later = { number }, true
  end
  if watches[link.key] and not task then
    -- (MiniDexed's own, though a script's message asked for it)
    hooks.as(false, function() task = sched.every(M.StepMs, step) end)
  end
  if later then return nil, "ok" end
  return a
end

function M.reset()
  for key in pairs(watches) do drop(key) end
  if task then sched.cancel(task) end
  task = nil
end
hooks.on_release("remote", function() end, M.reset)

---------------------------------------------------------------------------
-- The requests

-- What names has, read into answer, and known to the link's watch as told
local function read(link, answer, names)
  local w = watches[link.key]
  for _, path in ipairs(names) do
    local at, tg = find(path)
    if not at then put(answer, "errors", tostring(path), tg)
    else
      local v, n = value(at, tg)
      local text, range = look(at, tg, v, n)
      put(answer, "values", path, v)
      if text then put(answer, "texts", path, text) end
      if range then put(answer, "ranges", path, range) end
      local i = w and w.index and w.index[path]
      if i then
        if not util.same(w.last[i], v) then w.dirty[w.groups[i]] = w.round + 1 end
        w.last[i], w.looks[i] = v, signature(text, range)
      end
    end
  end
  return answer
end

function Requests.get(link, _, request)
  local names = request.get
  if type(names) ~= "table" or #names == 0 or #names > M.MostPaths then
    return { error = ("get: 1 to %d names"):format(M.MostPaths) }
  end
  return read(link, {}, names)
end

function Requests.set(link, _, request)
  local list = request.set
  if type(list) ~= "table" or #list == 0 or #list % 2 ~= 0 or #list > 2 * M.MostPaths then
    return { error = ("set: 1 to %d names, each and its value"):format(M.MostPaths) }
  end
  if performance.busy() then return nil, "busy" end
  local answer, names = {}, {}
  for i = 1, #list, 2 do
    local path, v = list[i], list[i + 1]
    local at, tg = find(path)
    local ok, why, x = nil, tg, nil
    if at then
      x, why = targets.from_file(targets.at(at.t, tg), v)
      if x ~= nil then
        if at.set then ok, why = at.set(tg, x) else ok, why = menu.put(path, x) end
      end
      names[#names + 1] = path
    end
    if not ok then put(answer, "errors", tostring(path), why or "not set") end
  end
  return read(link, answer, names)
end

function M.ask(device, cable, number, text)
  local request = json.decode(text)
  if type(request) ~= "table" then return "bad_message" end
  local port, page = device .. " " .. (cable or 0), tonumber(request.page)
  local link = { device = device, cable = cable, port = port, page = page, key = page and port .. " " .. page or port }
  local answer, status
  for name, fn in pairs(Requests) do
    if request[name] ~= nil then answer, status = fn(link, number, request, text) break end
  end
  if not answer and not status then answer = { error = "not a request: get, set or watch" } end
  if answer then
    local sent, why = say(link, number, answer)
    if not sent and why == "too_big" then status = why end
  end
  return status
end

return M
