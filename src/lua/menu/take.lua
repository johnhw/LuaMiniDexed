-- menu/take.lua: the menus' Take TGs (H.take): TGs of another performance of the bank into TGs here
-- (performance.take), one, or each to its own number.
--
--   From    the performance: only looked into, not loaded (press and turn: the bank)
--   TG      which of its TGs, by the voice's name; All: each one it has, to the TG of that number
--   To      the TG here
--   Take    does it, as one step to undo
--
--   take.install(E)   adds H.take (E: the menu engine, menu.lua)

local perffile = require "perffile"
local perfs = require "performance"
local S = require "synth"
local util = require "util"

local M = {}

function M.install(E)
  local H = E.items
  local s = E.s
  local chosen = { id = nil, bank = nil, tg = 1, to = 1 }       -- (tg 0: all)
  local peek                    -- the performance chosen, once it is read; false: it cannot be

  -- The performance chosen, looked into if it is not yet
  local function look(id)
    local bank = perfs.bank()
    id = id or chosen.bank == bank and chosen.id
    if not id or not perfs.valid(id) then id = perfs.current() end
    if chosen.id == id and chosen.bank == bank and peek ~= nil then return id end
    if not perfs.valid(id) then peek = false return id end
    if chosen.id ~= id or chosen.bank ~= bank then
      chosen.id, chosen.bank = id, bank
      perfs.peek(id, function(read)
        if chosen.id ~= id or chosen.bank ~= bank then return end       -- (another by now)
        peek = read or false
        S.display_changed()
      end)
    end
    peek = nil
    return id
  end

  -- The TGs it has, All (0) first
  local function tgs()
    local list = { 0 }
    for t = 1, perffile.MaxTGs do if peek and peek.tgs[t] then list[#list + 1] = t end end
    return list
  end

  local function tg_text(t)
    if peek == nil then return "..." end
    if not peek then return "cannot be read" end
    if t == 0 then return "All" end
    return peek.tgs[t] and ("%d %s"):format(t, peek.tgs[t].name) or "none"
  end

  -- What Take takes: { { tg, to }, ... }, and the TGs here
  local function list_of()
    local list, here = {}, {}
    for t in pairs(peek and peek.tgs or {}) do
      if (chosen.tg == 0 and t <= s.tgs) or chosen.tg == t then
        list[#list + 1] = { tg = t, to = chosen.tg == 0 and t or chosen.to }
        here[#here + 1] = list[#list].to
      end
    end
    return list, here
  end

  local function take()
    E.handle("update")                  -- (its list again)
    E.show_done("Take TGs", "Taken", tostring(peek and peek.name or ""), function(done)
      -- (read again: its file may have been saved since)
      return perfs.peek(chosen.id or 0, function(read, why)
        peek = read or false
        if not read then return done(nil, why) end
        local list, here = list_of()
        local ok
        ok, why = perfs.take(read, list, function(taken, whynot, was)
          if taken then
            for _, t in ipairs(here) do s.unison[t] = nil end
            E.changed(was, "take", function() return perfs.tg_states(here) end, function(states)
              E.applying(function(put) return perfs.put_tgs(states, put) end)
            end)
          end
          done(taken, whynot)
        end)
        if not ok then done(nil, why) end
      end)
    end)
  end

  local from = {
    get = function(r, it)
      local id = look()
      r.at, r.text = ("%03d:%03d"):format(perfs.bank(), id), perfs.name(id)
      r.title, r.label = it.name, r.at
      r.less, r.more = true, true
      return r
    end,
    step = function(more)
      local id = look()
      look(E.next_valid(id, id, perfs.last(), more, perfs.valid))
    end,
    turn = function(more)
      local bank = perfs.bank()
      perfs.choose_bank(E.next_valid(bank, bank, perfs.last_bank(), more, perfs.bank_valid))
    end,
    choices = function()
      local names, ids = E.pick_banks(perfs.name, E.valid_to(perfs.last(), perfs.valid))
      local bank = perfs.bank()
      return { names = names, current = E.place(ids, look()), choose = function(k)
        if perfs.bank() == bank then look(ids[k]) end
        E.redraw()
      end }
    end,
  }

  -- One of a list of TGs, chosen[what]: list() their numbers, text(t) how one shows
  local function one_of(what, list, text)
    local function fixed() return what == "to" and chosen.tg == 0 end
    return {
      get = function(r)
        look()
        local all = list()
        local at = E.place(all, chosen[what])
        r.title, r.text = "Take", fixed() and "The same" or text(chosen[what])
        r.less, r.more = not fixed() and at > 1, not fixed() and at < #all
        return r
      end,
      step = function(more)
        local all = list()
        if not fixed() then chosen[what] = all[util.clamp(E.place(all, chosen[what]) + (more and 1 or -1), 1, #all)] end
      end,
      choices = function()
        local all, names = list(), {}
        for i, t in ipairs(all) do names[i] = text(t) end
        return { names = names, current = E.place(all, chosen[what]), choose = function(k)
          chosen[what] = all[k]
          E.redraw()
        end }
      end,
    }
  end
  local function here()
    local list = {}
    for t = 1, s.tgs do list[t] = t end
    return list
  end

  H.take = { by = {
    from = from, tg = one_of("tg", tgs, tg_text), to = one_of("to", here, function(t) return ("TG%d"):format(t) end),
    take = { act = function() look() take() end },
  } }
end

return M
