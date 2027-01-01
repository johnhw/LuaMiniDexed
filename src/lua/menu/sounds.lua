-- menu/sounds.lua: the menus' voices, banks and performances: turned, chosen by name, stored, saved, deleted, random.
--
--   sounds.install(E)   adds to menu.lua's M, to E.items, the items by name, and to E what its end says (E: the menu engine,
--                       menu.lua): E.pgm_up_down(event) and E.bank_up_down(event), the buttons', among them

local D = require "menu.layout"
local S = require "synth"
local card = require "card"
local channels = require "channels"
local config = require "config"
local cores = require "cores"
local midi = require "midi"
local perfs = require "performance"
local util = require "util"
local log = util.logger("menu")

local Module = {}

function Module.install(E)
local M, H = E.menu, E.items
local Back, Update, ask, changing, flush, handle, is_open =
  E.Back, E.Update, E.ask, E.changing, E.flush, E.handle, E.is_open
local load_step, place, redraw, refused, s, tg_set, this_tg =
  E.load_step, E.place, E.redraw, E.refused, E.s, E.tg_set, E.this_tg
local list_tg, voices_undo = E.list_tg, E.voices_undo

local function pad3(n) return ("%03d"):format(n) end

-- The banks (voice or performance) for a list to choose from (M.choices):
-- their names ("001 name") and their numbers, ids
local function pick_banks(names_of, ids)
  local names = {}
  for i, b in ipairs(ids) do names[i] = pad3(b) .. " " .. names_of(b) end
  return names, ids
