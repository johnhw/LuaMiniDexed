-- corevoice.lua: a synth core's voices, for synthcore.lua: what each TG plays, its banks, and the functions that
-- synth.lua has for them (S.voice_put, S.load_bank_voice, S.store_voice ...).
--
--   corevoice.install(c)   c.M gets voice, plays and leave (c: what synthcore.lua knows of the core)

local util = require "util"
local datafile = require "datafile"
local kinds = require "kinds"
local spec_of = require "corespec"
local tone = require "tone"
local corestore = require "corestore"
-- Native, fault, trace, library, files and jobs are required where used: the host's tools load this module.

local Module = {}

local to_number, from_number = kinds.to_number, kinds.from_number

function Module.install(c)
  local M, name, spec, code, File, params = c.M, c.name, c.spec, c.code, c.File, c.params
  local by_path, own_rows, number, number_of, text_of, label_of = c.by_path, c.own_rows, c.number, c.number_of, c.text_of, c.label_of
  local refused, broken, outside = c.refused, c.broken, c.outside

  ---------------------------------------------------------------------------
  -- The voices, put in synth.lua's table

  -- user: what the setting synth.params has for this core (cores.params)
  function M.voice(S, host, user)
    local native, fault, trace = require "native", require "fault", require "trace"
    c.all = host.synth                    -- (with each core's functions as the TG has them)
    local banks
    local state, no_tg = host.state, host.no_tg
    local voices = {}                     -- [tg] = its voice, as it is set
    -- What the matrix has moved of it for now (S.voice_move): [tg] = { values = { [path] = a number },
    -- voice = its voice with those, as the engine has it }
    local moved = {}
    local heard                           -- (below)
    -- (now, not at the start: the menus are made before it)
    local not_theirs = spec_of.configure(spec, user)

    local store
    if code.store then store = code.store(by_path)
    else
      store = corestore.store(c, S.heard, function(tg) if state(tg) and voices[tg] then store.send(tg, heard(tg)) end end, host.say, host.failed)
    end
    -- Another performance: what the TG plays belongs to the one before, and is not heard once it has a voice
    -- of this one
    function S.voice_drop(tg) if store.drop then store.drop(tg) end end
    -- Whether a TG plays this synth; and it is about to play another: it has no voice of this one any
    -- more (a soundfont that no TG has may go)
    function M.plays(tg) return state(tg) ~= nil end
    function M.leave(tg)
      if store.leave then store.leave(tg) end
      S.voice_lift(tg, 0)
      voices[tg], moved[tg] = nil, nil
      for _, row in ipairs(own_rows) do S.heard[tg][row[1]] = nil end
    end
    function S.voice_waits(tg) return store.waits ~= nil and store.waits(tg) end  -- (tests)

    -- A TG's voice; a new one for a TG that has none yet, or does not play
    local function voice_of(tg)
      if not state(tg) then return store.fresh() end
      voices[tg] = voices[tg] or store.fresh()
      return voices[tg]
    end
    -- The voice as the engine is to have it: who changes a TG's (voice_of) asks after it, and sends from
    -- this. path: the parameter set, which is no more moved
    function heard(tg, path)
      local m = moved[tg]
      if m and path then m.values[path] = nil end
      if not m or next(m.values) == nil then
        moved[tg] = nil
        return voice_of(tg)
      end
      m.voice = store.copy(voice_of(tg))
      for p, v in pairs(m.values) do store.set(m.voice, p, from_number(by_path[p].row, v)) end
      return m.voice
    end
    -- Another voice in the place of a TG's, all of it, once the engine is told
    local function put(tg, voice)
      S.voice_lift(tg, 0)
      voices[tg], moved[tg] = voice, nil
    end

    local library
    -- Another voice for a TG; kept: what its file had that is not understood (synth.keep)
    local function play(tg, voice, kept)
      if not state(tg) then return no_tg(tg) end
      put(tg, voice)
      store.send(tg, voice)
      state(tg).voice_kept = kept
      if library then library.forget(tg) end
      host.changed()
      return true
    end
    -- The library (library.lua), made when it is first asked for: the boot does not wait for it
    if code.library then
      function S.library()
        library = library or require("library").new(code.library(), play)
        return library
      end
    end

    -- The banks: the description's, then the card's
    if code.start then fault.call(File, code.start) end
    do
      local list = util.copy(spec.banks or {})
      local ok, more
      if code.banks then ok, more = fault.call(File, code.banks) end
      if ok and more.load then banks = more
      else
        local b = #list
        for _, bank in ipairs(ok and more or {}) do
          b = b + 1
          if b == spec_of.OwnBank then b = b + 1 end
          if b <= M.MaxBank then list[b] = bank end
        end
        banks = corestore.banks(c, list)
        M.OwnBank = spec_of.OwnBank     -- (the only one that Store writes to)
      end
    end
    c.banks = banks                       -- (the menus ask whether they are stored to)
    S.bank_valid, S.bank_next, S.bank_name, S.bank_voice_name = banks.valid, banks.next, banks.name, banks.voice_name
    S.bank_numbers = banks.numbers
    function S.load_bank_voice(tg, b, n)
      if not state(tg) then return no_tg(tg) end
      return play(tg, banks.load(b, n))
    end
    -- What writes a bank: now, or with done by a job, beside the main loop (a card may pause for seconds in a write, and
    -- the notes with it): then done(what write gave), and true now. The TG then has the voice of the bank and number
    -- that write gives, unless another was chosen for it meanwhile
    local function write_voice(tg, done, write)
      local s = state(tg)
      if not s then return no_tg(tg) end
      local voice, kept = store.copy(voice_of(tg)), s.voice_kept
      local bank, number = s.bank, s.voice
      local function written(b, n, there)
        if not b then return nil, n end
        if state(tg) == s and s.bank == bank and s.voice == number then
          s.bank, s.voice = b, n
          host.changed()
        end
        return b, n, there
      end
      local files, jobs = require "files", require "jobs"       -- (here: a tool that reads the synths has no card)
      if not done then
        jobs.finish("voice")            -- (one being written, maybe to the same file)
        return written(write(voice, kept))
      end
      return jobs.add { kind = "voice", where = "TG" .. tg .. "'s voice", fn = function()
        local b, n, there = written(files.beside(write, voice, kept))
        if not b then return nil, n end
        return true, nil, { b, n, there }
      end, done = function(ok, why, got)
        if ok then done(got[1], got[2], got[3]) else done(nil, why) end
      end }
    end

    -- A TG's voice as it is now (edits and all) stored as voice n of bank b, which the TG then has: true, or nil and
    -- why. With done by a job: done(ok, why)
    function S.store_voice(tg, b, n, done)
      if not banks.store then return nil, "this synth's banks are not to be written: save the performance" end
      local ok, why = write_voice(tg, done and function(bank, err) done(bank and true, not bank and err or nil) end,
        function(voice, kept)
          local stored, err = banks.store(b, n, voice, kept, tg)
          if not stored then return nil, err end
          return b, n
        end)
      if not ok then return nil, why end
      return true
    end

    -- A TG's voice as it is now kept in the favourites, in their first free place, which the TG
    -- then has: its bank and number (and true: it was there already); or nil and why. With done by a job:
    -- done(those)
    function S.keep_voice(tg, done)
      if not banks.keep then return nil, "this synth's banks are not to be written: save the performance" end
      return write_voice(tg, done, banks.keep)
    end

    function S.voice_name(tg) return state(tg) and store.name(voice_of(tg)) or "" end
    function S.set_voice_name(tg, name)
      if not state(tg) then return no_tg(tg) end
      name = tostring(name)
      trace.write("synth", "voice_name tg=%d name=%s", tg, name)
      store.rename(tg, voice_of(tg), name:sub(1, M.NameSize))
      return true
    end

    -- A parameter: its group's number (0: the voice's), and { path, _, label, format, step }
    local fields = {}
    function S.voice_field(path)
      local p = by_path[path]
      if not p then return nil end
      if not fields[path] then
        fields[path] = { path, nil, label_of(p), format = function(v) return text_of(p.row, v) end,
          step = spec_of.own(p.row, "step") or p.row[2] == "real" and (p.row.max - p.row.min) / 100 or nil }
      end
      return p.n or 0, fields[path]
    end
    -- Its value as the menus have it, a number; and set as one, or by its name (true, "saw").
    -- (synth.voice_get and voice_set, for scripts: the same, but for the DX7's: dx7voice.lua)
    function S.voice_number(tg, path)
      local p = by_path[path]
      return p and state(tg) and to_number(p.row, store.get(voice_of(tg), path)) or 0
    end
    function S.voice_put(tg, path, v)
      local p = by_path[path]
      if not p then return nil, tostring(path) .. " is not a voice parameter" end
      if not state(tg) then return no_tg(tg) end
      local x = from_number(p.row, v)
      local ok, near = spec_of.fits(p.row, x)
      if not ok then x = near end
      if x == nil or not store.set(voice_of(tg), path, x) then
        return nil, ("%s: %s is not a value of it"):format(outside(p), tostring(v))
      end
      store.send_one(tg, heard(tg, path), path)
      return true
    end
    -- One moved for now (a number; nil: as it is set again): heard, and in no getter, menu or file. A set
    -- ends it: what goes on moving it moves it again. And its value as it is heard. (targets.lua's)
    function S.voice_move(tg, path, v)
      if not state(tg) then return end
      if v == nil then return store.send_one(tg, heard(tg, path), path) end
      local m = moved[tg] or { values = {}, voice = store.copy(voice_of(tg)) }
      moved[tg] = m
      m.values[path] = v
      store.set(m.voice, path, from_number(by_path[path].row, v))
      store.send_one(tg, m.voice, path)
    end
    -- The top of the TG's sound lifted, 0 to 99 (audio/tgtone.h): "brighter"'s, and gone with the voice as its other moves are
    local lifted = {}
    function S.voice_lift(tg, v)
      if (lifted[tg] or 0) == v then return end
      lifted[tg] = v
      native.md_tg_param(tg, S.params.lift.id, v)
    end
    function S.voice_now(tg) return state(tg) and voices[tg] end        -- (the voice itself, to know it again: not to be changed)
    function S.voice_applied(tg, path)
      local m = moved[tg]
      return m and m.values[path] or S.voice_number(tg, path)
    end
    S.voice_get, S.voice_set = S.voice_number, S.voice_put

    -- The group ("op3") that setting a parameter changes more of (its row says affects), for undo
    function S.voice_part(path)
      local p = by_path[path]
      return p and p.row.affects and p.group.group .. p.n or nil
    end
    function S.voice_path() end           -- (no SysEx changes it)

    -- The whole voice, with what its file had that is not understood: put back whole (its
    -- notes may end), or a part of it, the notes playing on
    function S.voice_copy(tg)
      return { synth = name, voice = store.copy(voice_of(tg)), kept = state(tg) and state(tg).voice_kept,
               from = library and library.current(tg), generation = library and library.generation }
    end
    function S.voice_paste(tg, copy, part)
      if copy.synth ~= name then return nil, ("a voice of the synth %s"):format(tostring(copy.synth)) end
      if not part then
        local ok, why = play(tg, store.copy(copy.voice), copy.kept)
        if ok and copy.from then library.has(tg, copy.from, copy.generation) end
        return ok, why
      end
      if not state(tg) then return no_tg(tg) end
      local was, voice = heard(tg), store.copy(voice_of(tg))
      store.part(voice, copy.voice, part)
      put(tg, voice)
      store.update(tg, was, voice)
      S.display_changed()
      return true
    end

    -- A new voice, with the user's init for each parameter that has one (synth.params)
    function S.voice_init(tg)
      local voice = store.fresh()
      for _, p in ipairs(params) do
        local init = spec_of.own(p.row, "init")
        if init ~= nil then store.set(voice, p.path, init) end
      end
      return play(tg, voice)
    end

    -- Between two of its voices, each value at a place of its own: one that sounds, as they do
    local function between()
      local voice, other = banks.any(), banks.any()
      local whole = {}                    -- (a group with a string is one thing: a file and a place in it; so are the routes)
      for _, p in ipairs(params) do if p.row.list or p.row.target then whole[p.group or p] = true end end
      for _, p in ipairs(params) do
        local a, b, x = voice.values[p.path], other.values[p.path], math.random()
        if whole[p.group or p] then b = a end
        if type(a) == "number" and not p.row.choices then voice.values[p.path] = from_number(p.row, a + (b - a) * x)
        elseif x < 0.5 then voice.values[p.path] = b end
      end
      voice.name = "Random"
      return voice
    end
    function S.voice_random(tg) return play(tg, (store.random or between)()) end

    function S.voice_hash(tg)
      if not voices[tg] then return 0 end
      local h, text = 0, datafile.serialize(spec_of.write_voice(spec, voices[tg]))
      for i = 1, #text do h = (h * 31 + text:byte(i)) % 4294967296 end
      return h
    end

    -- What setting one of the TG's settings that are the core's does, and how it is got if not
    -- from the state (synth.lua's Set): [path] = { set = fn(tg, v), get = fn(tg) }; or if it is
    -- in the state, { apply = fn(tg) }
    local settings = {}
    if not code.file then
      settings.voice_data = {
        set = function(tg, v)
          local voice = type(v) == "table" and next(v) and spec_of.read_voice(spec, v, {})
          if not voice then return end
          S.voice_drop(tg)                -- (what is there may be a bank's, which the file is not)
          play(tg, voice)
        end,
        get = function(tg) return state(tg) and voices[tg] and spec_of.write_voice(spec, voices[tg]) or {} end }
    end
    for _, row in ipairs(own_rows) do
      settings[row[1]] = { apply = function(tg) if state(tg) then store.send_own(tg, row.name) end end }
    end

    -- The core's own functions, some in place of these
    local more = {}
    if code.api then
      -- (one that fails is said, and the rest of it goes on without)
      local ok, own_api = fault.call(File, code.api, S, { state = state, no_tg = no_tg, changed = host.changed,
        whole = host.whole, voice = voice_of, heard = heard, play = play, put = put })
      more = ok and own_api or more
      for path, x in pairs(more.settings or {}) do settings[path] = x end
    end

    return {
      settings = settings,
      start = function(cfg)
        if refused then fault.warn(File, refused .. ": the built-in one is used") end
        if broken then fault.warn(File, broken) end
        if (native.md_core_tone(number_of) ~= 0) ~= tone.has(spec) then
          fault.warn(File, "tone: the kernel's class says otherwise")
        end
        for _, why in ipairs(not_theirs) do fault.warn("synth.params", why) end
        for _, path in ipairs(code.store and {} or spec_of.names(spec)) do
          if not number[path] then fault.warn(File, path .. ": the kernel has no such parameter") end
        end
        if more.start then fault.call(File, more.start, cfg) end
      end,
      boot = more.boot or function() end,
    }
  end
end

return Module
