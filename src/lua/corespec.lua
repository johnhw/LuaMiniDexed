-- corespec.lua: what a synth core's description (the module of its name, pad.lua) may say, and what a
-- voice is by it (cores/api.md; why it is so: notes/core-design.md).
--
-- The description is data only: no functions. A mistake in it is refused, here, by the
-- build (tools/corecheck.lua) and as the kernel starts. What a file has that the
-- description does not say is kept, never refused: files outlive the kernels.
--
--   corespec.check(spec)         its mistakes, a list of text (none: empty)
--   corespec.params(rows)        its parameters, the groups spread out: a list, and by path:
--                                { path, row, group (its row), n (which of a group that
--                                has a count), default }
--   corespec.complete(spec)      the host's own rows put after the voice's, if there are any that move
--                                for each note (notemod.lua): spec. (check does it)
--   corespec.to_engine(row, v, number)   a value as the C++ has it; number: [path] = its number
--                                there, from 0, for a route's target
--   corespec.unlike(spec, own)   where spec, a description on the card, does not say what the
--                                kernel's own does of what its C++ and the files go by: a
--                                list of text (none: empty)
--   corespec.names(spec)         the names its C++ has: its voice's paths and its TG's
--   corespec.fits(row, v)        true if v is a value of it; else nil, and the nearest
--                                one if it is only past the range
--   corespec.configure(spec, user)   the user's own ways with the parameters (the setting
--                                synth.params), put in the rows; what was refused, a list
--   corespec.configurable(spec)  the rows by the names they have there
--   corespec.obeys(spec, name)   whether it obeys a control of the host's (Uses)
--   corespec.called(group, n, get)   what number n of a group with called is, in a word or two, by its values now
--                                (get(path of a row) -> number): "Kick", "Layer of 1", "Free"
--   corespec.own(row, field)     a field of a row: the user's, else the description's
--
-- A voice here is { name, values = { [path] = v }, rest = what was not understood }: it
-- goes with the voice wherever the voice goes, and is saved with it, until the very
-- value is set. In a file it is a table: the name, and each value not at its default.
--   corespec.read_voice(spec, t, warnings)   from a file's table (nil: another synth's)
--   corespec.write_voice(spec, voice)        back to one
--   corespec.set(voice, path, v)
--   corespec.new_voice(spec)     a new one: each parameter's init, else its default

local kinds = require "kinds"
local util = require "util"
local notemod = require "notemod"
local tone = require "tone"

local M = {}