end
-- The numbers from 1 to last that are valid
local function valid_to(last, valid)
  local ids = {}
  for b = 1, last do if valid(b) then ids[#ids + 1] = b end end
  return ids
end
-- The voices of a bank, as pick_banks' (a number that has none is left out)
local function voices_of(tg, bank)
  local names, ids = {}, {}
  for v = 1, cores.of(tg).PerBank do
    local name = S.bank_voice_name(bank, v, tg)
    if name ~= "" then names[#names + 1], ids[#ids + 1] = pad3(v) .. " " .. name, v end
  end
  return names, ids
end

-- A TG's voice bank: stepped through the banks loaded; one not loaded is
-- not set (valid). The TG's voice of the same number in it loads, as a
-- bank select and program change (sent out too: midi.send_program) do.
local function set_bank(tg, bank)
  if bank == S.get(tg, "bank") then return end          -- (turned at the end: the performance's own voice stays)
  tg_set(tg, "bank", bank)
  tg_set(tg, "voice", S.get(tg, "voice"))
  midi.send_program(tg)
end
local bank_ps = {}              -- [a synth core] = its p
local function bank_p(tg)
  local c = cores.of(tg)
  bank_ps[c] = bank_ps[c] or { min = 1, max = c.MaxBank, step = 1, next = c.functions.bank_next,
    undo = function() return voices_undo(this_tg()) end, valid = c.functions.bank_valid }
  return bank_ps[c]
end
H.voice_bank = {
  tg = true,
  get = function(r, _, _, tg)
    local v = S.get(tg, "bank")
    r.p, r.value, r.at, r.text = bank_p(tg), v, pad3(v), S.bank_name(v, tg)
    r.label = r.at
    return r
  end,
  set = function(_, _, tg) return function(v) set_bank(tg, v) end end,
  choices = function(_, _, tg)
    local names, ids = pick_banks(cores.of(tg).functions.bank_name, S.bank_numbers(tg))
    return { names = names, ids = ids, current = place(ids, S.get(tg, "bank")),
             choose = function(k) M.set_value(ids[k]) end }
  end,
  path = function(_, _, tg) return ("tg%d.bank"):format(tg), "TG" .. tg end,
}

-- Voice up or down in a TG, into the next bank at the ends, skipping empty
-- voices by their names (only the one stepped to is loaded). One pass round
-- the banks at most: if all are empty, it stops where it started.
local function step_program(tg, up)
  local bank0, value0 = S.get(tg, "bank"), S.get(tg, "voice")
  local core = cores.of(tg)
  local bank, value, tries = bank0, value0, 0
  repeat
    value = value + (up and 1 or -1)
    if value < 1 or value > core.PerBank then
      value = up and 1 or core.PerBank
      bank = S.bank_next(bank, up, tg)
    end
    tries = tries + 1
  until not D.of(core).EmptyVoices[S.bank_voice_name(bank, value, tg)]
        or (value == value0 and bank == bank0)
        or tries > (core.MaxBank + 1) * core.PerBank
  if bank ~= bank0 then tg_set(tg, "bank", bank) end
  tg_set(tg, "voice", value)
end

H.program = {
  tg = true,
  get = function(r, _, _, tg)
    local value = S.get(tg, "voice")
    r.at = pad3(S.get(tg, "bank")) .. ":" .. pad3(value)
    r.title, r.label, r.text = "TG" .. tg, r.at, S.voice_name(tg)
    -- (Up always has its arrow: it crosses into the next bank. Down does too
    -- at the first voice, but its arrow shows only above it, so that the
    -- first voice of a bank can be seen to be the first.)
    r.less, r.more = value > 1, true
    return r
  end,
  step = function(more, _, tg)
    changing(function()
      step_program(tg, more)
      midi.send_program(tg)
    end, voices_undo(tg))
  end,
  choices = function(_, _, tg)
    local bank = S.get(tg, "bank")
    local names, ids = voices_of(tg, bank)
    return { names = names, ids = ids, bank = bank, current = place(ids, S.get(tg, "voice")),
      choose = function(k)
        if S.get(tg, "bank") ~= bank then return redraw(Update) end     -- (a bank select since: they are another's)
        changing(function()
          tg_set(tg, "voice", ids[k])
          midi.send_program(tg)
        end, voices_undo(tg))
        redraw()
      end }
  end,
}

-- Asks for a performance's save, delete or export, and shows how it went once
-- it is done (it takes some passes): what was done ("Saved") and name (nil: the file's), or that it was not ("Not saved")
-- and why. where(): what goes after the word, known only then. ask(done) asks for it (performance.lua's requests)
local function show_done(title, word, name, ask, where)
  local asked, refused
  local function done(ok, why)
    handle(Update)              -- (what it changed: a name, the list)
    M.message(title, not ok and "Not " .. word:lower() or where and word .. " " .. where() or word,
              ok and (why or name or asked:match("[^/]*$")) or tostring(why))
  end
  if perfs.loading() then return done(nil, "still loading") end         -- (it would be of the next one)
  asked, refused = ask(done)
  if not asked then done(nil, refused) end
end

-- Overwrite ("overwrite") or Use at start ("default": the start-up performance), each asked first, as nothing
-- brings back what was there. "export": the patch editor's JSON, in SD:/export (performance.export_current)
local function save_over(question, whole)
  return { own = true,
    begin = function(it, _, fresh)
      if not fresh then return end
      local function back() handle(Back) end
      ask(it, question, whole:format(it.param == "default" and perfs.name() or perfs.file_name()), function()
        back()
        local start = it.param == "default"
        M.message("", "Saving", "Keep power on", 30000, true)       -- (till it is done)
        show_done(start and "At start" or "", "Saved", perfs.name(), function(done) return perfs.save_as(start, done) end,
          not start and perfs.place or nil)
      end, back)
    end,
  }
end
H.save = { by = {
  overwrite = save_over("Overwrite?", "Overwrite %s?"),
  default = save_over("Use at start?", "Start with %s?"),
  export = { act = function(it)
    handle(Update)                      -- (its list again)
    show_done(it.name, "Exported", nil, perfs.export_current)
  end },
} }

local function select_to_load()
  return config.get("performance.select_to_load")
end

-- The next valid performance (or bank) up or down, wrapping around (both
-- count from 1); where it started if there is none (an empty bank: last
-- 0; a start outside 1..last)
local function next_valid(value, start, last, up, valid)
  for _ = 1, last do
    if not up then
      if value <= 1 then value = last else value = value - 1 end
    else
      if value >= last then value = 1 else value = value + 1 end
    end
    if valid(value) or value == start then return value end
  end
  return start
end

-- The performance bank the menus show follows the bank chosen
-- (perfs.chosen_bank(), by the menus or by MIDI) when that
-- changes; else it is the one last stepped to
local function perf_bank()
  local chosen = perfs.chosen_bank()
  if chosen ~= s.seen_perf_bank then
    s.seen_perf_bank = chosen
    s.selected_perf_bank = chosen
  end
  return s.selected_perf_bank
end

-- The bank listed, and its first performance loaded (not if list_only:
-- select_to_load, the performance chosen from the list loads)
local function change_perf_bank(bank, list_only)
  s.selected_perf_bank = bank
  s.selected_perf = 1           -- (what the bank change loads; not the old bank's place)
  perfs.choose_bank(bank)
  s.seen_perf_bank = perfs.chosen_bank()        -- (another from elsewhere is then seen, also the one before)
  flush()
  if not list_only then load_step(perfs.first) end
end

-- A performance loaded from the menus: one step to undo
local function load_perf(id, told)
  local from = perfs.current()
  load_step(function(done, before)
    return perfs.select(id, function(ok, why)
      -- (one that cannot be loaded: a step up or down goes on from it, not to it again)
      s.broken = not ok and why ~= perfs.Replaced and { id = id, from = from } or nil
      done(ok, why)
      if ok and told then M.message("", "Loaded", perfs.name(), nil, true) end
    end, before)
  end)
end

-- What Load or Delete (it) goes to: not the start-up sound, which cannot be deleted
local function can_have(it)
  -- (another bank chosen and not listed yet: its first is meant)
  local first = it.param == "delete" and perfs.bank() == 1 and perfs.chosen_bank() == 1
  return function(id) return perfs.valid(id) and not (first and id == 1) end
end

-- Load and Delete (its param): turn through the bank's performances. Load loads each
-- as it is come to, or on Select (select_to_load); Delete asks first
H.performance = {
  begin = function(it, _, fresh)
    -- a redraw starts again from the performance loaded, or asked for (not a
    -- parameter's redraw: a knob turned while browsing, or asked to delete); so
    -- does a bank change that left the selection out of step
    if fresh or not perfs.valid(s.selected_perf) then
      s.selected_perf = perfs.wanted()
      if not fresh then s.asked = nil end       -- (it asked about another)
    end
    if not perfs.valid(s.selected_perf) then    -- (the number is another bank's: this one's first)
      s.selected_perf = next_valid(0, perfs.last() + 1, perfs.last(), true, perfs.valid)
      if not perfs.valid(s.selected_perf) then s.selected_perf = perfs.wanted() end
    end
    if not can_have(it)(s.selected_perf) then s.selected_perf = next_valid(1, 1, perfs.last(), true, can_have(it)) end
  end,
  get = function(r, it)
    if not is_open(it) then
      r.at, r.text = pad3(perfs.loaded_bank()) .. ":" .. pad3(perfs.current()), perfs.name()
      return r
    end
    local value = s.selected_perf
    r.at, r.text = pad3(perfs.bank()) .. ":" .. pad3(value), perfs.name(value)
    local loaded = select_to_load() and value == perfs.current() and perfs.bank() == perfs.loaded_bank()
    r.title, r.label = it.name, r.at .. (loaded and " [L]" or "")
    r.less, r.more = true, true
    return r
  end,
  step = function(more, it)
    local value = s.selected_perf
    s.selected_perf = next_valid(value, value, perfs.last(), more, can_have(it))
    if it.param == "load" and not select_to_load() then load_perf(s.selected_perf) end
  end,
  turn = function(more)                 -- (the bank)
    local bank = perf_bank()
    change_perf_bank(next_valid(bank, bank, perfs.last_bank(), more, perfs.bank_valid), select_to_load())
  end,
  select = function(it)
    local value = s.selected_perf
    if it.param == "load" then
      -- (turned to, it is loaded already: the press is answered, as many ask by it whether it is)
      if not select_to_load() and value == perfs.current() and not perfs.busy() then
        -- (as it is on the card? else the way back to that is asked, as nothing else on the display says that it was changed)
        perfs.ask_edited(function(_, _, edited)
          if not is_open(it) or s.selected_perf ~= value or value ~= perfs.current() then return end
          if not edited then return M.message("", "Loaded: play", perfs.name(value), nil, true) end
          ask(it, "Reload it?", ("Reload %s?"):format(perfs.name(value)), function() load_perf(value, true) end)
          redraw()
        end)
      elseif select_to_load() or value ~= perfs.wanted() then load_perf(value) end
    elseif perfs.valid(value) then
      local bank = perfs.bank()         -- (a bank select meanwhile: not deleted)
      if bank == 1 and value == 1 then return M.message("", "Not deleted", "Start-up sound") end
      local name, file = perfs.name(value), perfs.listed_file(value)      -- (its number may be another's by the answer)
      ask(it, "Delete?", ("Delete %s?"):format(name), function()
        show_done("", "Deleted", name, function(done) return perfs.delete(value, bank, done, file) end)
      end)
    end
  end,
  choices = function(it)
    local names, ids = pick_banks(perfs.name, valid_to(perfs.last(), can_have(it)))
    local bank = perfs.bank()
    return { names = names, current = place(ids, s.selected_perf),
      choose = function(k)
        -- (a bank select since the list was made: its numbers are another bank's)
        if perfs.bank() ~= bank then return redraw(Update) end
        s.selected_perf = ids[k]
        if it.param == "load" then load_perf(ids[k]) end
        redraw()
      end }
  end,
}

-- The bank of performances: each is listed as it is come to, or on Select (select_to_load)
H.perf_bank = {
  get = function(r, it)
    local bank = perf_bank()
    r.at, r.text = pad3(bank), perfs.bank_name(bank)
    r.title = it.name
    r.label = r.at .. (select_to_load() and bank == perfs.chosen_bank() and " [L]" or "")
    r.less, r.more = true, true
    return r
  end,
  step = function(more)
    local bank = perf_bank()
    s.selected_perf_bank = next_valid(bank, bank, perfs.last_bank(), more, perfs.bank_valid)
    if not select_to_load() then change_perf_bank(s.selected_perf_bank) end
  end,
  select = function()
    if select_to_load() then change_perf_bank(perf_bank()) end
  end,
  choices = function()
    local names, ids = pick_banks(perfs.bank_name, valid_to(perfs.last_bank(), perfs.bank_valid))
    return { names = names, current = place(ids, perf_bank()),
      choose = function(k)
        change_perf_bank(ids[k])
        redraw(Update)
      end }
  end,
}

-- The voice ("voice") or bank ("bank") of all TGs: TG1's, stepped, copied
local function all_as_tg1()
  for t = 2, s.tgs do
    local ok, why = S.play_synth(t, S.synth(1))
    if ok then
      S.set(t, "bank", S.get(1, "bank"))
      S.set(t, "voice", S.get(1, "voice"))
    else refused(why) end               -- (it stays as it is)
  end
  flush()
  midi.send_program(1)
end
H.all_voice = { own = true,
  get = function(r, it)
    local bank = S.get(1, "bank")
    r.at = it.param == "voice" and pad3(bank) .. ":" .. pad3(S.get(1, "voice")) or pad3(bank)
    r.label = r.at
    r.text = it.param == "voice" and S.voice_name(1) or S.bank_name(bank, 1)
    r.less, r.more = true, true
    return r
  end,
  step = function(more, it)
    changing(function()
      if it.param == "voice" then step_program(1, more)
      else
        tg_set(1, "bank", S.bank_next(S.get(1, "bank"), more, 1))
        tg_set(1, "voice", S.get(1, "voice"))
      end
      all_as_tg1()
    end, voices_undo(1, s.tgs))
  end,
  choices = function(it)
    local c = H[it.param == "voice" and "program" or "voice_bank"].choices(nil, nil, 1)
    c.choose = function(k)
      if c.bank and S.get(1, "bank") ~= c.bank then return redraw(Update) end
      changing(function()
        tg_set(1, it.param, c.ids[k])
        all_as_tg1()
      end, voices_undo(1, s.tgs))
      redraw(Update)
    end
    return c
  end,
}

-- Store the TG's voice: Down/Up choose the voice, the shortcuts the bank,
-- Select stores it there, asked first if there is a voice (an empty one apart)
H.store = { own = true,
  begin = function(_, tg, fresh)
    if not fresh then return end
    s.store_bank, s.store_voice = S.get(tg, "bank"), S.get(tg, "voice")
    -- (a synth with one bank to store in: there, and at its first free place, but for a voice of it)
    local own = cores.of(tg).OwnBank
    if own and s.store_bank ~= own then
      s.store_bank, s.store_voice = own, 1
      while s.store_voice < cores.of(tg).PerBank and S.bank_voice_name(own, s.store_voice, tg) ~= "" do s.store_voice = s.store_voice + 1 end
    end
  end,
  get = function(r, _, _, tg)
    r.text = ("%s:%s %s"):format(pad3(s.store_bank), pad3(s.store_voice), S.bank_voice_name(s.store_bank, s.store_voice, tg))
    r.less, r.more = s.store_voice > 1, s.store_voice < cores.of(tg).PerBank
    return r
  end,
  step = function(more, _, tg)
    s.store_voice = util.clamp(s.store_voice + (more and 1 or -1), 1, cores.of(tg).PerBank)
  end,
  turn = function(more, _, tg)
    if not cores.of(tg).OwnBank then s.store_bank = S.bank_next(s.store_bank, more, tg) end
  end,
  select = function(it, tg)
    local bank, voice = s.store_bank, s.store_voice
    local place, there = pad3(bank) .. ":" .. pad3(voice), S.bank_voice_name(bank, voice, tg)
    local function store()
      local name = S.voice_name(tg)
      local function done(ok)           -- (why not: the job has said it in Problems)
        local what = not ok and card.locked() and "Read-only card" or place .. " " .. name
        if ok then M.message("Stored in bank", "", what) else M.message("TG" .. tg, "Not stored", what) end
      end
      handle(Back)
      M.message("TG" .. tg, "Storing", "Keep power on", 30000, true)    -- (till it is done)
      local ok, err = S.store_voice(tg, bank, voice, done)
      if not ok then
        log.warn("store: %s", tostring(err))
        done(nil)
      end
    end
    if there == "" or D.of(cores.of(tg)).EmptyVoices[there] then return store() end
    ask(it, "Replace it?", ("Replace %s %s?"):format(place, there), store)
  end,
}

-- Randomize: Select makes it (a random voice for the TG, "voice"; for
-- every TG, "every_tg": synth.voice_random); "init": a new voice (synth.voice_init)
local function randomized(it, tg) return it.param == "every_tg" and "All" or "TG" .. tg end
H.randomize = { own = true,
  get = function(r, it, _, tg)
    r.title = randomized(it, tg)
    r.text = it.param == "init" and "Press: clear" or "Press: random"
    return r
  end,
  select = function(it, tg)
    local all = it.param == "every_tg"
    local first, last = all and 1 or tg, all and s.tgs or tg
    changing(function()
      for t = first, last do
        if it.param == "init" then S.voice_init(t) else S.voice_random(t) end
      end
    end, voices_undo(first, last))
    handle(Back)
    M.message(randomized(it, tg), it.param == "init" and "Cleared" or "Randomized", all and "Every TG" or S.voice_name(first))
  end,
}

---------------------------------------------------------------------------
-- Program, performance (the next and its name, whatever is shown) and bank up/down (buttons)

local function perf_select_channel_on()
  return perfs.select_channel() ~= channels.Disabled
end

local function pgm_up_down(event)
  local perf = event == "perf_up" or event == "perf_down"
  if perf or perf_select_channel_on() then
    local value = perfs.wanted()
    if s.broken and s.broken.from == value then value = s.broken.id end
    value = next_valid(value, value, perfs.last(), event == "program_up" or event == "perf_up", perfs.valid)
    s.selected_perf = value
    if perf then M.message("Performance", pad3(value), perfs.name(value), nil, true) end
    load_perf(value)
  else
    local tg = list_tg() or 1
    if tg <= s.tgs then
      changing(function()
        step_program(tg, event == "program_up")
        midi.send_program(tg)
      end, voices_undo(tg))
    end
  end
end

local function bank_up_down(event)
  if perf_select_channel_on() then
    local bank = perf_bank()
    bank = next_valid(bank, bank, perfs.last_bank(), event == "bank_up", perfs.bank_valid)
    change_perf_bank(bank)
  else
    local tg = list_tg() or 1
    if tg <= s.tgs then
      changing(function() set_bank(tg, S.bank_next(S.get(tg, "bank"), event == "bank_up", tg)) end, voices_undo(tg))
    end
  end
end

E.pgm_up_down, E.bank_up_down, E.set_bank, E.show_done = pgm_up_down, bank_up_down, set_bank, show_done
E.pick_banks, E.valid_to, E.next_valid = pick_banks, valid_to, next_valid
end

return Module
