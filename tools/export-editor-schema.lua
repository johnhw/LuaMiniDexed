-- export-editor-schema.lua: writes the patch editor's schema
-- (patch_editor/site/schema.json) from the Pi's own tables, so that the
-- editor knows of no parameter the Pi does not (notes/patch_editor.md):
--
--   voice, op     a voice's fields and an operator's (voices.lua's rows,
--                 as patch.lua's tables have them), the extension's too
--   waves         the operators' waves and their parameters (waves.lua;
--                 slot: the extension byte, p1 or p2, a parameter is kept in)
--   responses     the named responses (response.lua): their points and
--                 interpolation (interp, and interp_id: the engine's number
--                 for it), which the editor makes into 128 values with the
--                 engine's curves (as response.lua does)
--   tg            a TG's settings (perffile.lua's tg_schema); own: one that is this synth's alone
--   performance   the performance's own (perffile.lua's extra_schema)
--   init_voice    INIT VOICE's 156 bytes in hex (voices.lua's, its
--                 operators on): what a voice table leaves out
--   ext           an operator's extension's bytes (voices.lua's ExtFields):
--                 size, and at: each field's offset by its name
--   cores         the other synths that the editor has (src/cores/), by name: each has a file of
--                 its own, below
--   sysex         the Pi's upload protocol (upload.lua): the header, the
--                 command numbers, what GET may ask for (texts), the answers' statuses by name, and the
--                 largest script, performance and names it takes
--
-- Each field: { path, label, type, default, min, max, choices, values,
-- format, doc }. type is "number" (whole), "real", "choice" (choices: the
-- names shown; values: what the table holds, when they are not the
-- names), "bool", "text", or perffile's own for a TG setting ("channel", "response", ...;
-- a channel's choices are the values it takes, channels.lua's order).
-- A voice byte's range is the engine's (md_voice_byte_max): such a field
-- has byte (its offset: an operator's within its 21 bytes) and shift (what
-- the table adds to the byte), and min and max are filled in by the
-- editor from the engine at start-up.
--
-- Usage: luajit tools/export-editor-schema.lua [REPO] > patch_editor/site/schema.json
--        luajit tools/export-editor-schema.lua REPO voice N    (ROM voice N,
--        1-32, as a voice table in JSON: the mock-ups' example)
--        luajit tools/export-editor-schema.lua REPO rom > patch_editor/site/demo/rom.json
--        luajit tools/export-editor-schema.lua REPO performances > patch_editor/site/demo/performances.json
--        luajit tools/export-editor-schema.lua REPO cores    (those synths, a name a line)
--        luajit tools/export-editor-schema.lua REPO core NAME > patch_editor/site/cores/NAME.json
--        (one of them, by its description: { name, label, name_size, code, groups, settings, omit, tone, labels, max_bank, layout, banks }.
--        groups: its voice's, as remote.lua has them (describe.lua); settings: its own of a TG, as rows; omit: the TG settings that it does
--        nothing by; tone: those that are the DX7's and its own too (tone.lua), each with its default, which are in its
--        own table in a file; labels: what it calls some; banks: its factory voices, as described;
--        layout: src/cores/NAME/editor/layout.json, if there is one; code: true if there is an
--        editor/code.js, which is copied to site/cores/NAME.js)
--        (the built-in bank, voices_rom.lua, as the editor's bank of voice
--        tables: { name, voices }, a voice a line)

local repo = arg[1] or "."
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/src/cores/dexed/lua/?.lua;" .. repo .. "/tools/?.lua"
package.preload.lfs = function() return {} end          -- (unused here)

-- The synths but the DX7, which is all the rest of this file
local synths, synth_names = {}, {}
do
  local corespec, list = require "corespec", io.popen(("'%s/tools/synths.sh'"):format(repo))
  for name in list:read("*a"):gmatch("%S+") do
    local path = ("%s/src/cores/%s/lua/%s.lua"):format(repo, name, name)
    local f = io.open(path)
    if f then
      f:close()
      local spec = dofile(path)
      local mistakes = corespec.check(spec)
      assert(#mistakes == 0, path .. ": " .. table.concat(mistakes, "; "))
      if not spec.bare then synth_names[#synth_names + 1], synths[name] = name, spec end
    end
  end
  list:close()
end
if arg[2] == "cores" then
  for _, name in ipairs(synth_names) do print(name) end
  return
end

-- The engine's functions the modules call as they load: the ranges they
-- ask for are the editor's to ask the engine (above)
package.preload.native = function()
  return setmetatable({ constants = setmetatable({}, { __index = function() return 0 end }),
      md_voice_byte_max = arg[2] == "performances" and function() return 127 end or nil },      -- (read there, files of ours)
    { __index = function() return function() return 0 end end })
end
-- The curves' interpolations by name, numbered as the engine numbers them
-- (curves.h's TInterp, which native.constants gives curves.lua on the Pi)
local Interp = {}
do
  local f = assert(io.open(repo .. "/src/audio/curves.h"))
  local body = f:read("*a"):match("enum%s+TInterp%s*{(.-)}")
  f:close()
  local n = 0
  for name in body:gmatch("Interp(%a+)") do
    if name ~= "Unknown" then Interp[name:lower()] = n end
    n = n + 1
  end
end
-- response.lua is read for its shapes (names and points) only: what it
-- builds from them (through curves.lua and hooks.lua, which need the
-- engine) is not used
package.preload.curves = function()
  return { Interp = Interp, MaxPoints = 64, eval = function() return 0 end }
end
package.preload.hooks = function()
  return { owner_now = function() end, on_release = function() end }
end
local json = require("json").encode
local voices = require "voices"
local patch = require "patch"
local waves = require "waves"
local tx81z = require "tx81z"
local perf = require "perffile"
local response = require "response"
local channels = require "channels"

-- A voice table's path for a voices.lua row: the EGs' rates and levels
-- are lists ("rate3" is rates.2, from 0 as the editor counts)
local function table_path(name)
  local pre, what, n = name:match("^(.-)(%a+)(%d)$")
  if what == "rate" or what == "level" then return pre .. what .. "s." .. (n - 1) end
  return name
end

-- INIT VOICE as a table: the fields' defaults
local init = patch.to_table(voices.InitVoice .. string.char(63))        -- (with its operators on)
local function lookup(t, path)
  for k in path:gmatch("[^.]+") do
    if type(t) ~= "table" then return nil end
    t = t[tonumber(k) and tonumber(k) + 1 or k]
  end
  return t
end

local function list(t)                  -- a 0-based Lua list as a JSON list
  local out = {}
  for i = 0, #t do out[#out + 1] = t[i] end
  return out
end

local Kinds = {
  bool = function(f) f.type = "bool" end,
  on = function(f) f.type = "bool" end,
  curve = function(f) f.type = "choice"; f.choices = list(voices.Curves) end,
  wave = function(f) f.type = "choice"; f.choices = list(voices.Waves) end,
  mode = function(f) f.type = "choice"; f.choices = { "ratio", "fixed" } end,
}

-- A parameter's label (the core's NAME.lua)
local _, described = require("corespec").params(require("cores").first.spec.voice)
local function label(name) return (described[name] or described["op1." .. name]).row.label end

local function voice_field(row, default_of)
  local f = { path = table_path(row[1]), label = label(row[1]), format = row.format }
  if row.kind == "on" then
    f.default = true
  else
    f.byte = row[2]
    f.shift = patch.Shift[row.kind] or 0
  end
  local kind = Kinds[row.kind]
  if kind then kind(f) else f.type = "number" end
  if f.default == nil then f.default = lookup(default_of, f.path) end
  return f
end

local voice, op = {}, {}
voice[1] = { path = "name", label = "Name", type = "text", size = voices.NameSize, default = init.name }
for _, row in ipairs(voices.VoiceFields) do voice[#voice + 1] = voice_field(row, init) end
for _, row in ipairs(voices.OpFields) do op[#op + 1] = voice_field(row, init.ops[1]) end
assert(#op == 22, "an operator has 21 bytes and its on")

-- The extension: the wave (with the parameters of the one chosen: waves),
-- its velocity amount, the TX81Z's frequencies (shown unless dx7), the EG
-- shift
local wave_names = {}
for _, w in ipairs(waves.List) do wave_names[#wave_names + 1] = w.name end
op[#op + 1] = { path = "wave", label = label "wave", type = "choice", choices = wave_names,
    default = waves.Default.name, params = true }
-- A field of the extension that is a number, as voices.lua's row has it
local function ext_field(row)
  return { path = row[1], label = label(row[1]), type = "number", min = 0, max = row.max, default = 0 }
end
local ExtOp, ExtVoice = voices.OpField, voices.VoiceField
op[#op + 1] = ext_field(ExtOp.amount_velocity)
op[#op + 1] = { path = "tx81z.mode", label = label "tx81z.mode", type = "choice",
    choices = list(tx81z.SystemName), default = tx81z.SystemName[tx81z.System.dx7] }
for _, name in ipairs { "tx81z.coarse", "tx81z.fine", "tx81z.range" } do op[#op + 1] = ext_field(ExtOp[name]) end
local shifts, shift_names = list(patch.EgShift), {}
for i, db in ipairs(shifts) do shift_names[i] = db == 96 and "off" or db .. " dB" end
op[#op + 1] = { path = "eg_shift", label = label "eg_shift", type = "choice", choices = shift_names,
    values = shifts, default = 96 }
op[#op + 1] = ext_field(ExtOp.key_curve)
-- The voice's own in the extension (patch.lua's VoiceExt; OP1's bytes)
voice[#voice + 1] = ext_field(ExtVoice.random_pitch)
local ranges, range_names = list(patch.PegRanges), {}
for i, r in ipairs(ranges) do range_names[i] = (r == 0.5 and "1/2" or tostring(r)) .. " oct" end
voice[#voice + 1] = { path = "pitch_eg_range", label = label "pitch_eg_range", type = "choice", choices = range_names,
    values = ranges, default = 8 }
voice[#voice + 1] = { path = "pitch_eg_velocity", label = label "pitch_eg_velocity", type = "bool", default = false }

local wave_list = {}
for _, w in ipairs(waves.List) do
  local params = {}
  for i, p in ipairs(w.params) do
    params[i] = { path = p.name, label = p.label, type = "number", min = p.min or 0, max = p.max, slot = p.slot,
            default = p.default }
  end
  wave_list[#wave_list + 1] = { name = w.name, label = w.label, id = w.id, params = params }
end

local responses = {}
for _, name in ipairs(response.Shapes) do
  local n = response.Named[name]
  if n then
    local points = {}
    for i, p in ipairs(n) do points[i] = { p[1], p[2] } end
    responses[#responses + 1] = { name = name, interp = n.interp,
        interp_id = Interp[n.interp or "linear"], points = points }
  end
end

-- perffile's rows: { path, kind, default, min = , max = , choices = , doc = }
local function setting(row)
  local f = { path = row[1], type = row[2], default = row[3], min = row.min, max = row.max,
        choices = row.choices, doc = row.doc, draft = row.draft }
  if f.type == "response" then f.choices = response.Shapes end
  if f.type == "channel" then           -- (kinds.lua's: 1-16, and the row's others)
    f.choices = {}
    for _, ch in ipairs(channels.All) do
      if type(ch) == "number" then f.choices[#f.choices + 1] = ch end
    end
    for _, ch in ipairs(row.channels or { channels.Omni, channels.Disabled }) do
      f.choices[#f.choices + 1] = ch
    end
  end
  return f
end
local tg, performance = {}, {}
local own = perf.schemas[require("cores").first].mine
for _, row in ipairs(perf.tg_schema) do
  local f = setting(row)
  f.own = own[row[1]]
  tg[#tg + 1] = f
end
for _, row in ipairs(perf.extra_schema) do performance[#performance + 1] = setting(row) end

local init_voice = (voices.InitVoice .. string.char(63)):gsub(".", function(c)
  return ("%02X"):format(c:byte())
end)
local ext = { size = voices.ExtSize, at = {} }
for _, f in ipairs(voices.ExtFields) do ext.at[f[1]] = f[2] end
for _, f in ipairs(voices.VoiceExtFields) do ext.at[f[1]] = f[2] end   -- (the voice's: OP1's bytes)

-- upload.lua (loaded last: it puts its own require in place of the
-- global one, put back here)
local sysex
do
  local require_ = require
  local scripts = require "scripts"
  local upload = require "upload"
  _G.require = require_
  sysex = { header = upload.Header, commands = upload.Commands, texts = upload.Texts,
    status = upload.Status, max_script = upload.MaxSize, max_performance = upload.MaxPerfSize,
    max_name = upload.MaxNameLength, max_script_name = scripts.NameMax }
end

-- ROM voice n as a voice table
local function rom_voice(n)
  local hex = require("voices_rom")[n]
  return patch.to_table((hex:gsub("..", function(h) return string.char(tonumber(h, 16)) end)))
end
if arg[2] == "voice" then
  io.write(json(rom_voice(tonumber(arg[3]) or 1)), "\n")
  return
elseif arg[2] == "core" then
  local describe, spec = require "describe", assert(synths[arg[3]], "no such synth in the editor")
  local groups, omit, labels = {}, {}, {}
  describe.voice(function(g)
    g.rows = {}
    groups[#groups + 1] = g
    return g
  end, spec)
  for _, row in ipairs(perf.HostRows) do
    local obeyed, label = describe.obeyed(spec, row[1])
    if not obeyed then omit[#omit + 1] = row[1] else labels[row[1]] = label end
  end
  -- (a line for each group, and each bank: a change reads as one)
  local function lines(list)
    local out = {}
    for i, v in ipairs(list) do out[i] = "    " .. json(v) end
    return "[\n" .. table.concat(out, ",\n") .. "\n  ]"
  end
  io.write("{\n", '  "generated": "tools/export-editor-schema.lua: do not edit",\n')
  io.write(('  "name": %s,\n  "label": %s,\n  "name_size": %d,\n'):format(json(spec.name), json(spec.label or spec.name), spec.name_size))
  io.write('  "groups": ', lines(groups), ",\n")
  local folder = ("%s/src/cores/%s/editor/"):format(repo, spec.name)
  local file = io.open(folder .. "layout.json")
  if file then
    local layout, why = require("json").decode(file:read("*a"))
    file:close()
    assert(layout, folder .. "layout.json: " .. tostring(why))
    io.write('  "layout": ', json(layout), ",\n")
  end
  file = io.open(folder .. "code.js")
  if file then file:close() io.write('  "code": true,\n') end
  package.path = ("%s/src/cores/%s/lua/?.lua;%s"):format(repo, spec.name, package.path)
  local banks = spec.code and require(spec.code).banks
  io.write(('  "max_bank": %d,\n'):format(require("corespec").max_bank(spec, banks)))
  io.write('  "settings": ', json(describe.settings(spec)), ",\n")
  io.write('  "omit": ', json(omit), ",\n")
  local tone = {}
  for _, row in ipairs(require("tone").rows(spec)) do tone[row[1]] = row[3] end
  if next(tone) then io.write('  "tone": ', json(tone), ",\n") end
  io.write('  "labels": ', json(require("json").object(labels)), ",\n")
  io.write('  "banks": ', lines(spec.banks or {}), "\n}\n")
  return
elseif arg[2] == "rom" then
  local rom = require "voices_rom"
  io.write('{"name": "ROM 1", "voices": [\n')
  for n = 1, #rom do io.write("  ", json(rom_voice(n)), n < #rom and ",\n" or "\n") end
  io.write("]}\n")
  return
end

-- The card's showcase and its start-up performance, as the Pi's JSON has them, for the page's list: a performance a line.
-- (The DX7's TGs are read and written as the Pi does it; another synth's are their tables as they stand)
if arg[2] == "performances" then
  local perfjson, list = require "perfjson", {}
  for path in io.popen(("ls '%s'/examples/performances/126_Showcase/*.lua '%s/src/config/performance.lua'"):format(repo, repo)):lines() do
    local f = assert(io.open(path))
    local root, count = assert(perf.run(f:read("*a"), path)), 0
    f:close()
    local others = {}
    for t, tg in pairs(root.tg) do
      count = math.max(count, t)
      if tg.synth then others[t], root.tg[t] = tg, {} end
    end
    local p, _, warnings = perf.parse(root, count)
    assert(#warnings == 0, path .. ": " .. tostring(warnings[1]))
    local out = perfjson.performance(p, nil, count, root.name)
    for t, tg in pairs(others) do out.tg[t] = tg end
    list[#list + 1] = json(out)
  end
  io.write("[\n", table.concat(list, ",\n"), "\n]\n")
  return
end

-- One field a line, so that a change reads as one
local function section(name, rows, last)
  io.write(('  "%s": [\n'):format(name))
  for i, r in ipairs(rows) do io.write("    ", json(r), i < #rows and ",\n" or "\n") end
  io.write("  ]", last and "\n" or ",\n")
end
io.write("{\n")
io.write('  "generated": "tools/export-editor-schema.lua: do not edit",\n')
section("voice", voice)
section("op", op)
section("waves", wave_list)
section("responses", responses)
section("tg", tg)
section("performance", performance)
io.write('  "cores": ', json(synth_names), ",\n")
io.write('  "init_voice": ', json(init_voice), ",\n")
io.write('  "ext": ', json(ext), ",\n")
io.write('  "sysex": ', json(sysex), "\n")
io.write("}\n")
