-- menu/take.lua: the menus' Take TGs (H.take): TGs of another performance of the bank into TGs here
-- (performance.take), one, or each to its own number.
--
--   From    the performance: only looked into, not loaded (press and turn: the bank)
--   TG      which of its TGs, by the voice's name; All: each one it has, to the TG of that number
--   To      the TG here
--   Take    does it, as one step to undo
--
--   take.install(H, E)   adds H.take (E: the menu engine, menu.lua)

local perffile = require "perffile"
local perfs = require "performance"
local S = require "synth"
local util = require "util"

local M = {}

function M.install(H, E)
  local s, Values = E.s, E.Values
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
  local function perf_text(id) return ("%03d:%03d %s"):format(perfs.bank(), id, perfs.name(id)) end
  local function to_text() return chosen.tg == 0 and "The same" or ("TG%d"):format(chosen.to) end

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
    E.handle("back")
    E.show_done("Take TGs", "Completed", tostring(peek and peek.name or ""), function(done)
      -- (read again: its file may have been saved since)
      return perfs.peek(chosen.id or 0, function(read, why)
        peek = read or false
        if not read then return done(nil, why) end
        local list, here = list_of()
        local ok
        ok, why = perfs.take(read, list, function(taken, whynot, was)
          if taken then
            for _, t in ipairs(here) do s.unison[t] = nil end
            -- (what they were, as one step to undo; when it is undone, what they are then)
            E.note_whole("take " .. table.concat(here, " "), function()
              local first = was
              was = nil
              return first or perfs.tg_states(here)
            end, function(states)
              E.applying(function(put) return perfs.put_tgs(states, put) end)
            end)
          end
          done(taken, whynot)
        end)
        if not ok then done(nil, why) end
      end)
    end)
  end

  local function steps(what)            -- (the values its item steps through)
    if what == "tg" then return tgs() end
    local list = {}
    for t = 1, s.tgs do list[t] = t end
    return list
  end

  local function show(what, item)
    if what == "from" then
      local id = look()
      E.screen(item, ("%03d:%03d"):format(perfs.bank(), id), perfs.name(id), true, true)
      return
    end
    look()
    local list = steps(what)
    local at = E.place(list, chosen[what])
    local text = what == "tg" and tg_text(chosen.tg) or to_text()
    local fixed = what == "to" and chosen.tg == 0 or #list < 2
    E.screen("Take", item, text, not fixed and at > 1, not fixed and at < #list)
  end

  function H.take(event)
    local what = s.parameter
    if what == "take" then
      if event == "update" then look() take() end
      return
    end
    local item = E.item() and E.item().name
    if event == "up" or event == "down" then
      if what == "from" then
        local id = look()
        look(E.next_valid(id, id, perfs.last(), event == "up", perfs.valid))
      elseif not (what == "to" and chosen.tg == 0) then
        local list = steps(what)
        local at = E.place(list, chosen[what]) + (event == "up" and 1 or -1)
        chosen[what] = list[util.clamp(at, 1, #list)]
      end
    elseif (event == "press_up" or event == "press_down") and what == "from" then
      local bank = perfs.bank()
      perfs.choose_bank(E.next_valid(bank, bank, perfs.last_bank(), event == "press_up", perfs.bank_valid))
    elseif not E.is_redraw(event) then
      return
    end
    show(what, item)
  end

  Values[H.take] = {
    get = function(r, it)
      if it.param == "from" then r.text = perf_text(look())
      elseif it.param == "tg" then look() r.text = tg_text(chosen.tg)
      elseif it.param == "to" then r.text = to_text()
      else return nil end
      return r
    end,
    choices = function(it)
      if it.param == "from" then
        local names, ids = E.pick_banks(perfs.name, E.valid_to(perfs.last(), perfs.valid))
        local bank = perfs.bank()
        return { names = names, current = E.place(ids, look()), choose = function(k)
          if perfs.bank() == bank then look(ids[k]) end
          E.redraw()
        end }
      elseif it.param == "take" then return nil end
      local list, names = steps(it.param), {}
      for i, t in ipairs(list) do names[i] = it.param == "tg" and tg_text(t) or ("TG%d"):format(t) end
      return { names = names, current = E.place(list, chosen[it.param]), choose = function(k)
        chosen[it.param] = list[k]
        E.redraw()
      end }
    end,
  }
end

return M