M.MostVoices = 128              -- a bank's (a program change's numbers)
-- The number of the bank of the user's own voices (ownvoices.lua), which no other has: CC 0 at 0 and CC 32 at 127
M.OwnBank = 128
-- The highest bank a synth may have. on_card: its code finds some on the card, and how many there are that says
function M.max_bank(spec, on_card)
  return spec.max_bank or on_card and 1024 or math.max(M.OwnBank, #(spec.banks or {}))
end

local copy, same = util.copy, util.same

local function finite(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge end
local function whole(v) return finite(v) and v % 1 == 0 end

---------------------------------------------------------------------------
-- The description

-- Its fields; and those that are planned, but that this host does nothing with yet
local Fields = { name = "string", label = "string", draft = "boolean", name_size = "number",
  uses = "table", controllers = "table", tg = "table", voice = "table", cc = "table", banks = "table",
  live = "table", code = "string", bare = "boolean", per_bank = "number", max_bank = "number",
  detune_cents = "number", editor = "boolean", tone = "boolean", envelopes = "string",
  feel = "table", struck = "boolean" }
local Planned = { settings = 1 }
local RowFields = { min = 1, max = 1, step = 1, unit = 1, scale = 1, page = 1, choices = 1, label = 1, doc = 1, each = 1,
  init = 1, move = 1, draft = 1, was = 1, list = 1, size = 1, affects = 1, after = 1, made = 1, target = 1, keyed = 1, of_tg = 1, least = 1, most = 1, texts = 1,
  when = 1, log = 1 }
local GroupFields = { group = 1, count = 1, label = 1, short = 1, menu = 1, titled = 1, together = 1, by = 1, called = 1 }
local Kinds = { number = 1, real = 1, bool = 1, choice = 1, string = 1 }
local PlannedKinds = { data = 1 }
local Moves = { note = 1, audio = 1, step = 1, no = 1 }
-- The one core whose names lua-1.6 had, with no "voice." or "NAME." before them, and no
-- table of its own in a file (bare). A closed list: files have them
local Bare = { dexed = true }
M.Uses = { pitch_bend = 1, portamento = 1, mono = 1, detune = 1, tuning = 1, sustain = 1, sostenuto = 1,
  hold = 1, note_gain = 1, note_pitch = 1, overdrive = 1 }
-- (a core on audio/tgnotes.h obeys them all, and says nothing)
function M.obeys(spec, name)
  if not spec.uses then return M.Uses[name] ~= nil end
  for _, use in ipairs(spec.uses) do if use == name then return true end end
  return false
end
-- What a controller (the mod wheel, foot, breath, pressure) may move: each has a switch for
-- it, by the name lua-1.6 has. A core says which it obeys, and what it is there
M.Moved = { "pitch", "amplitude", "eg_bias" }
-- (a voice's own, and names the file has beside its parameters)
M.Reserved = { name = 1, v = 1, core = 1, bank = 1, voice = 1, voice_data = 1 }

function M.fits(row, v)
  local kind = row[2]
  if kind == "number" or kind == "real" then
    if not finite(v) or kind == "number" and not whole(v) then return nil end
    if v < row.min then return nil, row.min elseif v > row.max then return nil, row.max end
    return true
  elseif kind == "bool" then
    return type(v) == "boolean" or nil
  elseif kind == "string" then
    return type(v) == "string" and #v <= row.size or nil
  end
  for _, c in ipairs(row.choices) do if c == v then return true end end
  return nil
end

-- (the editor's: patch_editor/site/js/ui/pads.js)
function M.called(group, n, get)
  local c, sounds = group.called, false
  for _, path in ipairs(c.sounds) do sounds = sounds or get(path) >= 1 end
  if not sounds then return "Free" end
  local layer = get(c.layer)
  if layer > 0 and layer ~= n then return "Layer of " .. math.floor(layer) end
  -- the name that most of its keys have, the first of those
  local many, best = {}, nil
  for key = get(c.from), math.max(get(c.from), get(c.to)) do
    local name = c.names[key]
    if name then
      many[name] = (many[name] or 0) + 1
      if not best or many[name] > many[best] then best = name end
    end
  end
  return best or kinds.note_text(get(c.from))
end

M.Feels = { brighter = true, longer = true }     -- (what a description's feel may have)

function M.params(rows)
  local list, by = {}, {}
  local function add(row, path, n, group)     -- (n: nil in a group with no count, "filter.cutoff")
    local p = { path = path, row = row, n = n, default = row[3], group = group }
    if n and row.each then p.default = row.each[n] end
    list[#list + 1], by[path] = p, p
  end
  for _, row in ipairs(rows) do
    if row.group then
      for n = 1, row.count or 1 do
        for _, r in ipairs(row) do
          add(r, row.group .. (row.count and n or "") .. "." .. r[1], row.count and n, row)
        end
      end
    else
      add(row, row[1])
    end
  end
  return list, by
end

local completed = setmetatable({}, { __mode = "k" })    -- [spec] = its voice's parameters, as params gives them: for each voice read
function M.complete(spec)
  if completed[spec] then return spec end
  local moved = {}
  local params = { M.params(spec.voice) }
  for _, p in ipairs(params[1]) do if p.row.move == "note" then moved[#moved + 1] = p end end
  if #moved > 0 then
    for _, group in ipairs(notemod.rows(moved, spec.envelopes)) do spec.voice[#spec.voice + 1] = group end
    params = { M.params(spec.voice) }
  end
  completed[spec] = params
  return spec
end

local function voice_params(spec)
  local kept = completed[spec]
  if kept then return kept[1], kept[2] end
  return M.params(spec.voice)
end

function M.to_engine(row, v, number)
  local kind = row[2]
  if kind == "bool" then return v and 1 or 0
  elseif row.target then return (number[v] or -1) + 1           -- (0: none)
  elseif kind == "choice" then
    for i, c in ipairs(row.choices) do if c == v then return i - 1 end end
    return 0
  end
  return tonumber(v) or 0                 -- (a string's is not here: prepare.lua)
end

function M.names(spec)
  local names = {}
  for _, p in ipairs((M.params(spec.voice))) do if not p.row.made then names[#names + 1] = p.path end end
  for _, row in ipairs(not spec.bare and spec.tg or {}) do names[#names + 1] = row[1] end
  return names
end

-- A row's mistakes, said by bad(where, what); count: how many its group has, if it has one
local function check_row(row, count, bad)
  local path, kind, default = row[1], row[2], row[3]
  if type(path) ~= "string" or not path:match("^[a-z][a-z0-9_.]*$") or path:match("%.%.") or path:match("%.$") then
    return bad(tostring(path), "not a path (small letters, digits, _ and dots)")
  end
  if PlannedKinds[kind] then return bad(path, ("the host has no %s yet"):format(kind)) end
  if not Kinds[kind] then return bad(path, "no kind " .. tostring(kind)) end
  for k in pairs(row) do
    if type(k) == "string" and not RowFields[k] or type(k) == "number" and k > 3 then
      bad(path, "no field " .. tostring(k))
    end
  end
  local number = kind == "number" or kind == "real"
  if number and not (finite(row.min) and finite(row.max) and row.min < row.max) then
    return bad(path, "a number has a min and a max")
  end
  if kind == "choice" and (type(row.choices) ~= "table" or #row.choices < 2) then
    return bad(path, "a choice has choices")
  end
  if kind == "string" then
    if not (whole(row.size) and row.size > 0) then return bad(path, "a string has a size, its longest") end
    if type(row.list) ~= "string" then return bad(path, "a string has a list, what it may be (code.lists)") end
  elseif row.list ~= nil or row.size ~= nil then
    bad(path, "list and size are a string's")
  end
  if not M.fits(row, default) then bad(path, ("its default is not a value of it (%s)"):format(tostring(default))) end
  if row.init ~= nil and not M.fits(row, row.init) then bad(path, "its init is not a value of it") end
  if row.each then
    if not count or type(row.each) ~= "table" or #row.each ~= count then
      bad(path, "each: one default for each of its group")
    else
      for _, v in ipairs(row.each) do if not M.fits(row, v) then bad(path, "each: not a value of it: " .. tostring(v)) end end
    end
  end
  if row.made ~= nil and not (row.made == true and row.move == "no" and kind ~= "string") then
    bad(path, 'made: true, of one that is no string and has move = "no"')
  end
  if row.move ~= nil and not Moves[row.move] then bad(path, "move: note, audio, step or no") end
  if (row.move == "audio" or row.move == "note") and not number then bad(path, "only a number moves at audio rate") end
  if row.target ~= nil then bad(path, "target: the host's routes' alone") end
  for _, k in ipairs { "keyed", "of_tg" } do
    if row[k] ~= nil and not (row[k] == true and kind ~= "string" and row.move == "no") then bad(path, k .. ': true, of one that is no string and has move = "no"') end
  end
  if row.of_tg and kind ~= "number" then bad(path, "of_tg: a number") end
  if row.affects ~= nil and not (row.affects == true and count) then
    bad(path, "affects: true, in a group with a count")
  end
  if row.scale ~= nil and not (kinds.Scales[row.scale] and number and not row.unit) then
    bad(path, 'scale: "time", "pitch", "note", "pan" or "breakpoint", of a number with no unit')
  end
  for _, k in ipairs { "least", "most" } do
    if row[k] ~= nil and not (type(row[k]) == "string" and number) then bad(path, k .. ": a word, of a number") end
  end
  if row.texts ~= nil and not (kind == "choice" and type(row.texts) == "table" and #row.texts == #row.choices) then
    bad(path, "texts: a list, one for each choice")
  end
  if row.log ~= nil and not (row.log == true and kind == "real" and row.min > 0) then bad(path, "log: true, of a real number above 0") end
  if row.when ~= nil and not (type(row.when) == "table" and type(row.when[1]) == "string" and row.when[2] ~= nil) then
    bad(path, "when: { another row beside it, its value }")
  end
  if row.page ~= nil and not count then bad(path, "page: in a group with a count") end
  for _, k in ipairs { "label", "unit", "doc", "page" } do
    if row[k] ~= nil and type(row[k]) ~= "string" then bad(path, k .. ": a text") end
  end
  if row.step ~= nil and not (number and finite(row.step) and row.step > 0) then bad(path, "step: a number above 0") end
end

-- The mistakes of a list of rows and groups; whose: "voice" or "live"
-- (what a when or a called refers to has to be there)
local function check_rows(rows, whose, bad)
  local named = {}
  for _, row in ipairs(rows) do
    if type(row) ~= "table" then
      bad(whose, "a row is a table")
    elseif row.group then
      local group = tostring(row.group)
      if named[group] then bad(group, "a group there twice") end
      named[group] = true
      for k in pairs(row) do
        if type(k) == "string" and not GroupFields[k] then bad(group, "no field " .. k) end
      end
      if not group:match("^[a-z][a-z_]*$") then bad(group, "a group's name is small letters and _") end
      if row.short ~= nil and not (type(row.short) == "string" and row.short:find("^%w%w?%w?$")) then
        bad(group, "short: one to three letters, for its title where there is no room")
      end
      for _, k in ipairs { "label", "menu", "together" } do
        if row[k] ~= nil and type(row[k]) ~= "string" then bad(group, k .. ": a text") end
      end
      if row.count ~= nil and (not whole(row.count) or row.count < 1 or row.count > 128) then
        bad(group, "count: 1 to 128, or none")
      elseif row.by ~= nil and not (row.count and whole(row.by) and row.by > 1 and row.count % row.by == 0 and not row.together) then
        bad(group, "by: so many to a menu, of a count that is a multiple of it")
      elseif #row == 0 then
        bad(group, "nothing in it")
      else
        for _, r in ipairs(row) do
          if type(r) ~= "table" or r.group then
            bad(group, "a row of a group is a parameter")
          else
            check_row(r, row.count, function(where, what) bad(group .. "." .. where, what) end)
          end
        end
        local there = {}
        for _, r in ipairs(row) do if type(r) == "table" and r[1] then there[r[1]] = r end end
        for _, r in ipairs(row) do
          if type(r) == "table" and type(r.when) == "table" and not (there[r.when[1]] and M.fits(there[r.when[1]], r.when[2])) then
            bad(group .. "." .. tostring(r[1]), "when: no such row beside it, or no value of it")
          end
        end
        local called = row.called
        if called ~= nil and not (type(called) == "table" and row.count and there[called.from] and there[called.to] and there[called.layer]
           and type(called.sounds) == "table" and type(called.names) == "table") then
          bad(group, "called: { from, to (its keys), layer, sounds (rows of it), names (by the key) }")
        end
      end
    else
      check_row(row, nil, bad)
    end
  end
end

function M.check(spec)
  local errors = {}
  local function bad(where, what) errors[#errors + 1] = where .. ": " .. what end
  if type(spec) ~= "table" then return { "not a table" } end
  for k, v in pairs(spec) do
    if Planned[k] then bad(k, "the host does nothing with it yet")
    elseif not Fields[k] then bad(tostring(k), "not a field of a description")
    elseif type(v) ~= Fields[k] and not (k == "tone" and type(v) == "table") then bad(k, "a " .. Fields[k]) end
  end
  local others = type(spec.tone) == "table" and copy(spec.tone) or {}           -- (its filter and compressor that begin otherwise)
  for _, row in ipairs(next(others) and tone.rows {} or {}) do
    if others[row[1]] ~= nil and not M.fits(row, others[row[1]]) then bad("tone", row[1] .. ": not a value of it") end
    others[row[1]] = nil
  end
  for path in pairs(others) do bad("tone", "no setting " .. tostring(path)) end
  for _, k in ipairs { "name", "name_size", "voice" } do
    if spec[k] == nil then bad(k, "missing") end
  end
  if #errors > 0 then return errors end
  if not spec.name:match("^[a-z][a-z0-9_]*$") then bad("name", "small letters, digits and _") end
  if spec.code and not spec.code:match("^[a-z][a-z0-9_]*$") then bad("code", "a module's name") end
  for _, k in ipairs { "name_size", "per_bank", "max_bank" } do
    if spec[k] and (not whole(spec[k]) or spec[k] < 1) then bad(k, "a whole number above 0") end
  end
  if spec.per_bank and spec.per_bank > M.MostVoices then bad("per_bank", ("%d at most"):format(M.MostVoices)) end
  if spec.bare and not Bare[spec.name] then bad("bare", "only a core that lua-1.6 had") end
  if (spec.per_bank or spec.max_bank or spec.live or not spec.banks) and not spec.code then
    bad("code", "missing: banks that are not here, and live, are code's")
  end
  for _, use in ipairs(spec.uses or {}) do
    if not M.Uses[use] then bad("uses", "the host has no " .. tostring(use)) end
  end

  for k, label in pairs(spec.controllers or {}) do
    local known = false
    for _, what in ipairs(M.Moved) do known = known or what == k end
    if not known then bad("controllers", "pitch, amplitude or eg_bias, not " .. tostring(k)) end
    if type(label) ~= "string" then bad("controllers", tostring(k) .. ": what it moves, a text") end
  end

  check_rows(spec.voice, "voice", bad)
  check_rows(spec.live or {}, "live", bad)
  local moved
  for _, p in ipairs((M.params(#errors == 0 and spec.voice or {}))) do moved = moved or p.row.move == "note" end
  for _, row in ipairs(moved and not completed[spec] and spec.voice or {}) do
    if notemod.Groups[row.group] then bad(row.group, "the host's name for what moves each note (notemod.lua)") end
  end
  for _, field in ipairs { "live", "tg" } do
    for _, p in ipairs((M.params(#errors == 0 and spec[field] or {}))) do
      if p.row.move == "note" then bad(tostring(p.path), "only a voice's parameter moves for each note") end
    end
  end
  if spec.envelopes and spec.envelopes ~= "dx7" then bad("envelopes", '"dx7", or none') end
  if spec.envelopes and not moved then bad("envelopes", 'only with a row of move = "note"') end
  if #errors > 0 then return errors end
  M.complete(spec)

  -- each path is there once, and is not a group's name too
  local list, by = M.params(spec.voice)
  local groups, seen = {}, {}
  for _, p in ipairs(list) do
    for at in p.path:gmatch("()%.") do groups[p.path:sub(1, at - 1)] = p.path end
    if seen[p.path] then bad(p.path, "there twice") end
    seen[p.path] = true
  end
  for _, p in ipairs(list) do
    if p.row.list and not spec.code then bad(p.path, "its list is in code, and there is none") end
    if p.row.after then bad(p.path, "after: only a TG's setting has it") end
    if groups[p.path] then bad(p.path, "a value, and a group too: " .. groups[p.path]) end
    if M.Reserved[p.path:match("^[^.]+")] then bad(p.path, "a reserved name") end
  end

  for name, moves in pairs(spec.feel or {}) do
    if not M.Feels[name] then bad("feel", tostring(name) .. ": brighter or longer") end
    for path, by in pairs(type(moves) == "table" and moves or {}) do
      if not seen[path] then bad("feel", tostring(path) .. ": no parameter of the voice") end
      if type(by) ~= "number" and not (type(by) == "table" and type(by[1]) == "number" and (by[2] == nil or type(by[2]) == "number")) then
        bad("feel", tostring(path) .. ": how far, a number, or { that, where it stops, unless = { [parameter] = value } }")
      end
      for other in pairs(type(by) == "table" and type(by.unless) == "table" and by.unless or {}) do
        if not seen[other] then bad("feel", tostring(path) .. ": unless: no parameter " .. tostring(other)) end
      end
    end
  end

  for _, p in ipairs((M.params(spec.live or {}))) do
    if seen[p.path] or groups[p.path] then bad(p.path, "there twice") end
    if p.row[2] ~= "number" and p.row[2] ~= "real" then bad(p.path, "live: a number") end
    seen[p.path] = true
  end

  -- a TG's own settings: beside the voice in a file, and one set of names in the C++
  -- (bare: among the host's, and TG parameters of the C++'s: coreparams.h)
  for _, row in ipairs(spec.tg or {}) do
    local path = type(row) == "table" and tostring(row[1])
    if not path then
      bad("tg", "a row is a table")
    elseif row.group or path:find(".", 1, true) and not spec.bare then
      bad(path, "a TG's setting has a plain name, and no group")
    elseif seen[path] or groups[path] then
      bad(path, "there twice")
    elseif M.Reserved[path] or tone.Names[path] then
      bad(path, "a reserved name")
    else
      check_row(row, nil, bad)
      for _, k in ipairs { "init", "made", "affects" } do
        if row[k] ~= nil then bad(path, "a TG's setting has no " .. k) end
      end
      if row.after ~= nil and not (spec.bare and type(row.after) == "string") then bad(path, "after: a host's setting, of bare ones") end
      if row[2] == "string" then bad(path, "a TG's setting is no string yet") end
    end
    if path then seen[path] = true end
  end

  for cc, target in pairs(spec.cc or {}) do
    target = type(target) == "string" and target:gsub("^%-", "") or target      -- ("-voice.rate": the other way round)
    local path = type(target) == "string" and target:match("^voice%.(.+)$")
    if not whole(cc) or cc < 0 or cc > 119 then bad("cc " .. tostring(cc), "a CC is 0 to 119") end
    if not (path and by[path] or spec.bare and seen[target] or tone.setting(spec, target)) then bad("cc " .. tostring(cc), "no parameter " .. tostring(target)) end
  end
  if spec.banks and #spec.banks == 0 then bad("banks", "one at least") end
  for b, bank in ipairs(spec.banks or {}) do
    local where = "bank " .. b
    if type(bank) ~= "table" or type(bank.name) ~= "string" or type(bank.voices) ~= "table" or #bank.voices == 0 then
      bad(where, "a name, and voices")
    else
      if #bank.voices > M.MostVoices then bad(where, ("%d voices at most"):format(M.MostVoices)) end
      for n, voice in ipairs(bank.voices) do
        local warnings = {}
        local v = type(voice) == "table" and M.read_voice(spec, voice, warnings)
        if v and #v.name > spec.name_size then warnings[1] = "its name is too long" end
        if not v or warnings[1] then bad(("%s, voice %d"):format(where, n), warnings[1] or "not a table, or another synth's") end
      end
    end
  end
  return errors
end

-- What a value means is not a card's to change: its name, kind and default, for the files,
-- and a choice's place in its list, for the C++. What is shown, how far a knob goes, the
-- banks, the CCs and what a new voice has are
function M.unlike(spec, own)
  local out = {}
  local function no(...) out[#out + 1] = string.format(...) end
  if spec.name ~= own.name then return { ("it is the synth %s's"):format(spec.name) } end
  M.complete(spec)
  M.complete(own)
  for _, field in ipairs { "code", "bare" } do
    if spec[field] ~= own[field] then no("%s: another", field) end
  end
  if tone.has(spec) ~= tone.has(own) then no("tone: another") end        -- (files have its settings)
  local theirs = tone.rows(spec)
  for i, row in ipairs(tone.has(spec) == tone.has(own) and tone.rows(own) or {}) do
    if theirs[i][3] ~= row[3] then no("%s: another default", row[1]) end
  end
  for _, field in ipairs { "voice", "tg", "live" } do
    local list, by = M.params(spec[field] or {})
    local own_list, own_by = M.params(own[field] or {})
    for _, p in ipairs(own_list) do
      local q = by[p.path]
      if not q then no("%s: missing", p.path)
      elseif q.row[2] ~= p.row[2] then no("%s: another kind", p.path)
      elseif not same(q.default, p.default) then no("%s: another default", p.path)
      elseif not same(q.row.choices, p.row.choices) then no("%s: other choices, or in another order", p.path)
      elseif q.row.list ~= p.row.list then no("%s: another list", p.path) end
    end
    for _, p in ipairs(list) do
      if not own_by[p.path] then no("%s: the kernel has no such parameter", p.path) end
    end
  end
  return out
end

---------------------------------------------------------------------------
-- Voices

local function lookup(t, path)
  for key in path:gmatch("[^.]+") do
    if type(t) ~= "table" then return nil end
    t = t[key]
  end
  return t
end

-- The value at path taken out of t, and the groups that leaves empty
local function take(t, path)
  local group, rest = path:match("^([^.]+)%.(.+)$")
  if not group then t[path] = nil return end
  if type(t[group]) ~= "table" then t[group] = nil return end    -- (a file's "bad" for a group: gone once one of it is set)
  take(t[group], rest)
  if next(t[group]) == nil then t[group] = nil end
end

-- A value at path put in t, unless something else is in the place of its group
local function put(t, path, v)
  local group, rest = path:match("^([^.]+)%.(.+)$")
  if not group then t[path] = v return end
  if t[group] == nil then t[group] = {} end
  if type(t[group]) == "table" then put(t[group], rest, v) end
end

-- Each value of the rest that is not a parameter's: fn(its path)
local function each_unknown(rest, by, fn, at)
  for k, v in pairs(rest) do
    local path = (at or "") .. tostring(k)
    if not by[path] then
      if type(v) == "table" and next(v) ~= nil then each_unknown(v, by, fn, path .. ".") else fn(path) end
    end
  end
end

function M.read_voice(spec, t, warnings)
  if t.core ~= nil and t.core ~= spec.name then return nil end
  local list, by = voice_params(spec)
  local rest = copy(t)
  local voice = { name = tostring(t.name or ""), values = {}, rest = rest }
  rest.name, rest.core = nil, nil
  for _, p in ipairs(list) do
    local v = lookup(t, p.path)
    local ok, near = nil, nil
    if v ~= nil then ok, near = M.fits(p.row, v) end
    if ok then
      take(rest, p.path)
    elseif v ~= nil then
      warnings[#warnings + 1] = p.path .. (near and " (past its range)" or " (not a value of it)")
      v = near
    end
    if v == nil then v = p.default end
    voice.values[p.path] = v
  end
  local names = {}
  each_unknown(rest, by, function(path) names[#names + 1] = path .. " (not a voice's)" end)
  table.sort(names)
  for _, name in ipairs(names) do warnings[#warnings + 1] = name end
  return voice
end

function M.write_voice(spec, voice)
  local out = copy(voice.rest)
  for _, p in ipairs((voice_params(spec))) do
    if lookup(out, p.path) == nil and not same(voice.values[p.path], p.default) then
      put(out, p.path, voice.values[p.path])
    end
  end
  out.name = voice.name
  return out
end

function M.set(voice, path, v)
  voice.values[path] = v
  take(voice.rest, path)
end

function M.new_voice(spec)
  local voice = { name = "Init", values = {}, rest = {} }
  for _, p in ipairs((voice_params(spec))) do
    local init = M.own(p.row, "init")
    if init == nil then init = p.default end
    voice.values[p.path] = init
  end
  return voice
end

---------------------------------------------------------------------------
-- The user's own ways: { cutoff = { label = "Brightness", init = 80, max = 100 },
-- ["osc.width"] = { hide = true } } (a group's: each of it). None of it can change what
-- a file means: a voice past the user's min or max plays, and is saved, as it is

local UserFields = {
  label = function(_, v) return type(v) == "string" and #v > 0 end,
  hide = function(_, v) return type(v) == "boolean" end,
  init = function(row, v) return M.fits(row, v) end,
  step = function(row, v) return row.min and finite(v) and v > 0 and (row[2] == "real" or whole(v)) end,
  min = function(row, v) return row.min and M.fits(row, v) end,
  max = function(row, v) return row.min and M.fits(row, v) end,
}

function M.own(row, field)
  local user = row.user
  if user and user[field] ~= nil then return user[field] end
  return row[field]
end

-- [the name it goes by there] = its row: "width", "osc.width" (of each osc)
function M.configurable(spec)
  local rows = {}
  for _, row in ipairs(spec.voice) do
    if row.group then
      for _, r in ipairs(row) do rows[row.group .. "." .. r[1]] = r end
    else
      rows[row[1]] = row
    end
  end
  return rows
end

function M.configure(spec, user)
  local refused, rows = {}, M.configurable(spec)
  local function no(...) refused[#refused + 1] = string.format(...) end
  for path, t in pairs(user) do
    local row = rows[path]
    if not row then
      no("%s: this synth has no such parameter", tostring(path))
    elseif type(t) ~= "table" then
      no("%s: a table: { label = , init = , ... }", path)
    else
      row.user = {}
      for field, v in pairs(t) do
        local fits = UserFields[field]
        if not fits then no("%s.%s: not one of hide, init, label, max, min, step", path, tostring(field))
        elseif not fits(row, v) then no("%s.%s: %s is not a value of it", path, field, tostring(v))
        else row.user[field] = v end
      end
      if row.min and M.own(row, "min") >= M.own(row, "max") then
        no("%s: its min is not below its max", path)
        row.user.min, row.user.max = nil, nil
      end
    end
  end
  table.sort(refused)
  return refused
end

return M
