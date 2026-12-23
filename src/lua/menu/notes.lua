-- menu/notes.lua: the menus' note limits, note shift and note filter of a
-- TG (H.notes), and setting the limits from a key played.

--   notes.install(H, E)   adds H.notes (E: the menu engine, menu.lua)

local hooks = require "hooks"
local channels = require "channels"
local perffile = require "perffile"
local S = require "synth"
local F = require("menu.layout").Format

local M = {}

-- Adds the handlers to H; E: the menu engine (menu.lua). The events are
-- menu.lua's (menu.Events: each named as it is).
function M.install(H, E)
  local Omni, Disabled = channels.Omni, channels.Disabled
  local s, screen, item_name, this_tg, tg_shortcut = E.s, E.screen, E.item_name, E.tg, E.tg_shortcut
  local edit_value, handle, flush = E.edit_value, E.handle, E.flush
  -- Note limits and the note filter:
  -- [param] = { the TG state's key, the performance file's path (the
  -- range: lua/perffile.lua), the format }
  local TGRows = perffile.by_path
  local NoteItems = {
    low = { "note_low", "note_low", F.note }, high = { "note_high", "note_high", F.note },
    shift = { "note_shift", "note_shift", F.signed },
    filter = { "note_every", "note_filter.every", F.every },
    filter_pos = { "note_offset", "note_filter.offset" },
  }

  -- Note limits from a key: Select on Low, High or Split waits for the next
  -- note on (from any device or channel, and not played), while the menu
  -- stays on that item. Split: the TG plays from that key up, and the other
  -- TGs on its channel that played it stop just below.
  local learning                -- { tg, param, parent, item }, while waiting
  local function set_limits(tg, low, high)
    local st = S.tg_state(tg)
    S.note_limits(tg, low or st.note_low, high or st.note_high, st.note_shift)
  end

  -- Every TG's limits, for undo (Split changes several)
  local function every_limits()
    local list = {}
    for t = 1, s.tgs do
      local st = S.tg_state(t)
      list[t] = { st.note_low, st.note_high }
    end
    return list
  end
  local function set_every_limits(list)
    for t, x in ipairs(list) do set_limits(t, x[1], x[2]) end
    flush()
  end

  local learn_key
  local Notes                   -- (the note items' source, below)

  local function stop_learning()
    learning = nil
    hooks.off("midi.note_on", learn_key)
  end

  -- Waiting for a key for TG tg's item param (not for one left meanwhile)
  local function waiting(tg, param)
    return learning and learning.tg == tg and learning.param == param
  end

  -- Select on a key item: waits for a key, or stops waiting
  local function toggle_learning(tg, param)
    if waiting(tg, param) then
      stop_learning()
    else
      learning = { tg = tg, param = param, parent = s.parent, item = s.item }
      hooks.on("midi.note_on", learn_key, { name = "menu.notes", owner = false, order = -1000 })
    end
  end

  function learn_key(_, key, velocity)
    local l = learning
    if not l or velocity == 0 then return end
    stop_learning()
    if s.parent ~= l.parent or s.item ~= l.item or this_tg() ~= l.tg then
      return                    -- the menu moved on: the note plays
    end
    E.note_whole("note limits", every_limits, set_every_limits)
    local tg = l.tg
    local st = S.tg_state(tg)
    if l.param == "low" then
      set_limits(tg, key, math.max(key, st.note_high))
    elseif l.param == "high" then
      set_limits(tg, math.min(key, st.note_low), key)
    else
      set_limits(tg, key, math.max(key, st.note_high))
      local ch = S.channel(tg)
      for t = 1, s.tgs do
        local o = S.tg_state(t)
        local och = S.channel(t)
        if t ~= tg and (och == ch or och == Omni or ch == Omni) and och ~= Disabled
           and o.note_low < key and o.note_high >= key then
          set_limits(t, o.note_low, key - 1)
        end
      end
    end
    handle("update")
    flush()
    return true         -- used: not played
  end

  -- The value of a note item (not Split: a key played sets it)
  local ps = setmetatable({}, { __mode = "k" })  -- [item] = its p (its range set at each read)
  Notes = {
    tg = true,
    get = function(r, it, _, tg)
      local n = NoteItems[it.param]
      if not n then return nil end
      local st = S.tg_state(tg)
      local row = TGRows[n[2]]
      local v = st[n[1]]
      local p = ps[it] or { step = 1, format = n[3], default = row[3] }
      ps[it] = p
      p.min, p.max = row.min, n[1] == "note_offset" and st.note_every - 1 or row.max
      r.p = p
      r.value, r.text = v, n[3] and n[3](v) or tostring(v)
      return r
    end,
    set = function(it, _, tg)
      local key = NoteItems[it.param][1]
      return function(v)
        local st = S.tg_state(tg)
        local t = { note_low = st.note_low, note_high = st.note_high,
              note_shift = st.note_shift, note_every = st.note_every,
              note_offset = st.note_offset }
        t[key] = v
        if key:match("^note_[lhs]") then
          S.note_limits(tg, t.note_low, t.note_high, t.note_shift)
        else
          S.note_filter(tg, t.note_every, t.note_offset)
        end
      end
    end,
    path = function(it, _, tg)
      local n = NoteItems[it.param]
      return n and ("tg%d.%s"):format(tg, n[2])
    end,
  }

  function H.notes(event)
    local tg = this_tg()
    if s.parameter == "split" then
      if event == "select" then
        toggle_learning(tg, "split")
      elseif event == "press_down" or event == "press_up" then
        tg_shortcut(event)
        return
      elseif event ~= "update" and event ~= "update_parameter" then
        return
      end
      local st = S.tg_state(tg)
      screen("TG" .. tg, item_name(),
        waiting(tg, "split") and "Play a key" or F.note(st.note_low) .. ".." .. F.note(st.note_high),
        false, false)
      return
    end
    if event == "select" and (s.parameter == "low" or s.parameter == "high") then
      toggle_learning(tg, s.parameter)
      event = "update"
    elseif waiting(tg, s.parameter) and (event == "down" or event == "up") then
      stop_learning()
    end
    if waiting(tg, s.parameter) then
      if edit_value(event, Notes, tg_shortcut) then
        screen("TG" .. tg, item_name(), "Play a key", false, false)
      end
      return
    end
    E.show_value(event, Notes)
  end
  E.Values[H.notes] = Notes
end

return M
